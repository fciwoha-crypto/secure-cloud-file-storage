#!/usr/bin/env bash
set -euo pipefail

RG=ledgerpoint-rg
LOCATION=uksouth
STORAGE=ledgerpointci4473
FILES_CONTAINER=client-files
LOGS_CONTAINER=logs

echo "Creating resource group..."
az group create --name "$RG" --location "$LOCATION" --output none

echo "Creating storage account (public access disabled)..."
az storage account create \
  --name "$STORAGE" --resource-group "$RG" --location "$LOCATION" \
  --sku Standard_LRS --allow-blob-public-access false --min-tls-version TLS1_2 \
  --output none

CONN_STRING=$(az storage account show-connection-string \
  --name "$STORAGE" --resource-group "$RG" --output tsv)
echo "$CONN_STRING" > .storage_conn
echo "$STORAGE" > .storage_account_name

echo "Creating private containers..."
az storage container create --name "$FILES_CONTAINER" \
  --connection-string "$CONN_STRING" --public-access off --output none
az storage container create --name "$LOGS_CONTAINER" \
  --connection-string "$CONN_STRING" --public-access off --output none

echo "Deployment complete."
echo "Storage account: $STORAGE"
echo "Resource group:  $RG"
echo "NOTE: no shared access policy is created at deploy time."
echo "Each share.sh call creates its own unique, revocable policy."