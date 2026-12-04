# A08 · 0.1.6 production SMB backend and real protocol evidence

**A08 as a whole is still not finished and stays FAIL.** This round finished wiring in the production backend, the restricted server identity contract, publish checks across connections/processes, and the handling of resume states. On the approved project-isolated loopback server, **all 20 different scenarios PASS** on the final release candidate. This is evidence for this backend and this server contract; it does not prove normal NAS compatibility, a fix for system-mounted SMB, or that the whole product is finished.

The count only uses the three final release runs below: 14 main-flow items + 4 extra safety items + 2 content-change-before-publish items. Earlier debug, v2, investigation after failures and repeated runs are not added to the pass count; several commands, several members or several assertions within one scenario are not split into more scenarios either.

- [Final 14-item report](../evidence/smb-loopback-v3/production-run-d8d314eca7fb4953bc7e032e52cebe01.json), recorded 2026-11-15 04:28:57 UTC.
- [Final 4-item report](../evidence/smb-loopback-v3/safety-run-a51dad1e15994ec9b1e53aa5ad8b174d.json), recorded 2026-11-15 04:30:34 UTC.
- [Report for the 2 content-change-before-publish items](../evidence/smb-loopback-v3/safety-run-dcf61d7bff68421899b01b0e3ddcbda0.json), recorded 2026-11-15 04:33:38 UTC.
- [Item-by-item summary of the 20 items with file hashes](../evidence/smb-loopback-v3/a08-production-0.1.6-summary.json): includes each command, the exit code, and the location and SHA-256 of stdout/stderr, task logs and real protocol logs.

## Where the production implementation lives

The call chain is the real app or Probe → `Coordinator` / `TransferEngine` → `SMBTransferEngine` → `SMBTransportAdapter` → `CSMBTransport` → the project's locked libsmb2 → a TCP loopback SMB 3.0.2 server. No test transfer implementation was swapped into the production protocol interface.

| Layer | Implementation and role |
| --- | --- |
| Explicit entry | `--smb-fixture` in `Sources/ModelShelf/main.swift`; `SMBSyntheticSession` verifies the project test root, APFS and the synthetic marker. A normal launch does not discover NAS credentials and does not wire in direct SMB automatically. |
| App scheduling | `Sources/ModelShelfDesktop/Coordinator.swift` stores the direct backend binding; when publish is unknown, restart, pause, cancel and rename must not bypass the kept state. "Continue" first does a read-only check; only after confirmation does continuing again handle source cleanup. |
| Real folders and members | `SMBScanner.swift` uses real remote listing, metadata and file reads to detect whole packages, indexes and GGUF shards; it refuses unsafe input such as duplicate relative members and shared hard links. |
| Transactions and resume | `SMBTransferEngine.swift` stores each node's identity, SHA-256, publish intent, original target name and cleanup progress. Full target verification and the object ownership check are run separately. |
| Real protocol | `SMBTransportAdapter.swift` / `Sources/CSMBTransport` use CREATE, QUERY_INFO, full QUERY_DIRECTORY, READ, WRITE, FLUSH, SET_INFO, CLOSE. Reads and writes are bound by the negotiated message size limit; files are streamed through the same open handle. |
| Dependency | `Vendor/libsmb2`, bound file by file by `SOURCE_LOCK.json`. The source is `LOCAL_WORKTREE_HASHED`; the requested repository commit has not been checked locally, and this does not pretend to be an exact checkout of that commit. |
| Acceptance runs | `ModelShelfProbe smb-fixture` calls the production scanning, transfer and scheduling code; `experiments/smb_loopback_v3/run_production.py` and `run_safety.py` only handle the isolated server, synthetic fixtures, fault boundaries and separate file checks. |

## Real identity and safe publish contract

The only qualified configuration at present is **`modelshelf-isolated-v3`**, with the address limited to `127.0.0.1`. The client stores the real NEGOTIATE ServerGuid, the share and the library root binding, and reads the standard `FileInternalInformation.IndexNumber`, `FileFsVolumeInformation.VolumeSerialNumber` and the CREATE creation time through the same open object.

This isolated server is backed by real APFS files. Before it first gives an object identity to the client, the server holds the object's real FD until the end of this ServerGuid process lifetime, so that an inode already reported cannot be reused within the same lifetime; a process restart creates a new ServerGuid. The client does not get the inode from the test control program, and does not treat a file name, identical content, an owner token or a random task number as object ownership. ServerGuid is a protocol namespace binding, not a server certificate.

This "no reuse + server lifetime" capability comes from an explicitly verified server implementation; **you cannot infer that any NAS meets this contract just because it returns non-zero file IDs**. Directory durable handles, forged 128-bit identities or private transaction receipts were not used as substitutes. For the detailed limits see the [identity contract](../Sources/CSMBTransport/IDENTITY_CONTRACT.md) and the [server notes](../experiments/smb_loopback_v3/SERVER.md).

Before publish, it first copies into a staging package, verifies all members, persists `intentPersisted`, then sends `FileRenameInformation` with `ReplaceIfExists=false` on the original object handle. An object with the same name is neither overwritten nor merged. When the result of the request is unclear, it saves `publicationUnknown` and keeps the original target and the files on both sides; the source staging name still existing does not prove that the request will not be committed later, so the publish is not sent again.

When reconnecting or resuming in a new process, it first checks the server/library root identity, then checks the final object and all members. Only when the same recorded object and the full content are confirmed does it enter the cleanup-pending state. A server restart, an unavailable identity capability, a foreign object with the same name and content, and so on, all stay UNKNOWN and keep the source.

Cleanup of a remote source file does the metadata check, SHA-256, a second metadata check and the disposition within the same DELETE handle. This handle refuses shared writes; a real two-connection test verified that an existing writer blocks this open, and that this open also blocks new writers. A CLOSE failure is still an uncertain cleanup result; the operation intent and the nodes already cleaned are persisted first, and resume does not repeat an uncertain delete just because it sees that the original path still exists. This sharing constraint does not claim to stop other authorized local processes from directly changing the test server's APFS backing files; for that there is a separate scenario where source cleanup stops after real content tampering.

## The 20 different scenarios of the final release

PASS below means the row's expected safe result was met. For scenarios expected to keep `publicationUnknown` or `cleanupPending`, PASS does not mean the move is done.

| Summary ID | Scenario | Status | Observed result |
| --- | --- | --- | --- |
| V3-01 | `roundtrip` | PASS | Six real members, nested attachments, an empty folder, a zero-byte file and about 2 MiB of synthetic weights moved fully in both directions; manifest/hashes compared separately on each side; the final path does not nest the package name twice. |
| V3-02 | `layouts` | PASS | Production scanning detected a single GGUF, a five-shard GGUF and a plain file folder and moved them in both directions; a package with a missing shard was refused and the publish count is 0. |
| V3-03 | `sharing` | PASS | Two separate real connections verified the deny-write DELETE sharing constraint in both directions; the same DELETE handle can read; writing works again after close; 65,537 bytes were actually observed being split into 65,536 + 1 byte requests. |
| V3-04 | `conflict` | PASS | The existing non-empty target with the same name stayed as it was, the source stayed as it was, no publish request was sent. |
| V3-05 | `cancel` | PASS | Stopped and cancelled after copy/verification and before publish; only this task's staging objects were cleaned up, the source was kept, nothing was published. |
| V3-06 | `reply-loss-after-commit` | PASS | The SET_INFO reply was lost after the server really committed; first UNKNOWN, the app's scheduling entry stayed protected; after reconnecting and a read-only confirmation, source cleanup continued; 1 publish request in total. |
| V3-07 | `close-error-after-commit` | PASS | A CLOSE error after a successful SET_INFO is not taken as "not published"; resumed through a check of the original object, not sent again. |
| V3-08 | `close-reply-loss-after-commit` | PASS | A lost CLOSE reply after publish kept the source; after reconnecting and checking the full target it continued, not sent again. |
| V3-09 | `deferred-commit` | PASS | The request really ran about 8 seconds late; an early resume was still UNKNOWN and did not resend because the staging name existed; after the delayed commit, a read-only confirmation, then continue. |
| V3-10 | `identity-expired` | PASS | After the commit, the server stopped providing the needed identity capability; UNKNOWN and the full source were kept, nothing was resent. This is not a made-up directory durable timeout. |
| V3-11 | `foreign-identical` | PASS | The final target was really replaced with a different object with the same content; same content does not give ownership; stays UNKNOWN, source kept. |
| V3-12 | `server-restart` | PASS | The real server was stopped and started again on the same port; the new ServerGuid was refused by the saved identity binding; stays UNKNOWN, source kept. |
| V3-13 | `cleanup-failure` | PASS | After the download finished, the real DELETE disposition was refused; the full local target and the remote source were kept, state cleanup pending; after an explicit resume, source cleanup finished. |
| V3-14 | `process-crash` | PASS | The real process exited after publish finished and before the success state was saved; a new process did a read-only confirmation and then continued; the source was not deleted early; 1 publish request in total. |
| V3-15 | `concurrent` | PASS | Two separate production processes first persisted their publish intents, then competed for the same target at the same time; exactly one fully succeeded and one was clearly refused; the loser's source is intact, no merge, no nesting. |
| V3-16 | `forward` | PASS | The remote target was really rewritten after publish while keeping inode, size and mtime unchanged; SHA-256 stopped source cleanup, the full original source was kept, no second publish. |
| V3-17 | `reverse` | PASS | The remote source was really rewritten while keeping inode, size and mtime unchanged; both the full local target and the changed remote source were kept; no DELETE disposition was sent. |
| V3-18 | `cleanup` | PASS | The process exited after really cleaning up one source member; cleanup progress had been persisted, the target was complete before and after the restart; cleanup of the remaining source resumed with no second publish. |
| V3-19 | Target staging member content damaged before publish (runner: `absent`) | PASS | A copied member was really rewritten, keeping inode, size and mtime unchanged; the production SHA-256 verification reported an error, publish count 0, the final target does not exist, the full source was kept and there was no delete request. |
| V3-20 | Source member content changed during copy (runner: `nonempty`) | PASS | The source was rewritten after the real member was copied, keeping inode, size and mtime unchanged; the production recheck went to `sourceChanged`, publish count 0, the final target does not exist, the changed source was kept and there was no delete request. |

The protocol log bound by all three reports contains 16 wire SET_INFO renames, 15 commits and 1 clear refusal. Local publishes in the download direction are not counted in the wire rename number; the three different packages in `layouts` each have their own valid publish, so the 16 requests must not be read as each of the 20 scenarios sending one request. Every single-intent scenario where a request was sent but its result is unknown was checked for no resend. The 21 server stop records in total include the two server generations of `server-restart`; the runner requires the process exit code after a controlled stop to be 0 and the server sanitizer/stderr to be empty.

## Candidate and input binding

| Evidence | SHA-256 / location |
| --- | --- |
| Real release `ModelShelfProbe` | `6e28a6efd977420c083670ee50926b2a32bc36579a367a9bfe55e875c39dacc7` |
| Real isolated server binary | `d57325a5df7911c1383b8da75af018db87510148624ead2ecdf5fc49e07488d0` |
| Server build record | [build-20261115T042034Z-0f572162427e48f88c077fcd42791513.json](../evidence/smb-loopback-v3/build-20261115T042034Z-0f572162427e48f88c077fcd42791513.json) |
| Release input record | [release-inputs-0.1.6.json](../evidence/smb-loopback-v3/release-inputs-0.1.6.json), file SHA-256 `0d3e5a6f1810788ef2f644bb1187afcd6483d1208987bbba4ace9596bca45338` |

When this page was generated, **120** inputs in total across Core, Coordinator, Probe, the C bridge, SafeFS, Vendor and Package matched the release record above item by item, and the three run reports use the same Probe/server hashes. The server uses the address/undefined sanitizers; the build record states clearly that the library source is local file hashes; the two server-only preauth lifetime fixes only apply to the test build copy.

The read-only environment check this time found Apple Silicon `arm64`, macOS **27.3 (26C5035r)**; the SMB server backing is a project-isolated APFS folder, listening only on the loopback address. The earlier host fields in `Dependency.lock.json` must not be taken as the measured operating system values for this run.

The later separate change to the app's UIEvidence renderer is outside the scope of this backend evidence. This page is not bound to the App executable after that change and does not pass off the old App hash as the final App; the final UI/install screenshots and the release inputs of the whole App are proven by their own separate report. If Core, Probe, the C bridge, Vendor or protocol-test-related code keeps changing, decide again whether the evidence on this page can still be used.

The raw stdout/stderr, journals and protocol logs are kept inside the project in `.test-data/smb-loopback-v3/run-d8d314eca7fb4953bc7e032e52cebe01`, `run-a51dad1e15994ec9b1e53aa5ad8b174d` and `run-dcf61d7bff68421899b01b0e3ddcbda0`. The summary JSON records the location and SHA-256 of each file; the source ZIP packs the reports, input records and reproduction code, and does not treat the whole test data root as a source dependency.

## Required scope not yet finished

| ID / scope | Conclusion of this round and remaining conditions |
| --- | --- |
| **A08: full safe SMB move** | **Still FAIL / not finished yet.** The `RENAME_EXCL` / ENOTSUP limit of normal system-mounted SMB is still there; this round did not establish a reliable identity contract for a real NAS, nor did it run a two-way whole-package qualification acceptance on a real NAS. The capabilities of this loopback server must not be generalized to general NAS compatible. |
| **A15: real NAS interruption and resume** | **Still not finished.** This round verified real protocol disconnects, delayed replies, process exits and server identity changes; disconnect, remount, mount path rename and resume of a system-mounted NAS during a transfer are still not done on this candidate. |
| **A18: separate delete and restore** | **Still not finished.** Safe source cleanup within transfer transactions is wired in; the separate "Delete model package/Restore" entry for direct SMB mode is not wired in, and the app explicitly blocks this entry. System Trash/TCC and real NAS deletion were not replaced by this round either. |
| Other coverage limits | These 20 items do not include a separate "existing empty folder target" scenario on the final candidate, disconnects at every offset during copy, large models over the test server's 8 MiB file limit, the 4 GiB boundary, long-running throughput/power use, or physical 10-gigabit/Thunderbolt bandwidth. Historical tests are not silently carried over as passes for this candidate. |
| UI and inference | This page is not a desktop drag/screenshot report and does not claim that real model inference is correct. UI geometry, App run images, install-and-open and other required acceptance are listed separately. |

All reads, writes, conflicts, replacements, cancels, faults and deletions were limited to the project's synthetic test root that the user authorized. No real NAS was connected, no system share was changed, no user credentials were read, no existing model was touched, nothing was published publicly, and no global system security setting was changed. Overall it should still be described as "not finished yet".
