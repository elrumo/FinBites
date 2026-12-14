# Running on several servers

The same repo runs on two or three servers. You say, per server, whether it is the **primary**, **secondary** or **tertiary** one, for the app, Parse, the Parse dashboard, MongoDB, Redis, RustFS and Meilisearch. This is redundancy across servers, not load balancing: the primary is preferred everywhere, the others take over when it is down.

```bash
bun startbites add cluster          # asks for each server's private address; writes .env.cluster
bun startbites deploy --role primary
bun startbites deploy --role secondary --dokploy-url https://dokploy-b.example.com --api-key …
bun startbites deploy --role tertiary  --dokploy-url https://dokploy-c.example.com --api-key …
bun startbites cluster status       # from a machine that can reach the private addresses
```

Each server is its own Dokploy compose app, on its own Dokploy, or on a remote server of one Dokploy (`--server-id`). The three share one `.env`/`.env.cluster` (secrets, peer lists, domains); what differs per server (`REPLICA_ROLE`, `PEER_BIND_IP`, compose profiles) is added when that server is deployed. `--roles mongo=primary,parse=secondary` overrides the role of single components on a server (for example the primary's server hosting MongoDB's third seat).

## The idea

Every redundant component has one ordered list of endpoints, the same on all servers:

```
MONGO_PEERS=10.0.0.1:27017,10.0.0.2:27017,10.0.0.3:27017      primary, secondary, tertiary
```

A server's role is its position in each list. Its own slot is swapped for the local address, and clients try the list in order, moving on when one is down (and back when it returns). Without `*_PEERS`, everything is single-server and nothing here applies.

| Component | What the roles do | When the primary is down |
|---|---|---|
| **MongoDB** | One replica set across the servers with member priorities 3 / 2 / 1; the replica-set bootstrap runs on the primary and adds the others as they appear | MongoDB elects the next-highest priority, and hands back when the primary returns. With three members you survive losing any one; with two, losing one leaves a read-only set (no majority) |
| **Parse** | Every server runs Parse against the same replica set; the app's Parse list is primary-first | Requests move to the next Parse |
| **App (Nuxt)** | Same on every server; role is shown in `/api/health` and the `X-Node-Role` header | Your DNS or load balancer sends traffic to the next server (below) |
| **Redis** | Each server has its own; the app uses the first reachable and returns to a better one when it comes back | Cold cache, counters reset. Nothing is lost: Redis holds only cache and rate limits |
| **Meilisearch** | Every server runs one; writes go to all, reads to the first that answers | Search continues. An instance that missed writes while down is rebuilt with `bun run reindex --endpoint N` |
| **RustFS** | Parse reads and writes through a gateway that tries the primary's RustFS first, then the next; non-primary servers copy the primary's files every `S3_SYNC_INTERVAL` seconds | Uploads go to the next RustFS. The copy is one-way and additive: files written to a secondary during an outage are not pushed back to the primary |
| **Parse dashboard** | Runs only on servers you give it a domain on (`--dashboard-domain`); lists every Parse as its own app | Open it on another server |

## What you must provide

- **A private network between the servers** (Tailscale, WireGuard, a VPC). Each server publishes MongoDB, Redis, Parse, Meilisearch and RustFS on `PEER_BIND_IP`, which must be its *private* address. They are protected by a MongoDB keyfile and passwords, but they are not meant for the internet. Firewall the ports to the other servers.
- **Free ports on the host**: 27017, 6379, 1337, 7700, 9000 on `PEER_BIND_IP` (one cluster deployment per server).
- **Failover for the app's domain.** Attach the same domain to every server (the CLI does) and point DNS at them with health-checked failover (Cloudflare Load Balancing, Route 53, a floating IP). Health check: `GET /api/health` (cheap) or `GET /api/health?deep=1` (503 when a component has no reachable peer). Let's Encrypt HTTP-01 certificates are only issued on the server DNS currently points to; use a DNS-challenge setup or a proxy that terminates TLS if the standby must already hold a certificate. The files domain works the same way.
- **The files domain is one name for all servers** (`S3_PUBLIC_URL` is stored in Parse's file URLs), so it must fail over too.

## Checking it

```bash
bun run cluster:status                       # parse, redis, meilisearch, mongo, rustfs: every peer, up or down, with latency
docker compose exec sb-mongo mongosh -u root -p … --authenticationDatabase admin --eval 'rs.status().members.map(m => m.name + " " + m.stateStr)'
```

Stop the primary's MongoDB and a secondary becomes PRIMARY within seconds; start it again and it takes the seat back. This was exercised on a three-server simulation: replica-set formation and failback, file writes failing over to the secondary's RustFS and replicating to both others, and the app's Redis and Parse clients moving between peers.

## Files

`cluster/mongo-entrypoint.sh` (keyfile, replica set), `cluster/mongo-reconcile.{sh,js}` (initiate, add members, priorities), `cluster/gateway-entrypoint.sh` (HAProxy: inbound ports for peers, outbound S3 pool), `cluster/s3-sync.sh` (rclone), `cluster/dashboard-entrypoint.sh`, `server/utils/endpoints.ts` (the peer lists and failover), `server/utils/cluster.ts` (status).
