# Secure Cloud File Storage System
### [https://github.com/Frankychima/secure-cloud-file-storage.git](https://github.com/Frankychima/secure-cloud-file-storage.git)
---

A lightweight, auditable file-sharing tool built for LedgerPoint, a boutique accounting firm, so staff can upload sensitive client financial statements and generate **time-limited, revocable, no-login-required links** for external auditors without ever making storage public.

Built on **Azure Blob Storage** and **Azure CLI**, driven entirely by a small set of Bash scripts.

---

## Table of Contents

- [Why This Exists](#why-this-exists)
- [Design Decisions](#design-decisions)
- [Architecture](#architecture)
- [Repository Structure](#repository-structure)
- [Prerequisites](#prerequisites)
- [Quick Start](#quick-start)
- [CLI Reference](#cli-reference)
- [Testing Expiry and Revocation](#testing-expiry-and-revocation)
- [Testing Download and Deleting](#testing=download-and-deleting)
- [Audit Logging](#audit-logging)
- [Cleaning Up (Avoiding Ongoing Cost)](#cleaning-up-avoiding-ongoing-cost)
- [Troubleshooting](#troubleshooting)
- [Documentations](#documentations)

---

## Why This Exists

LedgerPoint's requirements, distilled:

1. External auditors must open a shared file via a link, **with no account or login**.
2. Files must **never be discoverable** by search engines or guessable by URL, and must **not remain accessible indefinitely**.
3. Every upload, download, share, and delete action must be **logged with who and when**.
4. It must be **cheap to run** and eventually operable by a **non-technical office manager**.

The naive solution, making a storage container public, satisfies requirement 1 but directly violates requirement 2. This project instead uses **short-lived, individually revocable SAS (Shared Access Signature) links** issued against a **private** container, which satisfies all four requirements at once.

---

## Design Decisions

Full reasoning lives in [`docs/design-worksheet.md`](docs/design-worksheet.md). Summary:

| Decision | Choice | Why |
|---|---|---|
| Access mechanism | SAS token, private container | Public containers are discoverable and permanent; SAS tokens are neither |
| Policy model | **One unique Stored Access Policy per share**, not one shared policy | A shared policy means one link's expiry silently overrides every other link's requested expiry, and revoking it kills *every* outstanding link at once, see [`docs/incident-report.md`](docs/incident-report.md) for the real bug this caused during development |
| Default link lifetime | 24 hours | Long enough for a normal auditor workday, short enough to limit blast radius of a leaked link |
| Revocation | Delete the specific policy backing that link | Instant, precise, doesn't touch any other outstanding share |
| Logging | Every action appended to a local + cloud-stored `audit.log`, in a **separate private container** from client files | Ensures a SAS token scoped to one file can never expose the audit trail itself |

---

## Architecture

```
                 Office Manager (Bash CLI)
                            │
                            ▼
        ┌───────────────────────────────────────┐
        │   Azure Storage Account                 │
        │   Public blob access: DISABLED           │
        │                                         │
        │   ┌─────────────────────────────────┐   │
        │   │ container: client-files (PRIVATE) │   │
        │   │  • randomized blob names           │   │
        │   │  • one throwaway policy per share  │   │
        │   └─────────────────────────────────┘   │
        │   ┌─────────────────────────────────┐   │
        │   │ container: logs (PRIVATE)          │   │
        │   │  • full audit trail                │   │
        │   └─────────────────────────────────┘   │
        └───────────────────────────────────────┘
                            │
              SAS URL (unique policy, real expiry,
                   individually revocable)
                            │
                            ▼
              External Auditor's browser
                (no login, no account)
```

---

## Repository Structure

```
ledgerpoint-secure-storage/
├── README.md                       <- this file
├── .gitignore                      <- excludes local secrets
├── docs/
│   ├── 01-design-worksheet.md         <- Phase 0 access/expiry/logging decisions
│   ├── 02-architecture-and-guide.md
│   └── 03-incident-report.md          <- real bug found + fix, during development
├── scripts/
│   ├── deploy.sh                   <- provisions all Azure resources
│   ├── log.sh                      <- shared audit-logging helper
│   ├── upload.sh
│   ├── download.sh
│   ├── list.sh
│   ├── delete.sh
│   ├── share.sh                    <- generates a time-limited, revocable link
│   └── revoke.sh                   <- kills one specific link early
├── screenshots/                    <- proof of deployment, share, expiry, revoke
└── logs/
    └── audit.log                   <- local mirror of the cloud audit trail
```

---

## Prerequisites

- Windows, Linux or Mac with **Git Bash** and **Azure CLI** installed and on PATH
- An active Azure account (`az login` completed)


Verify before starting:

```bash
az --version
az account show --output table
```

---

## Quick Start

```bash
git clone <your-repo-url>
cd ledgerpoint-secure-storage
chmod +x scripts/*.sh

./scripts/deploy.sh
```

This provisions a resource group, a storage account with **public blob access disabled**, and two private containers (`client-files`, `logs`). No shared access policy is created at deploy time, each share creates its own, on demand.

---

## CLI Reference

All commands are run from the repository root, in Git Bash.

### Upload a file

```bash
BLOB_NAME=$(./scripts/upload.sh ~/Documents/sample-statement.pdf)
echo "Blob name: $BLOB_NAME"
```

Fails fast with a clear error if the given path doesn't exist, rather than a cryptic Azure error.

### List files in storage

```bash
./scripts/list.sh
```

### Download a file back to your machine

```bash
./scripts/download.sh "$BLOB_NAME" ./downloaded-copy.pdf
```

### Generate a time-limited share link

```bash
./scripts/share.sh "$BLOB_NAME" 24 hours
# or, for a short test:
./scripts/share.sh "$BLOB_NAME" 2 minutes
```

Prints both the **policy name** (needed to revoke later) and the share URL.

### Revoke a share link early

```bash
./scripts/revoke.sh <policy-name-printed-by-share.sh>
```

Only that one link is invalidated — every other outstanding share is unaffected.

### Delete a file permanently

```bash
./scripts/delete.sh "$BLOB_NAME"
```

---

## Testing Expiry and Revocation

```bash
# Expiry test
BLOB_NAME=$(./scripts/upload.sh ~/Documents/sample-statement.pdf)
SHARE_OUTPUT=$(./scripts/share.sh "$BLOB_NAME" 2 minutes)
URL=$(echo "$SHARE_OUTPUT" | tail -1)

curl -I "$URL"          # 200 OK
sleep 150
curl -I "$URL"          # 403 — link has expired

# Revocation test
SHARE_OUTPUT=$(./scripts/share.sh "$BLOB_NAME" 24 hours)
POLICY_NAME=$(echo "$SHARE_OUTPUT" | grep "Policy name" | sed 's/.*: //')
URL=$(echo "$SHARE_OUTPUT" | tail -1)

curl -I "$URL"                  # 200 OK
./scripts/revoke.sh "$POLICY_NAME"
curl -I "$URL"                  # 403 — revoked, well before its 24h expiry
```
---
## Testing Download and Deleting

```bash
# Download: pull the file back down to a new local location
./scripts/download.sh "$BLOB_NAME" ./downloaded-copy.pdf
ls -la ./downloaded-copy.pdf          # confirm it landed locally

# Delete: remove it from storage permanently
./scripts/delete.sh "$BLOB_NAME"
./scripts/list.sh                     # confirm it's gone from the container
```
---


Full walkthrough with expected outputs: [`02-architecture-and-guide.md`](02-architecture-and-guide.md).

---

## Audit Logging

Every action (`upload`, `list`, `download`, `share`, `revoke`, `delete`) is logged locally and mirrored to the private `logs` container in Azure.

```bash
cat logs/audit.log
```

To confirm the cloud copy matches the local one:

```bash
az storage blob download \
  --connection-string "$(cat .storage_conn)" \
  --container-name logs \
  --name audit.log \
  --file ./logs/audit-from-cloud.log \
  --output none

cat ./logs/audit-from-cloud.log
```

---

## Cleaning Up (Avoiding Ongoing Cost)

Azure Blob Storage is billed per GB stored and per operation, inexpensive for this project's scale, but there's no reason to leave the resource group running once done testing or demoing. Deleting the **resource group** removes the storage account and everything inside it (both containers, all files, all logs) in one step.

### 'teardown command`


```bash
az group delete --name ledgerpoint-rg --yes --no-wait
```

Confirm it's actually gone:

```bash
az group exists --name ledgerpoint-rg
```

This should eventually print `false`. `--no-wait` returns control to your terminal immediately, but full deletion happens asynchronously in Azure, give it a few minutes on a re-check if it still shows `true` right after running.

> **Tip:** run `teardown command` after every demo/testing session unless you're actively using the resources. Re-running `deploy.sh` afterward takes under a minute and creates a fresh environment from scratch.

---

## Troubleshooting

See the full table in [`02-architecture-and-guide.md`](02-architecture-and-guide.md) covering:

- `no such file or directory` errors from typing placeholder brackets literally
- Share links that don't expire on schedule
- `403 AuthenticationFailed` on freshly generated links
- Stale `.storage_conn` after re-running `deploy.sh`

---

## Documentation

- [`02-architecture-and-guide.md`](02-architecture-and-guide.md) full step-by-step build, deploy, and test guide
- [`docs/design-worksheet.md`](docs/design-worksheet.md) Phase 0 access, expiry, download, delete and logging decisions
- [`docs/incident-report.md`](docs/incident-report.md) a real bug found during testing, its root cause, and the design fix
- [`screenshots/`](screenshots/) visual proof of deployment, successful share, expired-link denial, dowload, delete and revocation
