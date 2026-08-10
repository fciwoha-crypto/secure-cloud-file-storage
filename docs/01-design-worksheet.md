# Phase 0: Design Worksheet for Secure Cloud File Storage System

## 2.1 Access Mechanism Decision

Two mechanisms were compared for sharing a file externally without requiring a login:

| Option | How it works | Discoverable? | Expires? |
|---|---|---|---|
| Public container | Anyone can list and download every blob | Yes, search engines and URL guessing can find every file | No, stays public until manually changed |
| SAS token (Shared Access Signature) | A signed URL grants time-limited, scoped read permission to one blob | No, the container stays private; only someone with the exact signed URL can open that one file | Yes, expiry is set per link |

**Decision: SAS token issued against a private Blob container, using a uniquely-named Stored Access Policy created per share.**

This directly satisfies both hard requirements in the brief:
- **"Never discoverable"** the container's public access level is `Off` at both the account and container level, so there is no listing endpoint to browse. Blob names are also randomized with a UUID prefix so they can't be guessed.
- **"Must not remain accessible indefinitely"** each SAS token is signed against a policy with its own expiry. Azure rejects requests once that timestamp passes, automatically, no admin action required.

## 2.2 Expiry and Revocation Policy

- **Default share link lifetime: 24 hours** long enough for a normal auditor workday, short enough to limit exposure if a link is leaked.
- **Revocation:** a raw account-key SAS token cannot be individually revoked. Azure has no per-token blocklist, so the only way to kill one would be to rotate the entire storage account key, which breaks every other outstanding link too.
- Instead, **each share is issued against its own uniquely-named Stored Access Policy** (e.g. `share-1723137945`). To revoke access early for example, if a client calls and says "that document was sent to the wrong auditor" the office manager deletes that one specific policy. This instantly invalidates that one link while leaving every other outstanding share untouched.

## 2.3 Logging Plan

| Action | What gets logged | Where it's stored | Who can read the log |
|---|---|---|---|
| Upload | timestamp, user, filename, blob name, file size | Private `logs` container + local `audit.log` | Storage account Owner/Contributor role only |
| List | timestamp, user | Private `logs` container | Same |
| Download | timestamp, user, filename | Private `logs` container | Same |
| Share | timestamp, user, filename, policy name, expiry time | Private `logs` container | Same |
| Revoke | timestamp, user, policy name revoked | Private `logs` container | Same |
| Delete | timestamp, user, filename | Private `logs` container | Same |

The `logs` container is separate from the `client-files` container specifically so that a SAS token scoped to a client file can never expose the audit trail itself.
