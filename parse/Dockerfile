# Official Parse Server plus the S3 files adapter (the stock image omits it),
# and an entrypoint that wires S3 up from plain env vars when PARSE_FILES=s3.
FROM parseplatform/parse-server:9.10.5
USER root
RUN npm install --no-save --no-audit --no-fund @parse/s3-files-adapter && chown -R node:node /parse-server/node_modules
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh
USER node
ENTRYPOINT ["/entrypoint.sh"]
