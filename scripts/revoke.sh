#!/usr/bin/env bash
set -euo pipefail
POLICY_NAME=$1
CONN_STRING=$(cat .storage_conn)

az storage container policy delete \
  --container-name client-files \
  --name "$POLICY_NAME" \
  --connection-string "$CONN_STRING" \
  --output none

./scripts/log.sh "REVOKE" "-" "policy=$POLICY_NAME deleted, that link is now invalid"
echo "Revoked policy: $POLICY_NAME. That specific share link is now invalid."
echo "All other outstanding share links are unaffected."