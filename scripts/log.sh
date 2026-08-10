#!/usr/bin/env bash
CONN_STRING=$(cat .storage_conn)
USER=$(whoami)
TIMESTAMP=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
ACTION=$1
FILENAME=$2
DETAILS=${3:-}

LOG_LINE="$TIMESTAMP | user=$USER | action=$ACTION | file=$FILENAME | $DETAILS"
echo "$LOG_LINE" >> logs/audit.log

az storage blob upload \
  --connection-string "$CONN_STRING" \
  --container-name logs \
  --file logs/audit.log \
  --name audit.log \
  --overwrite \
  --output none