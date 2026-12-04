# 0.1.7 UI-focused delivery

This round's three UI improvements and the six real AppKit images passed; the full product is still not finished; for details see ACCEPTANCE_0.1.7.md.

- App: `/Users/user/Projects/Model_Switch/dist/ModelShelf.app`
- Install: `/Users/user/Projects/Model_Switch/dist/ModelShelf-0.1.7-arm64.zip`
- Full source/locked dependencies/evidence: `/Users/user/Projects/Model_Switch/dist/ModelShelf-0.1.7-source.zip`
- Six images and geometry records: `/Users/user/Projects/Model_Switch/evidence/ui-0.1.7/`
- Workspace source: `/Users/user/Projects/Model_Switch/Sources/`
- Build: `/bin/zsh scripts/build-macos.sh`; synthetic UI reproduction: `python3 scripts/ui-appkit-evidence.py`.

SHA-256 of the App actually run for this version: `0e82bdace440e462fa4ff35027fd2e448d6d126404db41b8f4fd7ee5e791405a`. The install/source archive verification record is in `evidence/delivery-verification-ui-017.json`; the final file digests are in `dist/SHA256SUMS.txt`. Signing is ad-hoc, with no Developer ID signing or notarization. Build environment macOS27.3, Swift6.4, Xcode27.1, target arm64/macOS14+; macOS14 not tested in practice.

Shortest install: unzip the install ZIP and drag ModelShelf.app into your own Applications folder. The automatic verification this time only launched the project copy with explicit isolation arguments; the default configuration was not launched, and no real NAS was connected. To reproduce these images, run the UI script above; it only creates a new synthetic folder, and the App quits automatically after capture.

For the top, bottom and status color changes and the exact three sizes, see UI_0.1.7.md. The images are real AppKit view renderings; real mouse and desktop screenshots are still not accepted, and the NAS items do not become PASS because of this UI change. The original 0.1.6 ZIP/source package is kept in full; the old App/Probe and manifest are in dist/releases/0.1.6.

Archive unzipping, arm64/ad-hoc signing, dependency source integrity and the separate source build have PASSED; clean build 27.49 seconds. The images of the real run come from this project's dist copy; for the unzipped installed copy only the identical executable hash was checked, and this round does not claim any extra desktop operation acceptance for it. The final source package was repackaged after the report was included, and the build inputs were checked item by item against the separate build record; the final archive hash is in dist/DELIVERY_CHECK.json.
