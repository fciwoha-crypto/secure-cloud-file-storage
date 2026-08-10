#!/usr/bin/env bash
set -euo pipefail
FILE_PATH=$1

if [ ! -f "$FILE_PATH" ]; then
  echo "Error: file not found at '$FILE_PATH'"
  exit 1
fi

CONN_STRING=$(cat .storage_conn)
BLOB_NAME="$(uuidgen)-$(basename "$FILE_PATH")"

az storage blob upload \
  --connection-string "$CONN_STRING" \
  --container-name client-files \
  --file "$FILE_PATH" \
  --name "$BLOB_NAME" \
  --output none

./scripts/log.sh "UPLOAD" "$BLOB_NAME" "source=$FILE_PATH"
echo "$BLOB_NAME"