#!/usr/bin/env bash
set -euo pipefail

BLOB_NAME=$1
AMOUNT=${2:-24}
UNIT=${3:-hours}
CONN_STRING=$(cat .storage_conn)
STORAGE=$(cat .storage_account_name)

EXPIRY=$(date -u -d "+$AMOUNT $UNIT" '+%Y-%m-%dT%H:%MZ')
POLICY_NAME="share-$(date +%s)"

az storage container policy create \
  --container-name client-files \
  --name "$POLICY_NAME" \
  --connection-string "$CONN_STRING" \
  --permissions r \
  --expiry "$EXPIRY" \
  --output none

# --policy-name must be the ONLY expiry/permissions source — do not also
# pass --expiry or --permissions here, Azure will warn and ignore yours.
SAS=$(az storage blob generate-sas \
  --connection-string "$CONN_STRING" \
  --container-name client-files \
  --name "$BLOB_NAME" \
  --policy-name "$POLICY_NAME" \
  --output tsv | tr -d '[:space:]')   # strip any trailing newline/whitespace

URL="https://${STORAGE}.blob.core.windows.net/client-files/${BLOB_NAME}?${SAS}"

./scripts/log.sh "SHARE" "$BLOB_NAME" "policy=$POLICY_NAME expiry=$EXPIRY"
echo "Policy name (save this to revoke later): $POLICY_NAME"
echo "Share this link with the auditor (expires $EXPIRY):"
echo "$URL"