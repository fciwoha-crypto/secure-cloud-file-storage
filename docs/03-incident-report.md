# Incident Report of Non-Expiring Share Link
### [https://github.com/Frankychima/secure-cloud-file-storage.git](https://github.com/Frankychima/secure-cloud-file-storage.git)
---

## Symptom

During testing, a share link generated with `share.sh <blob-name> 0` (intended as a near-immediate expiry) remained accessible well past its expected expiry. The terminal output at generation time showed a warning that had been overlooked:

```
WARNING:
Please do not specify --expiry and --permissions if they are already specified in your policy.
```

Subsequent `curl -I` requests against the link continued to return successful responses long after the intended test window, instead of the expected `403`.

## Investigation Trail

1. **Checked whether the blob still existed** via `list.sh` — confirmed it did, ruling out accidental deletion as the cause of the unexpected behavior.
2. **Checked the SAS URL's own expiry parameter** confirmed a value was being generated correctly by `share.sh` ruled out a scripting typo in the date calculation.
3. **Checked the container's Stored Access Policies** with `az storage container policy show` found that the SAS was signed with `--policy-name auditor-access`, and that policy had its own independent expiry set to 30 days out (from the original `deploy.sh` run). This pointed to the policy's expiry silently overriding the per-call `--expiry` flag as the root cause.

## Root Cause

`share.sh` passed both `--policy-name` and a separate `--expiry` to `az storage blob generate-sas`. When a named Stored Access Policy is used, Azure treats the policy's own expiry and permissions as authoritative and **silently ignores** any `--expiry`/`--permissions` passed alongside it (the CLI does emit a warning, but it's easy to miss in normal output). Because every share used the same long-lived shared policy (`auditor-access`, 30-day expiry), every link effectively inherited that 30-day window regardless of what duration was requested per call.

## Fix

Redesigned `share.sh` to create a **new, uniquely-named Stored Access Policy for every individual share**, with that policy's expiry set to the actual requested duration, and removed the separate `--expiry` flag from the `generate-sas` call entirely. `revoke.sh` was updated correspondingly to accept a policy name and delete only that one policy, rather than a single hardcoded shared policy.

**Before:** a 2-minute test link remained valid for the full 30-day policy window.
**After:** a 2-minute test link returns `403` within ~2–3 minutes (rounding to policy expiry granularity of one minute), confirmed via repeated `curl -I` checks before and after the wait period.

## Design Reflection

The original Phase 0 design chose a Stored Access Policy specifically to enable revocation, that choice was correct in principle. However, using **one shared policy for all links** rather than one policy per link made the failure both *more likely* (a single misconfigured expiry silently affected every share, not just one) and, fortunately, *easy to catch* once tested, because the mismatch between requested expiry and actual behavior was consistent and reproducible, the investigation had exactly one lever to check (the container's policies) rather than a sprawling set of possible causes.

What should change about the design itself, not just the fix: the original worksheet should have specified "one policy per share" from the start, rather than treating "use a Stored Access Policy" as sufficient detail on its own. A secondary improvement would be logging policy creation and deletion events explicitly whenever they happen, including if a policy is ever changed manually via the Azure Portal rather than through the CLI scripts. So the audit trail reflects policy-level changes regardless of how they were made.
