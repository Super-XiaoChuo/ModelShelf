# SMB candidate experiment and unfinished items · 2026-11-15

The product is still **0.1.5, not finished yet: 14 PASS / 2 FAIL / 7 BLOCKED**. This time only a separate experiment was added; the production backend, the root README, the existing install/source ZIPs and the historical pass records were not changed.

## Actual progress this time

The new experiment run `run-a8d_hekq`: **27 tests / 0 failures / 0 errors**. It covers basic publish, no overwriting of the same name, a 16-thread race, a lost reply after commit, delayed commit, no blind resend, log write failure, identity/manifest replacement and more. An independent review led to strict type checks of log fields and generation records for historical objects, to avoid confusing booleans with floats and misreading reused object IDs; these changes exist only in the mock.

The model treats atomic no-overwrite, complete content, transaction identity and reliable proof of commit as explicit preconditions; having the same content or a transaction marker alone cannot claim a target. If any required proof is missing, the source is kept, and publish or cleanup is not retried automatically. Recovery rebuilds the client from JSON bytes, and there was no real process or server crash. Concurrency was only threads on one in-memory server, not several real SMB clients.

Three exact local reads of the fixed commit `d23682238913fb822bdc6229639d9f570a5bc5d1` failed. The patch, call path, ReplaceIfExists=0, object identity and error semantics are still NOT VERIFIED. The existing loopback service lacks the WRITE/SET_INFO needed for publish; no service was started and no NAS was accessed, so real protocol verification is NOT TESTED. Trusted receipts and generations of historical objects are only test preconditions; it cannot be assumed that real SMB provides them.

**Judgement: the candidate is worth further separate evaluation once the fixed source is obtained, but for now it is not enough to recommend connecting it to production.** The smallest next step is to make the authorized fixed source objects readable locally, then review the proofs the real interface can provide; if the proofs are still not enough, keep refusing safely, and do not switch to an ordinary overwriting rename. This time permissions were not widened and remote source was not fetched.

## Required acceptance items still unfinished

| Acceptance | Status | Still to do |
|---|---|---|
| A08 | FAIL | Prove and implement no-overwrite publish of complete packages on real SMB, then complete Mac↔NAS two-way moves, per-file verification and safe source cleanup. This is currently a product compatibility gap; signing in again cannot solve it. |
| A18 | FAIL | Deleting a synthetic package on a real NAS, and the app restoring directly from the system Trash; the existing local state tests cannot replace TCC/real system verification. |
| A15 | BLOCKED | Once A08 works, verify disconnect during a real transfer, remount, identity check and resume; local quit/restart and this mock do not replace it. |
| A02 | BLOCKED | Real NAS configuration, reopening and reconnecting for the current version. |
| A01 | BLOCKED | Actually open a copy unzipped from the exact 0.1.5 install ZIP and check the running identity. The build/unzip/signature checks have passed. |
| A05 | BLOCKED | Real UI recheck for the current version of uniform card size, alignment/font size of text of the same kind, layout on all four edges and minimum/default/large windows, including the new resume picker and status text. Old screenshots keep their original version identity. |
| A06 | BLOCKED | Real two-way drags of the complete folder package and five shards for the current version, with checks of the file results. |
| A21 | BLOCKED | Performance for the current version of the 306-card interaction, responsiveness during transfer, large files and the new member log. |
| A23 | BLOCKED | Add real screenshots of the current installed version's main interface, during transfer, and member details, and once all the above evidence is collected, archive and deliver again. |

The 9 items above are required. In addition, 10GbE, Thunderbolt and NFS (B01–B03) are NOT TESTED; Developer ID signing, notarization and running on a real macOS 14 machine are not verified; this is currently an ad-hoc development package. These limits do not pose as performance or compatibility results of this Mac.

Evidence entry point: `evidence/smb-candidate-20261115/`; the separate experiment source and how to reproduce it: `experiments/smb_candidate/README.md`. The full acceptance of the older version stays in `docs/ACCEPTANCE_0.1.5.md`. This time no real NAS, default account configuration, credentials or real models were accessed; there were no UI actions, permission changes, source deletions, service installs or public releases.
