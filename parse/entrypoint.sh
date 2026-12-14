#!/bin/sh
# PARSE_FILES=s3 stores Parse files in an S3-compatible bucket (RustFS or any
# S3 service). Anything else keeps Parse's default (GridFS, inside MongoDB).
# The adapter config is built here so .env only ever holds plain values.
if [ "$PARSE_FILES" = "s3" ]; then
  if [ -z "$S3_BUCKET" ] || [ -z "$S3_ACCESS_KEY" ] || [ -z "$S3_SECRET_KEY" ] || [ -z "$S3_PUBLIC_URL" ]; then
    echo "[startbites] PARSE_FILES=s3 needs S3_BUCKET, S3_ACCESS_KEY, S3_SECRET_KEY and S3_PUBLIC_URL" >&2
    exit 1
  fi
  PARSE_SERVER_FILES_ADAPTER=$(node -e '
    const e = process.env
    const o = { bucket: e.S3_BUCKET, region: e.S3_REGION || "us-east-1", directAccess: true, baseUrl: e.S3_PUBLIC_URL }
    if (e.S3_ENDPOINT_URL) o.s3overrides = { endpoint: e.S3_ENDPOINT_URL, forcePathStyle: true }
    process.stdout.write(JSON.stringify({ module: "@parse/s3-files-adapter", options: o }))')
  export PARSE_SERVER_FILES_ADAPTER
  # Credentials via the AWS SDK environment, not the adapter options (deprecated there).
  export AWS_ACCESS_KEY_ID="$S3_ACCESS_KEY" AWS_SECRET_ACCESS_KEY="$S3_SECRET_KEY"
fi
exec node ./bin/parse-server "$@"
