# 0.1.6 delivery locations and boundaries

**Not finished yet.** A01–A23 are still 14 PASS / 2 FAIL / 7 BLOCKED; the old APFS passes keep their original version scope, and the 20 new items only stand for the qualified isolated SMB service. See ACCEPTANCE_0.1.6.md and A08_PRODUCTION_0.1.6.md for details.

All paths are relative to `/Users/user/Projects/Model_Switch/`:

|Deliverable|Location|
|---|---|
|Apple Silicon app|dist/ModelShelf.app|
|Install ZIP|dist/ModelShelf-0.1.6-arm64.zip|
|Complete relinkable source, dependencies, scripts|dist/ModelShelf-0.1.6-source.zip|
|Raw logs of the real protocol, task records and view evidence|dist/ModelShelf-0.1.6-protocol-evidence.zip|
|Item-by-item acceptance|docs/ACCEPTANCE_0.1.6.md, evidence/acceptance-status-0.1.6.json|
|Protocol evidence for 20 scenarios|evidence/smb-loopback-v3/a08-production-0.1.6-summary.json|
|Main window / member details views at three sizes|evidence/ui-0.1.6/*-appkit-view.png|
|Delivery check|dist/DELIVERY_CHECK.json, evidence/delivery-verification-production-016.json|

Shortest install steps: unzip the install ZIP, drag ModelShelf.app into your own Applications folder, then open it; on first launch, choose the model libraries. On the actual Mac, the .app with the same hash has been unzipped from the install ZIP and opened. Do not take the experimental direct-SMB profile to mean that an ordinary NAS is supported; the traditional mount path may still clearly report that it is not supported and keep the source. A move in normal use cleans up the source after verification and complete publishing, and only acts on confirmed packages.

Build: in the source folder run `/bin/zsh scripts/build-macos.sh`; for test and isolated service details see DEVELOPMENT.md and the A08 report. The source includes the actual Vendor source, an input lock for 97 dependencies, the full LGPL and relinking instructions; there are no network SwiftPM dependencies. An offline rebuild from separately unpacked source passed (about 26 seconds); paths affect binary metadata, so we do not claim the rebuild is byte-for-byte identical.

Signing: ad-hoc, not signed with a Developer ID, not notarized. Test host: Apple Silicon, macOS 27.3 (26C5035r), Xcode 27.1, Swift 6.4; minimum deployment target macOS 14, not accepted on a real macOS 14 machine. No real measurements of 10 GbE, Thunderbolt, large-model inference or real NAS device bandwidth.

The UI images come from the NSView cache of the actually running .app plus the actual window background; all six images passed and were checked by eye. They are not desktop screenshots; real two-way mouse dragging, continuous edge dragging, screenshots during a transfer and large-file interaction are still not done. The current session has no desktop control tool available; this is not described as a locked screen, and we do not ask for another unlock.

Still missing: a stable object identity contract / compatibility verification for third-party NAS; re-checking system mount renames and fake paths; standalone NAS permanent deletion and direct restore from the system Trash; acceptance of real screen/mouse/large-file interaction. This round the user explicitly forbade operations on the real NAS, system shares and existing models; this data was not touched. All failures and evidence from earlier versions are kept.
