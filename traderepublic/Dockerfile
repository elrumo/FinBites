# FinBites' Trade Republic sidecar (server.py): pytr behind a small read-only HTTP server, for the compose profile
# `traderepublic`. pytr is pinned to a commit: its 0.4.10 release can't log in any more (TR changed the web login in
# 2026-11); master at this commit can. Bump PYTR_REF when TR breaks it again.
FROM python:3.13-slim
ARG PYTR_REF=a2b7b99c9d39b4d8a72a13e880be4dc8deab6b59
RUN pip install --no-cache-dir "https://github.com/pytr-org/pytr/archive/${PYTR_REF}.tar.gz" \
 && useradd --create-home --uid 10001 tr && mkdir /data && chown tr /data
COPY --chown=tr server.py /app/server.py
USER tr
ENV DATA_DIR=/data PORT=8080 PYTHONUNBUFFERED=1
VOLUME /data
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8080/health').status == 200 else 1)"
CMD ["python", "/app/server.py"]
