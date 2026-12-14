#!/bin/bash
# MongoDB, standalone by default. With MONGO_REPLICA_SET set it joins a replica
# set that spans servers: members authenticate each other with a shared keyfile
# (MONGO_KEYFILE, the same on every server) and listen on all interfaces; they
# reach each other through the peer gateway at the addresses in MONGO_PEERS.
set -e
if [ -n "$MONGO_REPLICA_SET" ]; then
  [ -n "$MONGO_KEYFILE" ] || { echo "[startbites] MONGO_REPLICA_SET needs MONGO_KEYFILE" >&2; exit 1; }
  printf '%s' "$MONGO_KEYFILE" > /tmp/mongo-keyfile
  chmod 400 /tmp/mongo-keyfile
  chown mongodb:mongodb /tmp/mongo-keyfile
  exec docker-entrypoint.sh mongod --replSet "$MONGO_REPLICA_SET" --keyFile /tmp/mongo-keyfile --bind_ip_all
fi
exec docker-entrypoint.sh mongod
