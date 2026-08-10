#!/usr/bin/env bash
set -euo pipefail
BLOB_NAME=$1
CONN_STRING=$(cat .storage_conn)

az storage blob delete \
  --connection-string "$CONN_STRING" \
  --container-name client-files \
  --name "$BLOB_NAME" \
  --output none

./scripts/log.sh "DELETE" "$BLOB_NAME" ""
echo "Deleted $BLOB_NAME"