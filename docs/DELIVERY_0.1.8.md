# 0.1.8 mouse issue fix delivery

**Not finished yet.** The real title-drag text selection in 0.1.7 was reproduced and fixed; the real window/mouse recheck of 0.1.8 is blocked by cgWindowNotFound. All data is only in this project's synthetic folders. Full status 14 PASS / 2 FAIL / 7 BLOCKED, see ACCEPTANCE_0.1.8.md.

Delivery locations (all relative to /Users/user/Projects/Model_Switch):

- App: dist/ModelShelf.app
- Install ZIP: dist/ModelShelf-0.1.8-arm64.zip
- Full source and locked dependencies: dist/ModelShelf-0.1.8-source.zip
- Installed copy: .test-data/install-check-ui-018-final/ModelShelf.app
- Real screen screenshots of the old version and failed attempts: evidence/ui-mouse-0.1.7/; no final 0.1.8 run screenshot
- Install/source check: evidence/delivery-verification-ui-018-final.json
- Separate clean build: evidence/source-clean-build-ui-018-final.log

Apple Silicon arm64; actual machine macOS 27.3, Swift 6.4; target macOS 14+, 14 not tested yet. Ad-hoc signature, no Developer ID signature/notarization. This separate build took 27.15 seconds; this says nothing about transfer performance. ZIP extraction, full source hashes, third-party licenses, version/architecture/signature have passed. 119 core/coordinator/Probe/dependency files are unchanged from 0.1.7; protocol and mock tests were not rerun.

Shortest install: unzip the install ZIP to get the .app, or drag it into your own Applications folder. For the current synthetic follow-up test, do not open it with a normal double-click that reads the old configuration; use the isolated instance that is already running. The launch arguments and exact hash are in evidence/ui-mouse-0.1.7/final-launch.json. If it has to be reopened, first make sure no task is active, then run the argv in that record; do not start a second instance.

SHA-256 of the executable in this round: `6f44c91a1bb10903ae1dc375ba562006c5c5a3f5e2de7053a45847a7b4c53570`. The real window was not obtained; a started process does not count as screen/mouse acceptance. What remains: just bring the full ModelShelf main window to the front in a usable state, then follow UI_MOUSE_0.1.8.md to continue the MLX/5-shard mouse round trip and the continuous resizing of the main window/details.
