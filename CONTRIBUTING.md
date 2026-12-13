# Contributing to NFBrowser

A useful first contribution can be a reproducible bug report, a test, a clearer setup step or a small fix. Browse [good first issues](https://github.com/yanffernandes/nfbrowser/contribute) and check for existing pull requests. For larger changes, open an issue to discuss the behavior and scope first.

## Build on a Mac

The deployment target is **macOS 15.4+**. Building requires full Xcode with a macOS 26 SDK. CI uses Xcode 26.6. We also tested Xcode 27.2 on macOS 26.6.2 with Apple Silicon. The Xcode version you choose can require a newer macOS than the app itself.

1. Fork [the repository](https://github.com/yanffernandes/nfbrowser/fork) if you plan to send a pull request. Clone your fork and create a branch.
2. Install Xcode, launch it once and finish the first-run setup. Install [Homebrew](https://brew.sh/) if CMake, Ninja or Lefthook are missing.
3. From the checkout, run the following commands.

```bash
./scripts/setup.sh
./scripts/check.sh
./scripts/test.sh
open NFBrowser.xcodeproj
```

Choose **NFBrowser → My Mac**. Debug builds use local signing. You can build and test without an Apple developer team, release credentials or an installed copy of NFBrowser.

Setup prepares the Chromium Embedded Framework (CEF), compiles its C++ wrapper and generates the Xcode project. It uses matching local tools or downloads checksum-verified releases into `.build/tools`. In a local Git checkout it installs Lefthook hooks. An extracted source archive works without Git hooks.

## Verify a source archive

If a preview includes a file ending in `-source.zip` and a matching `.sha256` file, download both from the same [NFBrowser release](https://github.com/yanffernandes/nfbrowser/releases). Save the pair in an empty folder. Open Terminal in that folder and run this command before extracting the ZIP.

```bash
shasum -a 256 -c NFBrowser-*-source.zip.sha256
```

Look for the ZIP filename and `OK`. If verification fails, stop and download the matching pair again. The checksum covers the attached ZIP. GitHub’s [automatically generated source archives](https://docs.github.com/en/repositories/working-with-files/using-files/downloading-source-code-archives) can have different checksums. After extracting the verified ZIP, open its top-level folder and follow [Build on a Mac](#build-on-a-mac) from step 2.

## Run the same checks as CI

| Goal | Command |
| --- | --- |
| Check formatting and lint without rewriting files | `./scripts/check.sh` |
| Apply formatting to a file | `./scripts/tool.sh swiftformat path/to/File.swift` |
| Compile without installing | `./scripts/xcbuild-debug.sh` |
| Build the app and run hosted tests | `./scripts/test.sh` |
| Regenerate Xcode after changing files or `project.yml` | `./scripts/generate-project.sh` |

For updater changes, run [the signed update checks](SECURITY.md#test-the-updater-locally) with `./scripts/test-updates.py` after the first test build. The script uses a temporary key and a local server.

`./scripts/test.sh` sets `TEST_RUNNER_CFFIXED_USER_HOME` to a new temporary directory and removes it on exit. It runs `NFBrowserTests`, including the space-switching regression tests. It leaves `/Applications/NFBrowser.app` alone. To test with a fresh build cache, set `NFBROWSER_DERIVED_DATA` to an empty directory. Use `NFBROWSER_JOBS=2` on a memory-constrained Mac.

The extension tests extract a local CRX fixture by default. To also download and check a live extension from the Chrome Web Store, run `TEST_RUNNER_NFBROWSER_LIVE_WEB_STORE=1 ./scripts/test.sh`.

New files belong in the appropriate directory under `NFBrowser/` or `NFBrowserTests/`. The generated Xcode project is ignored. The tracked `Package.resolved` supplies the dependency graph. When updating a package, review the regenerated pins in `NFBrowser.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` and copy the reviewed file to the repository root before running the generation script again.

### If the build stops

| Message or symptom | What to check |
| --- | --- |
| Command Line Tools selected, missing SDK | In Xcode → Settings → Locations, select the full Xcode app. Check `xcodebuild -version`. |
| `SwiftTermBuildInfoPlugin` requires approval | Review the plugin in the pinned SwiftTerm package and approve it in Xcode. The project scripts skip interactive validation only for their own `xcodebuild` process and require the checked-in package versions. Review changes to pins, plugins and scripts before running an unfamiliar branch. |
| Signing requires a development team | Select Debug and My Mac, regenerate the project and run `./scripts/test.sh`. Release signing is separate. |
| Missing CEF framework or wrapper | Check `cmake --version` and `ninja --version`. Run `./scripts/setup-cef.sh --force` to rebuild the local CEF directory. |
| A tool download fails verification | Check connectivity and the release version in `scripts/tool.sh`. Avoid bypassing the checksum. |

For a Chromium smoke test, first build the Debug app with `./scripts/xcbuild-debug.sh`. Run the executable in a disposable profile and inspect `report.json` in the printed directory.

```bash
smoke="$(mktemp -d)"
mkdir -p "$smoke/home" "$smoke/result"
CFFIXED_USER_HOME="$smoke/home" \
  .build/DerivedData/Build/Products/Debug/NFBrowser.app/Contents/MacOS/NFBrowser \
  --chromium-smoke-test "$smoke/result"
echo "$smoke/result/report.json"
```

## Send a pull request

- For third-party code or assets, link the source, identify the license and preserve the required notices. Include any changes in [the credits](THIRD_PARTY_NOTICES.md).
- Describe the problem, link the issue and explain how you verified the change. Keep unrelated formatting in a separate commit.
- Include a regression test for behavior changes. Use synthetic profiles and temporary files. For interface changes, include a short recording or screenshot with private data removed.
- Run both checks above. A local pre-commit hook formats and lints staged Swift files. Pre-push builds the app. GitHub runs the formatting and lint job and the build and test job on macOS.
- Disclose AI assistance for code, documentation, commits and review text. Review and take responsibility for everything submitted.
- Follow the [code of conduct](CODE_OF_CONDUCT.md). Read [SECURITY.md](SECURITY.md) before sharing logs. Use [private reporting](https://github.com/yanffernandes/nfbrowser/security/advisories/new) for vulnerabilities.

## Update a local installation

Installation is optional. Save your work and quit NFBrowser normally. If you are using a clean checkout of `main`, run `git pull --ff-only`. If you downloaded a release archive, unpack the next version in a fresh directory instead. Run setup, checks and tests again, then run `./scripts/install.sh --launch` to replace `/Applications/NFBrowser.app`.

The installer checks the new bundle and keeps the previous app under `~/Library/Application Support/NFBrowser Backups/`. To revert the app, quit it, move the current bundle aside and copy the saved `NFBrowser.app.previous` back as `/Applications/NFBrowser.app`. Back up your profile separately before changing versions. An app backup contains only the executable bundle.
