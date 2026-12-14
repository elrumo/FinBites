#!/bin/sh
# Keeps this server's RustFS holding a copy of the primary's files: every
# S3_SYNC_INTERVAL seconds, copy what is missing from the primary's bucket.
# One-way and additive (copy, never delete): a file written to a secondary while
# the primary was down is not pushed back; see docs/CLUSTER.md.
# Idle on the primary-role server and when no primary peer is known.
ROLE="${RUSTFS_ROLE:-${REPLICA_ROLE:-}}"
SRC="$(echo "$S3_PEERS" | cut -d, -f1)"
if [ "$ROLE" = "primary" ] || [ -z "$SRC" ]; then echo "[startbites] rustfs sync idle (role: ${ROLE:-none})"; exec sleep 2147483647; fi

export RCLONE_CONFIG_SRC_TYPE=s3 RCLONE_CONFIG_SRC_PROVIDER=Other RCLONE_CONFIG_SRC_ENDPOINT="$SRC" \
  RCLONE_CONFIG_SRC_ACCESS_KEY_ID="$S3_ACCESS_KEY" RCLONE_CONFIG_SRC_SECRET_ACCESS_KEY="$S3_SECRET_KEY" RCLONE_CONFIG_SRC_FORCE_PATH_STYLE=true \
  RCLONE_CONFIG_DST_TYPE=s3 RCLONE_CONFIG_DST_PROVIDER=Other RCLONE_CONFIG_DST_ENDPOINT="http://sb-rustfs:9000" \
  RCLONE_CONFIG_DST_ACCESS_KEY_ID="$S3_ACCESS_KEY" RCLONE_CONFIG_DST_SECRET_ACCESS_KEY="$S3_SECRET_KEY" RCLONE_CONFIG_DST_FORCE_PATH_STYLE=true
while true; do
  rclone copy "SRC:$S3_BUCKET" "DST:$S3_BUCKET" --s3-no-check-bucket --transfers 4 -v 2>&1 | tail -3 || echo "[startbites] sync from $SRC failed, retrying"
  sleep "${S3_SYNC_INTERVAL:-300}"
done
