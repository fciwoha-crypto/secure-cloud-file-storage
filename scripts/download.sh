#!/usr/bin/env bash
set -euo pipefail
BLOB_NAME=$1
DEST=${2:-./downloaded_$BLOB_NAME}
CONN_STRING=$(cat .storage_conn)

az storage blob download \
  --connection-string "$CONN_STRING" \
  --container-name client-files \
  --name "$BLOB_NAME" \
  --file "$DEST" \
  --output none

./scripts/log.sh "DOWNLOAD" "$BLOB_NAME" "saved_to=$DEST"
echo "Downloaded to $DEST"