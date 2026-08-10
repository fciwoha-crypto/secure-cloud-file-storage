#!/usr/bin/env bash
set -euo pipefail
CONN_STRING=$(cat .storage_conn)

az storage blob list \
  --connection-string "$CONN_STRING" \
  --container-name client-files \
  --output table

./scripts/log.sh "LIST" "-" "listed container contents"