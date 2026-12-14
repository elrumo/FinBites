#!/bin/sh
# One HAProxy per server, two jobs:
#
#  1. INBOUND (ports published on PEER_BIND_IP): lets the other servers reach this
#     server's MongoDB, Redis, Parse, Meilisearch and RustFS over the private network.
#
#  2. OUTBOUND S3 (port 9100, inside the compose network): one address for file
#     storage that tries RustFS on the primary server first and falls back to the
#     secondary, then the tertiary (S3_PEERS, ordered). Parse writes through it and
#     browsers read through it (attach the files domain to sb-gateway:9100).
#
# The config is generated here because the peer list comes from env.
set -e
CFG=/tmp/haproxy.cfg
ROLE="${RUSTFS_ROLE:-${REPLICA_ROLE:-}}"
case "$ROLE" in primary) SLOT=0 ;; secondary) SLOT=1 ;; tertiary) SLOT=2 ;; *) SLOT=-1 ;; esac

cat > "$CFG" <<CONF
global
  maxconn 4000
defaults
  mode tcp
  timeout connect 3s
  timeout client 1h
  timeout server 1h
resolvers docker
  nameserver dns 127.0.0.11:53
  hold valid 10s
CONF

inbound() { # name port target
  cat >> "$CFG" <<CONF
frontend $1_in
  bind *:$2
  default_backend $1_local
backend $1_local
  server local $3 resolvers docker init-addr none
CONF
}
inbound mongo 27017 sb-mongo:27017
inbound redis 6379 sb-redis:6379
inbound parse 1337 sb-parse:1337
inbound meili 7700 sb-meili:7700
inbound rustfs 9000 sb-rustfs:9000

# Outbound S3 pool. Entry i of S3_PEERS is the server with role i; ours is replaced by the local RustFS.
cat >> "$CFG" <<CONF
frontend s3_out
  mode http
  option forwardfor
  bind *:9100
  default_backend s3_pool
backend s3_pool
  mode http
  option httpchk GET /health
  http-check expect status 200
CONF
i=0
for peer in $(echo "$S3_PEERS" | tr ',' ' '); do
  [ "$i" = "$SLOT" ] && peer="http://sb-rustfs:9000"
  scheme="${peer%%://*}"; hostport="${peer#*://}"; hostport="${hostport%%/*}"
  host="${hostport%%:*}"
  opts="check inter 3s fall 2 rise 2 resolvers docker init-addr none"
  [ "$i" -gt 0 ] && opts="$opts backup"
  if [ "$scheme" = "https" ]; then
    case "$hostport" in *:*) ;; *) hostport="$hostport:443" ;; esac
    opts="$opts ssl verify required ca-file /etc/ssl/certs/ca-certificates.crt sni str($host)"
  fi
  echo "  server s3_$i $hostport $opts" >> "$CFG"
  i=$((i+1))
done
# No peers listed (single server): just the local RustFS.
[ "$i" = 0 ] && echo "  server s3_0 sb-rustfs:9000 check inter 3s resolvers docker init-addr none" >> "$CFG"

haproxy -c -f "$CFG" >/dev/null
exec haproxy -f "$CFG"
