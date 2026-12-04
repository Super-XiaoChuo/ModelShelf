# A14/A15: extra evidence for offline cancel after a disconnect during the second member

**This bounded batch is done: 1 new combination PASS after the fix; the full product is not finished yet.** This is evidence from a working-tree fix after the 0.1.8 release and from a separate test binary; the existing 0.1.8 App/install ZIP/source ZIP are all unchanged and do not include this fix yet. The old 20 scenarios only got a coverage and historical hash review, number rerun: 0; they are not added up into "all 21 scenarios of the current candidate pass".

## Gap and minimal fix

The old V3-05 cancels after copy/verification has finished and before publish; it did not cover an offline cancel after a disconnect in the middle of copying the second member, followed by a reconnect with the same identity in a new process. This real run found that `TransferEngine.reconcilePublication` connects to SMB first even when there is no publish intent at all, and the offline error wrongly wrote the cancelled task as `publicationUnknown`. The fix only adds an up-front check for publish evidence in `Sources/ModelShelfCore/Transfer.swift:325`; without publish evidence there is no publish check, and a later offline failure of the staging cleanup still keeps `temporaryCleanupPending`. Real publishIntent/published/publicationUnknown/unknown/intentPersisted all keep the original read-only protection. The old failed journal was not rewritten or migrated automatically.

## Real protocol evidence

Only this project's small synthetic upload package was used: first member 64KiB, second member 512KiB. The derived fixture bound 127.0.0.1:58387, a non-privileged ephemeral port, no system share. After a real WRITE and fsync of 65,536 bytes for the second member, the socket was closed; the server, in the same process, refused new connections during the offline window, then accepted connections again via SIGUSR1, with ServerGUID, volume and root identity unchanged.

|Stage|Client PID|Persisted state/protocol result|
|---|---:|---|
|Copy interrupted|34562|First member complete; second member only 65,536 bytes and equal to the source prefix; not published|
|Offline cancel|34564|Two new connections were really closed; temporaryCleanupPending written to disk, all modifying requests 0|
|New process reconnect, refresh and scheduling|34566|Both sides online=true; same full namespace; WRITE/create/rename/disposition all 0, not queued again|
|Explicit retry of staging cleanup|34569|Only 1 disposition request for this task's second staging member, refused before actual deletion; still temporaryCleanupPending|

Server PID 34560 exited in a controlled way, process exit0, stderr empty, final backing_objects_deleted=0. Separate whole-tree hashes, sizes and object identities of the source and staging were unchanged at every stage and after the server stopped; the final target does not exist. All publish renames, dispositions and delete-on-close were hard-refused before any real file change; so this is not acceptance of a successful publish, a successful cancel cleanup or source deletion.

FAIL before the fix: `evidence/cancel-reconnect-0.1.8/run-167aadc5623f41ec8314a8a9655ec31a.json`. PASS after the fix: `run-8f096e0ce3fa4d2cbfe4d11e4d7e5e8e.json`. The original failure, the preflight failure and the synthetic on-disk state are all kept. The mutable run.py cited by the old FAIL changed its fingerprint when the runner was strengthened later; the original failed journal/log and the other 81 cited items can still be checked; it is not claimed that all items cited by the old FAIL match the current working tree.

## Inputs, review and artifact limits

- Full entry point: `evidence/cancel-reconnect-0.1.8/summary.json`; coverage review: `coverage-review.json`; diff: `product-fix.diff`.
- New Probe SHA-256: `0d307f6210e6a92eca45e559db9f4c8dad6d809b8a51bbafe2d62bf05ecc6d41`.
- New fixture SHA-256: `4372302203ee4ddcbe3178874f9a8626b213772f8f6502cc6ea577e5fc219e61`.
- Transfer.swift SHA-256: `3fb1c242a84f7a1e31f7f51f33b555a531cb294d4d4519fa3294d7eb733d80ce`.
- The root session separately recomputed the per-stage protocol requests and the on-disk state after the server stopped: `parent-readonly-verification.json`; second review: `independent-review.json`. A read-only review does not count as an extra test run.
- Frozen copies of the final scripts/changed source: `final-source-snapshot/` and `source-snapshot-index.json`.
- Hashes of the five old 0.1.8 delivery/verification files are unchanged before and after; the original dist and clean build records only prove the old candidate, not that this fix has been packaged.

## Acceptance mapping and remaining limits

|Scope|Conclusion of this batch|Still not covered|
|---|---|---|
|A14 Cancel|This upload combination PASS, FAIL before the fix kept|Download direction, other interrupt offsets, the full cancel matrix, successful cleanup not rechecked|
|A15 Resume|After a new process reconnects with the same isolated identity, it does not move again automatically: PASS|Real NAS/system mount point change, device disconnect as a whole still BLOCKED|
|A08|Stays FAIL|General real NAS safe publish/identity qualification not completed|
|A18|Stays FAIL|Separate real NAS delete/restore and successful delete not verified|
|UI|NOT RUN in this batch|The cgWindowNotFound conditions have not changed; not retried, and did not ask again to bring the window to the front|
|Delivery|Old 0.1.8 kept as it was|The fix candidate has no new install package/desktop acceptance yet; the old 20 items are not carried over as a full PASS of the new candidate|

No real NAS, model, account/credentials or default configuration was accessed; no permissions/system settings were changed, no software was installed, no real share was created and nothing was written to GitHub. Real model inference, network bandwidth and large-file performance were not tested. The required acceptance is not at 23/23 passed, so no repository is created and nothing is published publicly.
