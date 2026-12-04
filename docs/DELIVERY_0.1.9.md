# 0.1.9 native resize fix delivery

**The extra UI evidence and install package update for this round are done; the full product is not finished yet: 15 PASS / 2 FAIL / 6 BLOCKED.** See ACCEPTANCE_0.1.9.md for each item; these UI sub-items passing must not be taken as the general NAS tool being finished.

Project root: `/Users/user/Projects/Model_Switch`.

|Deliverable|Exact location (relative to project root)|
|---|---|
|Apple Silicon app|dist/ModelShelf.app|
|Install ZIP|dist/ModelShelf-0.1.9-arm64.zip|
|Full source, locked dependencies, build scripts, docs and evidence|dist/ModelShelf-0.1.9-source.zip|
|Checksum list/archive check|dist/SHA256SUMS.txt; dist/DELIVERY_CHECK.json|
|Unzipped installed copy that was actually opened|.test-data/install-check-ui-019-final/ModelShelf.app|
|Real screenshot of the main window|evidence/ui-native-0.1.9/15-installed-main.jpg|
|Real screenshot of member details|evidence/ui-native-0.1.9/16-installed-members.jpg|
|Main window/details continuous resize records|evidence/ui-native-0.1.9/manual-resize-verification.json; member-manual-resize-verification.json|
|MLX real mouse round trip/content verification|evidence/ui-native-0.1.9/mlx-roundtrip-check.json|
|Separate clean build|evidence/source-clean-build-ui-019-final.log|
|Extraction, source, signature verification|evidence/delivery-verification-ui-019-final.json|
|Installed version real run binding|evidence/ui-native-0.1.9/installed-desktop-verification.json|
|Old version kept|dist/releases/0.1.8/; the two 0.1.8 ZIPs are unchanged|

Shortest install: unzip the install ZIP to get the .app; you can put it in your own Applications folder. Within the current synthetic-data-only acceptance limits, use the installed copy that is already open, or reopen it with the argv in `evidence/ui-native-0.1.9/installed-launch.json`; quit the existing instance first. Do not open it with a normal double-click that reads the old default configuration, which may point to a real NAS. This round did not change the default configuration or the user's model library. Everyday install and build instructions are in docs/INSTALL.txt; after extracting the source, run `/bin/zsh scripts/build-macos.sh` in the ModelShelf folder.

Actual environment: Apple Silicon arm64, macOS 27.3 (26C5035r), Swift 6.4, Xcode 27.1; declared minimum macOS 14, not tested on 14. Final App SHA-256: `af5c20dd07030867dbece19e4af044ed7d64ba4f6549c3431ac6837873381265`. Ad-hoc signature verification passed, no Developer ID signature/notarization. Global security settings were not changed.

The separate build from extracted source passed in 28.07 seconds; this is not a transfer speed. Installed version PID 84424, main window 1440×992 / 306 cards, details 800×712: 6211 / 53 checks respectively, 0 failures. Main image 15 (2880×1984) and details image 16 (1600×1424) are real full-window screenshots taken with CUA. 09/10/12/13/14 are all Stage Manager thumbnails and have been explicitly excluded. Continuous resizing of the main window and details was run on the candidate 0.1.9-dev: 11 size samples for the main window, 88 for details; the font/layout end audit passed; the samples in between are sizes only, and no full pixel check of every frame is claimed.

The 28 product sources were compared one by one from candidate `ddb8f145…` to the release; only the About version string changed; font/layout/transfer code is the same, see release-source-binding.json. The native resize and MLX task evidence is still bound to the candidate and has not been rewritten as a release rerun. The five-shard round trip is the original 0.1.8 evidence. Separate same-side / missing-shard / other drag starting points and sustained interaction with large files still have items not yet covered.

0.1.9 includes the fix that pins the font of the real underlying table header in details, font assertions before and after drawing, and the offline cancel state fix that had already passed separately on a real isolated loopback. The old 20 backend scenarios were not rerun in this round, and no mock was run. The synthetic model layout does not stand for real model inference. No NAS/10GbE/Thunderbolt performance claim is made.

Real NAS safe publish compatibility A08 is still FAIL, real NAS disconnect/mount rebinding A15 is still BLOCKED, separate deletion and restore in the app A18 is still FAIL; for the other gaps see the item-by-item table. No real NAS was connected, no system share was changed, and no existing model was touched. cancel_reconnect_v018 and ui_header_font_v019 in the experiments folder keep their identity as historical recheck scripts, and some depend on fixed historical paths; including the source does not mean they can be rerun directly from any extraction path. The release build script does not depend on these experiment paths.
