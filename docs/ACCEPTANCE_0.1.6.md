# 0.1.6 item-by-item acceptance

**Not yet complete: 14 PASS / 2 FAIL / 7 BLOCKED.** The status keeps the original APFS verification scope; 20 new production SMB protocol tests passed inside a clearly defined isolated loopback profile, and they cannot replace full product acceptance.

For the implementation and per-scenario evidence, see the [A08 production report](A08_PRODUCTION_0.1.6.md). The actual environment on this Mac is Apple Silicon, macOS 27.3 (26C5035r), Xcode 27.1, Swift 6.4. All verification used synthetic files; there was no real model inference and no measured 10GbE/Thunderbolt bandwidth.

|ID|Status|Observations and limits in this version|
|---|---|---|
|A01|BLOCKED|The 0.1.6 arm64 .app has started on a real Mac; opening the install archive and the installed copy passed. AppKit view rendering does not replace screen captures; full desktop acceptance is still missing.|
|A02|BLOCKED|New configuration / reconnect in a real new process / refusal on GUID change passed; reopening an actually mounted SMB root and a change of the system mount point were not tested.|
|A03|PASS|Over real SMB, a single GGUF, five shards, a complete MLX folder and a plain package passed in both directions, including empty folders/accompanying files; other APFS detection limits reuse the original evidence.|
|A04|PASS|A real minimal valid GGUF with a missing shard is blocked, nothing published; full coverage of a missing/out-of-range index reuses 0.1.4.|
|A05|BLOCKED|Actual AppKit layout at three sizes and 6 view renderings passed; size/font/four edges of 306 cards and member details were checked. Screen captures and observation of actual transfer status / dragging the window edge with the mouse are still missing.|
|A06|BLOCKED|The real Coordinator resume entry passed; this version has no real mouse drag in both directions, and the back end cannot replace that acceptance.|
|A07|PASS|In this version, copying in both directions over the real SMB protocol, hashing, and no duplicate nesting passed; a loopback on the same Mac does not pose as a different physical device, and cross-APFS-volume still cites the 0.1.4 evidence.|
|A08|FAIL|The production SMB back end/identity/resume is connected; 20 real isolated loopback scenarios PASS. Only the modelshelf-isolated-v3 identity profile is qualified; the ENOTSUP on a normally mounted NAS and the general NAS compatibility gap are still not closed.|
|A09|PASS|Historical scope kept; the full item was not rerun in this version: reuses the clearly labeled 0.1.4 evidence; this full acceptance was not rerun this round. Insufficient space, injected I/O, actual file permission failures; source and target states checked item by item.|
|A10|PASS|Over real SMB, before publish, a staged member was tampered with while keeping inode/size/mtime unchanged; SHA-256 caught it, source intact, nothing published.|
|A11|PASS|A source content change during copy with the same inode/size/mtime triggers sourceChanged, nothing published; a source content change during cleanup keeps both sides. Other APFS limits for extra files/links reuse the old evidence.|
|A12|PASS|Two independent production processes actually competed for the same target; only one finished, the other refused clearly and kept its source; a pre-existing conflict is also neither overwritten nor merged.|
|A13|PASS|Historical scope kept; the full item was not rerun in this version: new test that interrupts the second member: the first, finished member is re-hashed and reused, the unfinished member is sent again from zero. The real Probe exits 99 / after resuming in a new process it pauses before publish, source intact; GUI pause and successful source cleanup reuse the 0.1.4 historical scope.|
|A14|PASS|Cancel before publish only clears the task's staging data; cancel at UNKNOWN is refused, no resend. The full matrix of interruption during copy followed by cancel was not fully re-verified; the old APFS evidence is kept.|
|A15|BLOCKED|Real socket disconnect, delayed commit, service restart on the same port, new GUID / loss of identity capability verified; actual mount rename / fake folder and real NAS disconnect not tested.|
|A16|PASS|A real process exited 87 after publish and before the log; a new Coordinator/Probe checked read-only and found cleanupPending, then explicitly continued source cleanup, no duplicate publish.|
|A17|PASS|Over real SMB, cleanup refusal and resume after the process exited with 1 member already deleted passed; same-length target corruption / source change both stop further source cleanup.|
|A18|FAIL|direct-SMB standalone manual delete/restore is not connected and is explicitly disabled, so virtual paths cannot enter POSIX. The NAS permanent delete and system Trash/TCC gaps still FAIL.|
|A19|PASS|Historical scope kept; the full item was not rerun in this version: reuses the clearly labeled 0.1.4 evidence; this full acceptance was not rerun this round. Chinese/space paths, overlapping roots, links pointing outside, shared caches and an out-of-range index block dangerous operations.|
|A20|PASS|Reading real FS space and member size/mtime passed; an unknown total capacity shows as not provided; keeping modification times on the new SMB path has limits. The old APFS date/search PASS scope is kept.|
|A21|BLOCKED|The AppKit layout at three sizes with 306 scanned cards passed; the main fixture of about 2MiB verifies 64KiB streaming I/O and does not represent large-model throughput/memory/mouse response.|
|A22|PASS|Real journal/newprocess/Coordinator restart, UNKNOWN and per-member delete intent passed. The default configuration was not read and no password was written into the task log.|
|A23|BLOCKED|0.1.6 app/ZIP/relinkable source/dependencies and evidence are archived; the three real screen states, mouse drag and the NAS items are still missing; overall not yet complete.|
|B01|NOT TESTED|Historical scope kept; the full item was not rerun in this version: reuses the clearly labeled 0.1.4 evidence; this full acceptance was not rerun this round. No measurement on a real 10GbE link|
|B02|NOT TESTED|Historical scope kept; the full item was not rerun in this version: reuses the clearly labeled 0.1.4 evidence; this full acceptance was not rerun this round. No measurement on a real Thunderbolt link/volume|
|B03|NOT TESTED|Historical scope kept; the full item was not rerun in this version: reuses the clearly labeled 0.1.4 evidence; this full acceptance was not rerun this round. NFS and other mount protocols not tested|

Machine-readable evidence index: `evidence/acceptance-status-0.1.6.json`. Old-version app/ZIP/screenshots are kept in full; version identities are not rewritten.

For the UI-specific evidence, see [UI_0.1.6.md](UI_0.1.6.md); it does not replace screen/mouse acceptance.

For the full delivery locations and the shortest steps, see [DELIVERY_0.1.6.md](DELIVERY_0.1.6.md).
