#!/bin/bash
# Keeps the MongoDB replica set matching MONGO_PEERS. Runs on every server but
# only the one whose MONGO_ROLE is "primary" acts: it initiates the set with
# itself, then adds the secondary and tertiary as they come online (a member
# that is not reachable yet cannot be added, so it keeps retrying).
# Priorities 3/2/1 make the primary-role server the preferred writer; when it
# is down MongoDB elects the next, and hands back when it returns.
if [ -z "$MONGO_REPLICA_SET" ] || [ "$MONGO_ROLE" != "primary" ]; then
  echo "[startbites] mongo reconciler idle (role: ${MONGO_ROLE:-none})"
  exec sleep infinity
fi
URI="mongodb://$MONGO_ROOT_USER:$MONGO_ROOT_PASSWORD@sb-mongo:27017/admin?directConnection=true"
while true; do
  mongosh "$URI" --quiet --file /cluster/mongo-reconcile.js || echo "[startbites] reconcile attempt failed, retrying"
  sleep "${MONGO_RECONCILE_SECONDS:-30}"
done
