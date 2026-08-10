# Secure Cloud File Storage System
#### [https://github.com/Frankychima/secure-cloud-file-storage.git](https://github.com/Frankychima/secure-cloud-file-storage.git)
---

This is a guide from an empty Azure account to a fully working, documented, project. Every command below is meant to be typed using **azure cli**.

## 0. Before Starting

Open Git Bash and confirm the tools work:

```bash
az --version
az login
az account show --output table
mkdir -p ~/ledgerpoint-secure-storage/{scripts,docs,screenshots,logs}
cd ~/ledgerpoint-secure-storage
git init
```

---

## 1. Understanding the Project

LedgerPoint needs a place to store sensitive financial files. External auditors need to open one specific file via a link, no login. The storage must never be public, links must expire, revocation must be possible per-file (not all-or-nothing), and every action needs an audit trail.

The core design tension the project is testing: **can "temporary access to one file" without ever making the container itself public or leaving one giant switch that either exposes or kills everything at once, be built?**

---

## 2. Design Decisions

### 2.1 Access Mechanism

**Decision: SAS token on a private Blob container, generated per-file, per-request, with a short expiry, signed against a policy created fresh for that specific share.**

| Option | Discoverable? | Expires? | Revocable per-link? |
|---|---|---|---|
| Public container | Yes, anyone can list/browse everything | No | No |
| SAS token, no policy (raw account-key SAS) | No | Yes | No, must rotate entire account key, breaking every link |
| SAS token, one shared policy for all links | No | Only the policy's expiry counts, **per-call expiry is silently ignored** | No, deleting the policy kills every link at once |
| **SAS token, unique policy per share** | No | Yes, accurately, per link | **Yes, delete just that policy** |

### 2.2 Expiry and Revocation Policy

- **Default link lifetime: 24 hours**, configurable per call.
- **Revocation:** each share is backed by its own named policy (e.g. `share-1723137945`). To revoke the "wrong auditor" link, delete that one policy, every other outstanding link stays untouched. `share.sh` prints the policy name specifically so it can be recorded and revoked later.

### 2.3 Logging Plan

| Action | What gets logged | Where stored | Who can read it |
|---|---|---|---|
| Upload | timestamp, user, filename, blob name, size | private `logs` container + local `audit.log` | Storage account Owner/Contributor role only |
| List | timestamp, user | same | same |
| Download | timestamp, user, filename | same | same |
| Share | timestamp, user, filename, **policy name**, expiry | same | same |
| Revoke | timestamp, user, **policy name** revoked | same | same |
| Delete | timestamp, user, filename | same | same |

---

## 3. Architecture

```
Office Manager (Bash CLI)
        │
        ▼
Azure Storage Account (public access DISABLED at account level)
        │
        ├── container: client-files (PRIVATE)
        │      each share = one throwaway policy + one SAS URL
        │
        └── container: logs (PRIVATE, audit trail)
        │
        ▼
SAS URL (unique policy, real expiry, individually revocable)
        │
        ▼
External Auditor's browser — no login, no account
```

---

## 4.0 Step-by-Step Deployment (Azure CLI)

Set variables first, this makes everything below very easy and makes re-run clean.
```bash
RG=ledgerpoint-rg
LOCATION=uksouth
STORAGE=ledgerpointci4473   # storage account names must be globally unique
FILES_CONTAINER=client-files
LOGS_CONTAINER=logs
```
Create the resource group

```bash
az group create --name $RG --location $LOCATION --output none
```

Create the storage account with public access disabled

```bash
az storage account create \
  --name $STORAGE \
  --resource-group $RG \
  --location $LOCATION \
  --sku Standard_LRS \
  --allow-blob-public-access false \
  --min-tls-version TLS1_2 \
  --output none
```
`--allow-blob-public-access false` is the single line that satisfies "never public" at the account level 
no container in this account can be made public even by mistake later.

Get the connection string (used by all scripts)

```bash
CONN_STRING=$(az storage account show-connection-string \
  --name "$STORAGE" --resource-group "$RG" --output tsv)
echo "$CONN_STRING" > .storage_conn       # add to .gitignore
echo "$STORAGE" > .storage_account_name   # add to .gitignore 
```

Create the two private containers

```bash
echo "Creating private containers..."
az storage container create --name "$FILES_CONTAINER" \
  --connection-string "$CONN_STRING" --public-access off --output none
az storage container create --name "$LOGS_CONTAINER" \
  --connection-string "$CONN_STRING" --public-access off --output none
```

### 4.1 `scripts/deploy.sh` the automated end-to-end deployment script

```bash
#!/usr/bin/env bash
set -euo pipefail

RG=ledgerpoint-rg
LOCATION=uksouth
STORAGE="ledgerpointci4473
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
```

```bash
chmod +x scripts/deploy.sh
./scripts/deploy.sh
```

📸 Deployment Success ![alt text](../screenshots/01-depolyment-success.png)

📸 RG Creation ![alt text](../screenshots/02-RG.png)

📸 Storage Account And Containers ![alt text](../screenshots/03-storage&containers.png)

---

## 5. The Bash CLI Tool

### `scripts/log.sh`

```bash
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
```

### `scripts/upload.sh` now prints ONLY the blob name on its own line, for easy capture

```bash
#!/usr/bin/env bash
set -euo pipefail
FILE_PATH=$1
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
```

### `scripts/list.sh`

```bash
#!/usr/bin/env bash
set -euo pipefail
CONN_STRING=$(cat .storage_conn)

az storage blob list \
  --connection-string "$CONN_STRING" \
  --container-name client-files \
  --output table

./scripts/log.sh "LIST" "-" "listed container contents"
```

### `scripts/download.sh`

```bash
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
```

### `scripts/delete.sh`

```bash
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
```

### `scripts/share.sh` (unique policy per share, minutes/hours support)

```bash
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
```

### `scripts/revoke.sh` (revokes one policy/link by name)

```bash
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
```
---

Make all the scripts that ends with .sh in `ledger-piont-secure-storage` folder executable.
```bash
chmod +x scripts/*.sh
```

---

## 6. Testing the Full Cycle

```bash
# Upload and capture the real blob name directly — no copy/paste needed
BLOB_NAME=$(./scripts/upload.sh ~/Documents/sample-statement.pdf)
echo "Blob name is: $BLOB_NAME"

./scripts/list.sh                      # visually confirm it's there

# Generate a share link and capture the policy name + URL
SHARE_OUTPUT=$(./scripts/share.sh "$BLOB_NAME" 24 hours)
echo "$SHARE_OUTPUT"
POLICY_NAME=$(echo "$SHARE_OUTPUT" | grep "Policy name" | sed 's/.*: //')
URL=$(echo "$SHARE_OUTPUT" | tail -1)

curl -I "$URL"                         # should be 200 OK
```

📸 Cycling Test Success ![alt text](../screenshots/04-cycletesting-success.png)

📸 Opening URL in an incognito browser tab with no login prompt![alt text](../screenshots/05-cycletest-url-nologin.png)


### 6.1 Prove expiry works

```bash
BLOB_NAME=$(./scripts/upload.sh ~/Documents/sample-statement.pdf)
SHARE_OUTPUT=$(./scripts/share.sh "$BLOB_NAME" 2 minutes)
URL=$(echo "$SHARE_OUTPUT" | tail -1)

curl -I "$URL"          # 200 OK, right now
sleep 150                # wait ~2.5 minutes to be safely past expiry
curl -I "$URL"          # should now be 403, signature/policy expired
```

📸 The second `curl -I` showing `403` with visible timestamp. ![alt text](../screenshots/06-expiry-success.png)

### 6.2 Prove revocation works

```bash
BLOB_NAME=$(./scripts/upload.sh ~/Documents/sample-statement.pdf)
SHARE_OUTPUT=$(./scripts/share.sh "$BLOB_NAME" 24 hours)
POLICY_NAME=$(echo "$SHARE_OUTPUT" | grep "Policy name" | sed 's/.*: //')
URL=$(echo "$SHARE_OUTPUT" | tail -1)

curl -I "$URL"                    # 200 OK — link is valid and NOT expired yet
./scripts/revoke.sh "$POLICY_NAME"
curl -I "$URL"                    # should now be 403, immediately, despite 24h not passing
```

📸 The second `curl -I` showing `403` immediately after revoke, with a visible timestamp proving it's well before the 24-hour expiry. ![alt text](../screenshots/07-revoke-success.png)

### 6.3 Check the audit trail

```bash
cat logs/audit.log
```

📸 The log file showing the full upload → list → share (with policy name) → revoke cycle. ![alt text](../screenshots/08-audit-log.png)

### 6.4 Check the download and delete

```bash
# Download: pull the file back down to a new local location
./scripts/download.sh "$BLOB_NAME" ./downloaded-copy.pdf
ls -la ./downloaded-copy.pdf          # confirm it landed locally

# Delete: remove it from storage permanently
./scripts/delete.sh "$BLOB_NAME"
./scripts/list.sh                     # confirm it's gone from the container
```
📸 The download.sh output, plus ls -la showing the local copy, and another of list.sh showing the file gone after delete.sh ![alt text](../screenshots/09-dowload-delete-newlog.png)

---

## 7. Troubleshooting Table

| Symptom | Likely cause | Fix |
|---|---|---|
| `no such file or directory` when running `share.sh <blob-name>` | Typed literal `< >` brackets Bash read them as redirection operators, not placeholders | Use `BLOB_NAME=$(./scripts/upload.sh ...)` to capture the real value, then pass `"$BLOB_NAME"` with no brackets |
| Link never expires no matter what duration you pass | `--policy-name` and a separate `--expiry` were both passed to `generate-sas` Azure silently uses the **policy's** expiry. | Correct `share.sh` to use one policy per share, no separate `--expiry` on `generate-sas` |
| `403 AuthenticationFailed` on a **freshly generated** link (not an expiry test) | Usually a mangled SAS token often a trailing newline captured from `$(...)` command substitution corrupting the signature | Correct `share.sh` pipes the SAS through `tr -d '[:space:]'` to strip this; regenerate a new link and retest |
| `list.sh` errors with "container not found" | `.storage_conn` is stale points at a storage account from a previous `deploy.sh` run (each run generates a new random name) | Re-check `.storage_account_name` matches what's in the Portal; re-run `deploy.sh` only if you intend a full fresh deployment |
| `list.sh` returns an empty table, no error | Container is genuinely empty (e.g., file has already been deleted) | Not a bug, upload a file and list again |
| `revoke.sh` says policy not found | You passed the old shared `auditor-access` name instead of the per-share policy name printed by `share.sh` | Use the exact policy name `share.sh` printed for that specific link |
| Deploy fails with a name-already-taken error on the storage account | `$RANDOM` collided with an existing name, or `deploy.sh` is been rerun after already deploying once | Just re-run `$RANDOM` picks a new suffix each time |

---
```bash
cd ~/ledgerpoint-secure-storage
touch .gitignore
```

`.gitignore` is required to aviod accidentally committing.
`storage_conn` file straight to GitHub, 
which contains the full Azure storage connection string 
(essentially a password with total read/write access to the Azure account). 
Anyone who finds this in a public repo could 
read, delete, or run up costs on the storage account.

```bash
cat > .gitignore << 'EOF'
.storage_conn
.storage_account_name
downloaded_*
downloaded-copy.pdf
audit-from-cloud.log
.azure/
*.env
EOF
```
Ater creating the .gitignore file use this command to write the 
the secret and comfirm with the command below

```bash
cat .gitignore
```

It will return the secret file names

---
## 8. GitHub Repository Structure

```
ledgerpoint-secure-storage/
├── README.md
├── .gitignore                      <- include .storage_conn, .storage_account_name and others
├── docs/
│   ├── 01-design-worksheet.md
│   ├── 02-architecture-and-guide.md
│   └── 03-incident-report.md
├── scripts/
│   ├── deploy.sh
│   ├── log.sh
│   ├── upload.sh
│   ├── download.sh
│   ├── list.sh
│   ├── delete.sh
│   ├── share.sh
│   └── revoke.sh
├── screenshots/
│   ├── 01-deployment-complete.png
│   ├── 02-successful-upload.png
│   ├── 03-successful-share.png
│   ├── 04-expired-link-denied.png
│   ├── 05-revoke-success.png
│   └── 06-audit-log.png
└── logs/
    └── audit.log
```

---

After completion of this project it its pushed to Github, comfirm with this URL [https://github.com/Frankychima/secure-cloud-file-storage.git](https://github.com/Frankychima/secure-cloud-file-storage.git)
```bash
git add .
git commit -m "Secure Cloud File Storage System - corrected per-share policy design"
git branch -M main
git remote add origin https://github.com/Frankychima/secure-cloud-file-storage.git
git push -u origin main
```

---

## 9. Live Demo Script

1. Clean clone → `deploy.sh` runs end to end, no manual steps.
2. Portal: show public access disabled at the account level.
3. `upload.sh` → new randomized blob name, no predictable pattern.
4. `share.sh` → open link in incognito, no login, file opens.
5. `revoke.sh` on that same link → same link now fails immediately, well before its stated expiry.
6. A short 2-minute share → let it expire live on screen → fails naturally too.
7. `cat logs/audit.log` → full trail, walk through each line.
8. Explain the policy-per-share design choice and why the first version (one shared policy) was wrong — this shows you understand the security tradeoff, not just that the demo run.

---
