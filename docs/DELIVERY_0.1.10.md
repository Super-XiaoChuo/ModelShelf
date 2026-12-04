# ModelShelf 0.1.10 delivery

**Not finished overall: 17 PASS / 2 FAIL / 4 BLOCKED.** The extra evidence for A06/A21 in this round has passed; A08/A18 are still FAIL, A01/A02/A15/A23 are still BLOCKED. For the scope of each item see the [acceptance table](ACCEPTANCE_0.1.10.md); for the real UI/file/performance results and the incident write-up see the [test report for this round](A06_A21_0.1.10.md).

## File locations

Project root `/Users/user/Projects/Model_Switch`.

- `dist/ModelShelf.app`: Apple Silicon app.
- `dist/ModelShelf-0.1.10-arm64.zip`: install ZIP, with install instructions.
- `dist/ModelShelf-0.1.10-source.zip`: full source, dependency lock, scripts, tests, docs and evidence (generated; for the latest per-file identity see SOURCE_MANIFEST).
- `dist/SOURCE_MANIFEST.json`, `dist/SHA256SUMS.txt`, `dist/DELIVERY_CHECK.json`: per-file identity, archive checksums and the actual check report.
- `evidence/ui-a06-a21-0.1.9/`: this round's raw screenshots, logs, candidate binding, file checks and fix evidence. The old folder name is kept; it does not mean all images come from the same binary.
- `dist/releases/0.1.9/`: the old app, general manifest/report and PRESERVATION; the two old-version ZIPs are still at their original paths in dist, hashes unchanged.

Release App SHA-256 `b32f874de9b48896f3a6cfee4d25b76c5d3be639c11b68d052e2c2bcc1602681`; install ZIP SHA-256 `b3b1bf07ce995fa65b883e57d0df7af8e25290ed3aef6ce0d9d9c3e695de0ecc`. From candidate 2 → release, the only change in the 28 product sources is the About version string; the evidence keeps the original binary identity.

## Shortest install and use

Unzip the install ZIP, drag ModelShelf.app into your own Applications folder, then open it; pick the Mac folder on the left and the target folder on the right, look at the member details first, then drag a card to move the whole package. The safe publish compatibility gap for a normally mounted NAS is still not closed, so for now it is best to do acceptance only with synthetic data you can throw away; a local folder on the right cannot be called a NAS test. After a pause, a large member that was not finished is sent again from the start; when a published task continues, it first checks the full target and then cleans up the source.

Build: after installing Xcode/the command line tools, run `/bin/zsh scripts/build-macos.sh` in the project root; source archive: `python3 scripts/package-source.py`; separate verification from extracted source: `python3 scripts/verify-delivery.py --run-name <new-identifier>`. Dependency versions and the vendored libsmb2 SHA are locked in Dependency.lock.json and Vendor/libsmb2/SOURCE_LOCK.json; there is no need to download large models again or run inference.

## Environment and limits

Apple Silicon Mac, macOS 27.3, Swift 6.4, Xcode 27.1, arm64; declared minimum macOS 14, not verified on a real machine running 14. Strict verification of the ad-hoc signature passed; no Developer ID or notarization; global security settings were not changed. General real NAS identity/profile, real system mount reconnect, separate NAS deletion/restore and real Trash in this version still have gaps; isolated loopback/local APFS results are not used in place of these items. No real 10GbE/Thunderbolt bandwidth test.

Release build 20.63 seconds; the separate clean build from the extracted first source archive passed in 29.89 seconds. The installed release copy was started with an explicit new synthetic root; real screenshots of the main window and the 6-member details passed; 8 members unchanged, 0 transfer tasks. For the final archive check see dist/DELIVERY_CHECK.json; the final source package only adds reports and evidence, and the 132 build inputs match the separate build. The old continuous resize results are still carried over from the original version; this round only adds acceptance that was missing or affected by the fixes.

Release install screenshots: `evidence/ui-a06-a21-0.1.9/21-installed-010-main.jpg`, `22-installed-010-members.jpg`. The desktop check, launch arguments and member identities are in `installed-010-desktop-verification.json` in the same folder. The real screenshot taken during copying still belongs to its candidate: `15-candidate-source-members-copying.jpg`; the resume target check is `19-candidate2-verifying-target.jpg`; they are not rebound to the release binary.
