# Security

This document covers the repository-specific security expectations for NF Browser contributors and maintainers.

## Secrets and Sensitive Data

- Never commit `.env`, signing credentials, private keys, notarization credentials, or any other secret material.
- Do not paste secrets into issues, pull requests, screenshots, or logs shared publicly.
- Keep local release credentials in `.env` and use `.env.example` as the template for required variables.
- Treat generated logs and exported artifacts as potentially sensitive until reviewed.
- Reproduce import failures with a temporary profile and synthetic data. Keep browser databases, session files, Keychain prompts, password exports and migration backups out of issues and pull requests.

## Updates

**NF Browser → Check for Updates…** checks the stable GitHub Releases feed. In **Settings → General**, users can opt into background checks from regular windows. These checks contact GitHub at most twice a day, send no browser history or account data and leave Sparkle's system profiling off. The app asks before downloading. After verification, the user can restart immediately or allow the prepared update to install on quit.

The source preview works without credentials. Builds without the NF Browser public key check for a published feed and compare the latest stable GitHub release tag with the installed version. The card can only link to that release for a manual update. It cannot download or install a package. Do not use another project's update key or feed.

Release builds use the [signed Sparkle appcast](https://sparkle-project.org/documentation/publishing/) at `https://github.com/yanffernandes/nfbrowser/releases/latest/download/appcast.xml`. The client requires a signed feed, a strictly newer integer build, a stable version and the matching NF Browser DMG URL. [Verification before extraction](https://sparkle-project.org/documentation/customization/) is required. Feed failures never expire, so losing the signing key requires a manual upgrade. Debug builds also support a signed test feed on loopback through `NFBROWSER_UPDATE_PREVIEW_PORT`. Release builds ignore that variable.

### Test the updater locally

Run `./scripts/test.sh` to resolve the pinned tools, then `./scripts/test-updates.py`. The second command runs the hosted suite with a disposable test key and a server on `127.0.0.1`. It checks an old version, a modified feed, a signed entry pointing outside the channel and an altered archive. The archive contains inert test data. The test needs no release credentials, never installs an update and removes its temporary key before starting the browser.

## Release Credentials

The current preview ships as source. For a local install, `./scripts/install.sh` signs the app with an available Apple Development identity or an ad hoc signature. Keep that build on your Mac. For a public binary, maintainers must prepare a separate [Developer ID build and submit it for notarization](https://developer.apple.com/support/developer-id/).

The optional distribution script `./scripts/build.sh` reads these local `.env` values.

- `TEAM_ID`
- `SIGNING_IDENTITY`
- `APP_SPECIFIC_PASSWORD_KEYCHAIN`
- `DEVELOPER_ID_PROFILE`

### Prepare a binary release

1. On the release Mac, run `./scripts/test.sh` to resolve the pinned Sparkle tools. The maintainer provisions the signing key once with `.build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account org.nflab.browser.updates`. Retain a protected backup of the private key outside the repository. Only the public key belongs in `NF_UPDATE_PUBLIC_KEY`.
2. Increase both version fields in `project.yml`. Use a three-part stable version and a build number larger than every previous build. Move any previous release output aside. Run `./scripts/build.sh` with the release credentials. The script embeds the public key from that Keychain account and targets the release Mac’s architecture to match Chromium. It creates a fresh disk image with `hdiutil`, verifies the signing team and submits the signed image for notarization.
3. Optionally write a short, plain-text summary in `build/NFBrowser-<version>.txt`. Run `./scripts/release.sh` to validate the signed, stapled DMG, check the enclosed app and generate a signed `build/appcast.xml`. Keep this file unchanged after signing.
4. Review the DMG, appcast and matching source before publishing. Attach all three to the same stable `v<version>` GitHub release and make it the latest release. Keep development builds and source-only previews out of this channel. Verify the upgrade from the previous public build on a test Mac. Neither script publishes to GitHub.

## Safe Working Practices

- Review `git status` and `git diff --cached` before every commit.
- Do not add private keys, provisioning profiles, or notarization credentials to the repository, even temporarily.
- Be careful when sharing crash logs, build logs, and environment output if they may include local paths, account identifiers, or signing details.
- Follow least-privilege access for Apple Developer and release infrastructure credentials.

## Embedded Agent Terminal

The embedded terminal launches the selected local CLI or an interactive shell as the signed-in macOS user. To make installed tools, user shell configuration, and local CLI sign-in available, the app's release configuration does not enable App Sandbox. A terminal process can access the files and network resources available to that user, subject to normal macOS permissions and prompts. Treat the selected agent CLI and its model/tool configuration as trusted local software.

NF Browser does not read or store provider credentials. Its browser-control bridge listens on loopback only while a terminal session is running and requires a random, session-scoped bearer token passed to that session. The bridge exposes the active tab's bounded page controls; it does not expose arbitrary JavaScript or file operations. Page content remains untrusted input, and the bundled skill's interaction rules are guidance rather than an operating-system security boundary.

The terminal panel discloses that CLI processes run with the user's macOS permissions. Product releases must retain this disclosure and document the sandbox change.

The terminal works in local builds. For a future Mac App Store build, maintainers would need to change the process host or disable the terminal to meet [Apple’s App Sandbox requirements](https://developer.apple.com/documentation/security/app-sandbox).

## Reporting Security Issues

If you discover a security issue or accidental secret exposure, do not open a public issue with exploit details or credential contents. Report it privately through [GitHub Security Advisories](https://github.com/yanffernandes/nfbrowser/security/advisories/new).
