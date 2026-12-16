"""FinBites' Trade Republic sidecar: a user's securities portfolio and its events, read through pytr.

Trade Republic has no official API: pytr (https://github.com/pytr-org/pytr) talks to its private web API, which TR
changes now and then, so this may stop working until pytr catches up. This server is reachable only by the app, on
the compose network (no port is published), and every request but /health carries TR_SIDECAR_SECRET.

Read-only on purpose. It answers five things and nothing else:
  POST /login/start     {user, phone, pin}  -> {countdown, authenticator}   (TR asks for approval in its app)
  POST /login/complete  {user, code?}       -> {ok}                         (waits for that approval, or the code)
  POST /portfolio       {user}              -> {positions}
  POST /timeline        {user, since?}      -> {events}                     (securities events only, no cash)
  POST /logout          {user}              -> {ok}
pytr can also place and cancel orders, change savings plans, set price alarms and pay money out: none of that is
reachable from here, and neither is pytr's generic subscribe().

The PIN is used once, to start the login, and kept in memory only until the login completes (3 minutes at most). The
session cookies are kept, one file per user, in DATA_DIR. When TR ends the session (about a day) a read answers 401
and the app asks the user to log in again.
"""

import asyncio
import hmac
import json
import logging
import os
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import requests
from pytr.api import TradeRepublicApi, TradeRepublicError
from pytr.event import Event

SECRET = os.environ.get("TR_SIDECAR_SECRET", "")
DATA = Path(os.environ.get("DATA_DIR", "/data"))
PORT = int(os.environ.get("PORT", "8080"))

USER = re.compile(r"^[\w-]{1,32}$")
PHONE = re.compile(r"^\+\d{8,15}$")
PIN = re.compile(r"^\d{4}$")
CODE = re.compile(r"^\d{4,8}$")
DAY = re.compile(r"^\d{4}-\d{2}-\d{2}$")

# pytr's own classification (event.py) of the events worth keeping: trades, saveback, private markets, dividends and
# taxes. Deposits, withdrawals, card payments and interest are cash: the bank connection already has them.
KEEP = {"TRADE_INVOICE", "SAVEBACK", "PRIVATE_MARKETS_ORDER", "DIVIDEND", "TAXES", "TAX_REFUND"}
# Event types that are cash for sure: their details aren't even asked for.
CASH = re.compile(r"^(PAYMENT_|CARD_|INCOMING_TRANSFER|OUTGOING_TRANSFER|BANK_TRANSACTION_|ACCOUNT_TRANSFER_|INTEREST_PAYOUT|JUNIOR_P2P)")
MAX_EVENTS = 5000

logging.basicConfig(level=logging.WARNING, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("traderepublic")

# Logins between /login/start and /login/complete: user -> (pytr client, when it expires).
pending: dict = {}
pending_lock = threading.Lock()
# pytr keeps websocket subscriptions in class-level dicts: one read at a time.
# ponytail: one global lock; a process per read if several users sync at once.
ws_lock = threading.Lock()


class Problem(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status


def cookies(user):
    return DATA / f"{user}.cookies.txt"


def client(user, phone=None, pin=None):
    """A pytr client for the user's cookie file. Resuming needs only the cookies; pytr still wants a phone and a PIN."""
    return TradeRepublicApi(
        phone_no=phone or "+0", pin=pin or "0", locale="de", save_cookies=True, cookies_file=cookies(user), use_v2_login=True
    )


def drop_expired_logins():
    now = time.time()
    with pending_lock:
        for user in [u for u, (_, until) in pending.items() if until < now]:
            del pending[user]


def login_start(body):
    phone, pin = str(body.get("phone", "")), str(body.get("pin", ""))
    if not PHONE.match(phone) or not PIN.match(pin):
        raise Problem(400, "Teléfono (+34…) o PIN (4 cifras) no válidos")
    drop_expired_logins()
    tr = client(body["user"], phone, pin)
    try:
        countdown = tr.initiate_weblogin()
    except requests.HTTPError as e:
        status = e.response.status_code if e.response is not None else 502
        raise Problem(401 if status in (400, 401, 403) else 502, "Trade Republic no aceptó el teléfono o el PIN" if status in (400, 401, 403) else f"Trade Republic respondió {status}")
    except ValueError as e:
        raise Problem(502, f"Trade Republic no inició el acceso: {e}")
    with pending_lock:
        pending[body["user"]] = (tr, time.time() + max(countdown, 60) + 60)
    return {"countdown": countdown, "authenticator": bool(tr.weblogin_needs_authenticator)}


def login_complete(body):
    code = body.get("code")
    if code is not None and not CODE.match(str(code)):
        raise Problem(400, "Código no válido")
    drop_expired_logins()
    with pending_lock:
        tr, _ = pending.pop(body["user"], (None, 0))
    if tr is None:
        raise Problem(409, "El acceso ha caducado: empieza otra vez")
    try:
        tr.complete_weblogin(str(code) if code else None)  # waits for the approval in TR's app
    except TimeoutError:
        raise Problem(408, "No llegó la confirmación en la app de Trade Republic")
    except (ValueError, requests.HTTPError) as e:
        raise Problem(401, f"Trade Republic no completó el acceso: {e}")
    return {"ok": True}


def logout(body):
    with pending_lock:
        pending.pop(body["user"], None)
    cookies(body["user"]).unlink(missing_ok=True)
    return {"ok": True}


def session(user):
    if not cookies(user).exists():
        raise Problem(401, "No hay sesión de Trade Republic")
    tr = client(user)
    if not tr.resume_websession():
        raise Problem(401, "La sesión de Trade Republic ha caducado")
    return tr


async def answer(tr, subscribe, timeout=10):
    """Subscribe, wait for the first answer to it, unsubscribe."""
    sid = await subscribe
    try:
        while True:
            rid, _, payload = await asyncio.wait_for(tr.recv(), timeout)
            if rid == sid:
                return payload
    finally:
        await tr.unsubscribe(sid)


def read(user, work):
    """Run `work(tr)` on the user's session, one at a time; the refreshed cookies are saved after."""
    with ws_lock:
        TradeRepublicApi.subscriptions.clear()
        TradeRepublicApi._previous_responses.clear()
        tr = session(user)

        async def run():
            try:
                return await work(tr)
            finally:
                await tr.close()

        try:
            return asyncio.run(run())
        except TradeRepublicError as e:
            text = json.dumps(e.error)
            if re.search(r"AUTH|UNAUTHORI[SZ]ED|SESSION", text, re.I):
                raise Problem(401, "La sesión de Trade Republic ha caducado")
            raise Problem(502, f"Trade Republic respondió con un error: {text[:200]}")
        except requests.HTTPError as e:
            if e.response is not None and e.response.status_code in (401, 403):
                raise Problem(401, "La sesión de Trade Republic ha caducado")
            raise Problem(502, "Trade Republic no respondió")
        finally:
            tr.save_websession()


async def portfolio(tr):
    """Each position: ISIN, name, units, average price paid and TR's last price, as TR writes them (strings)."""
    data = await answer(tr, tr.compact_portfolio())
    positions = [p for c in data.get("categories", []) for p in c.get("positions", [])]
    out = []
    for p in positions:
        isin = p.get("isin") or p.get("instrumentId")
        if not isin:
            continue
        name, price = p.get("name"), None
        try:
            details = await answer(tr, tr.instrument_details(isin), 5)
            name = details.get("shortName") or name
            exchanges = details.get("exchangeIds") or []
            if exchanges:
                price = ((await answer(tr, tr.ticker(isin, exchange=exchanges[0]), 5)).get("last") or {}).get("price")
        except (asyncio.TimeoutError, TradeRepublicError):
            pass  # no price: the app looks it up on Yahoo Finance
        out.append({
            "isin": isin, "name": name, "netSize": str(p.get("netSize")), "averageBuyIn": p.get("averageBuyIn"),
            "price": None if price is None else str(price), "instrumentType": p.get("instrumentType"),
        })
    return {"positions": out}


async def timeline(tr, since):
    """The securities events since `since` (YYYY-MM-DD; none: all), each as pytr's Event reads it."""
    items, after = [], None
    while len(items) < MAX_EVENTS:
        page = await answer(tr, tr.timeline_transactions(after), 15)
        batch = page.get("items", [])
        items += [i for i in batch if not since or i.get("timestamp", "")[:10] >= since]
        after = (page.get("cursors") or {}).get("after")
        if not after or not batch or (since and batch[-1].get("timestamp", "")[:10] < since):
            break
    wanted = [
        i for i in items
        if i.get("status") != "CANCELED" and not CASH.match((i.get("eventType") or "").upper())
    ]
    events = []
    for i in wanted:
        i.setdefault("title", "")
        i.setdefault("subtitle", None)
        action = i.get("action") or {}
        if action.get("type") == "timelineDetail" and action.get("payload") == i["id"]:
            try:
                i["details"] = await answer(tr, tr.timeline_detail_v2(i["id"]), 10)
            except (asyncio.TimeoutError, TradeRepublicError):
                pass  # without details: no units, the app keeps the amount
        try:
            ev = Event.from_dict(i)
        except Exception:  # an event pytr can't read is skipped, not the whole timeline
            log.warning("unreadable event %s", i.get("eventType"))
            continue
        kind = getattr(ev.event_type, "name", None)
        if kind not in KEEP:
            continue
        events.append({
            "id": i["id"], "type": kind, "date": ev.date.isoformat(), "title": ev.title, "isin": ev.isin,
            "shares": ev.shares, "value": ev.value, "fees": ev.fees, "taxes": ev.taxes,
        })
    return {"events": events}


def route(path, body):
    if path == "/login/start":
        return login_start(body)
    if path == "/login/complete":
        return login_complete(body)
    if path == "/logout":
        return logout(body)
    if path == "/portfolio":
        return read(body["user"], portfolio)
    if path == "/timeline":
        since = body.get("since")
        if since is not None and not DAY.match(str(since)):
            raise Problem(400, "since debe ser YYYY-MM-DD")
        return read(body["user"], lambda tr: timeline(tr, since))
    raise Problem(404, "No existe")


class Handler(BaseHTTPRequestHandler):
    server_version = "finbites-tr"

    def reply(self, status, data):
        raw = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        self.reply(200, {"ok": True}) if self.path == "/health" else self.reply(404, {"error": "No existe"})

    def do_POST(self):
        auth = self.headers.get("authorization", "")
        if not hmac.compare_digest(auth.encode(), f"Bearer {SECRET}".encode()):
            return self.reply(403, {"error": "No autorizado"})  # 401 means: the TR session is over
        try:
            body = json.loads(self.rfile.read(min(int(self.headers.get("content-length") or 0), 10_000)) or b"{}")
            if not isinstance(body, dict) or not USER.match(str(body.get("user", ""))):
                raise Problem(400, "Usuario no válido")
            self.reply(200, route(self.path, body))
        except Problem as e:
            self.reply(e.status, {"error": str(e)})
        except Exception:
            log.exception("request failed: %s", self.path)
            self.reply(500, {"error": "Error del conector de Trade Republic"})

    def log_message(self, *args):  # no request log: bodies hold phone numbers
        pass


if __name__ == "__main__":
    if len(SECRET) < 24:
        raise SystemExit("TR_SIDECAR_SECRET must be set (24+ characters)")
    os.umask(0o077)  # session cookies: readable by this process's user only
    DATA.mkdir(parents=True, exist_ok=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
