# Candidate API harness v1 hand-over · 2026-11-15

Production ModelShelf is still **0.1.5, not yet complete: 14 PASS / 2 FAIL / 7 BLOCKED**. The new delivery is a standalone offline candidate tool. It is not connected to the app, and it does not start a server or access any SMB target.

## New evidence

| Check | Final result | Evidence |
|---|---|---|
| Real libsmb2 C API compile and link | PASS, current working tree 55 C + 38 headers; not a run proof for the pinned commit | `evidence/candidate-api-v1/build-20261115T024929Z-266e531f5c144a19bbeb716e6983b4e2-summary.json` |
| Binary offline command-line gate | 10/10 PASS; no SMB API executed | Same build summary and raw `.log` |
| New input/source-lock boundary tests | 17/17 PASS, 0 failures, 0 errors | `evidence/candidate-api-v1/offline-vz9zpp8u/report.json` and `tests.log` |
| Actual local dependencies and tool source lock | PASS, 93 dependency files and the probe/builder SHA match | `offline-check.json` in the same folder; `experiments/smb_candidate_api_v1/source-lock.json` |
| Exact acceptance and observation schema | 16 real-protocol scenarios defined; JSON parses; automatic Draft meta-schema validation not run | `experiments/smb_candidate_api_v1/ACCEPTANCE.md`, three `*.schema.json` |
| Real protocol run | **NOT RUN, 0 items** | No real observation; no false pass files are produced |
| New 0.1.5 desktop acceptance | **NOT RUN**; the current session has no desktop control tool | Isolated launch arguments checked statically; the app was not started and the default configuration was not read |

The 17 input/lock tests and the 10 C command-line tests are recorded separately. They are not added to the old 27 in-memory model tests, and they do not replace real NAS tests. The original build/test failures are kept in full: SDK metadata was not inside the dependency boundary, so the first build was refused; the current Python accepted deeply nested JSON, so the first unit test run failed; after the fixes the runs passed. The final build also removed the HOME override and is bound to the new tool source lock; earlier results keep their historical identity.

## Source version and interface findings

The connector summary handed over in this round checked the specified commit `d23682238913fb822bdc6229639d9f570a5bc5d1`. This time this Mac did not repeat the failed Git read and did not fetch; it read the existing working tree it was allowed to read and recorded the exact hash. This verifies the current code, but it cannot be used to claim that the pinned commit was compiled and run on this Mac.

The current working tree confirms Swift moveItem → Context.rename → smb2_rename_async, and ReplaceIfExists=0. After SET_INFO succeeds, CLOSE can still report an error; an allocation failure in the final CLOSE can also trigger the callback and then return a negative value. A future adapter must keep commit ambiguity, the original per-stage errors and the complete-once guard. For now only the real wrapper function is linked, and the command line cannot reach that call; no already-working protocol client was made up.

## Minimum conditions for next steps

1. A client build and dependencies that can be bound exactly to the specified pinned source; the existing working-tree hash is only an independent source.
2. An explicitly approved and verified writable loopback SMB runner, with WRITE/SET_INFO, full enumeration and read-back. Neither the existing read-only fixture nor the system smbd was started; no other service was installed.
3. An adapter that reliably observes object/server/share continuity, real commits and error stages; if the real API lacks these abilities, state UNKNOWN clearly; do not make up mock receipts or historical generations, and do not rely on an identical hash/nonce.
4. Then actually run R01–R16, keeping the source and staging, the original errors, late-commit observations and retry counts. An empty-folder conflict must prove that the original object's identity is continuous and that it is still empty; on any ambiguity, do not clean the source and do not blindly resend.

A08 FAIL, A15 BLOCKED and A18 FAIL stay. Even if loopback passes in future, real NAS moves in both directions and system Trash/TCC acceptance are still needed. For the 0.1.5 gaps in UI, install and open, screenshots and performance, see `ACCEPTANCE_0.1.5.md`; their status was not changed this time.

## Use and files

The entry point `experiments/smb_candidate_api_v1/offline_check.py` is offline by default; `--execute` is always refused. For how to run and rebuild, see `README.md` in the same folder. The delivery index is in `evidence/candidate-api-v1/DELIVERY.json`; the standalone ZIP is in `dist/ModelShelf-SMB-Candidate-API-v1-20261115.zip`. The original 0.1.5 install ZIP, source ZIP, root README, all production inputs and the old experiment packages are kept.

This round did not read account credentials/private configuration, did not change the SMB repository, system permissions or the production app, did not connect to a real NAS/models, did not delete sources and did not write to GitHub. Only the offline tool and its verification are done here; product acceptance is not done.
