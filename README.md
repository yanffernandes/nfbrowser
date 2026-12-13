<div align="center">
  <img width="92" height="92" src="assets/icon.png" alt="">
  <h1>NFBrowser</h1>
  <p>A native macOS browser with vertical tabs, isolated spaces and a terminal for AI agents.</p>
  <p><a href="https://browser.nflab.org/">Website</a> · <a href="#try-it-on-your-mac">Build</a> · <a href="CONTRIBUTING.md">Contribute</a> · <a href="https://github.com/yanffernandes/nfbrowser/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22good%20first%20issue%22">Good first issues</a></p>
  <a href="https://github.com/yanffernandes/nfbrowser/actions/workflows/build-and-test.yml"><img alt="macOS checks" src="https://github.com/yanffernandes/nfbrowser/actions/workflows/build-and-test.yml/badge.svg?branch=main"></a>
  <a href="#try-it-on-your-mac"><img alt="macOS 15.4+" src="https://img.shields.io/badge/macOS-15.4%2B-2755a2"></a>
  <a href="LICENSE"><img alt="GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-28664b"></a>
</div>

[![A trip to Kyoto in NFBrowser. The Travel space keeps maps and tickets pinned on the left, the guide stays open in the middle, and a local agent groups the stops by day on the right.](assets/nfbrowser.jpg)](https://browser.nflab.org/)

## Everyday browsing

- **Organize your sidebar.** Keep favorites at the top, pin pages inside folders and drag tabs into order. Switch spaces to move between accounts without mixing their cookies and site storage.
- **Personalize each space.** Click the space name or palette icon to change its name, icon, color or engine. Pick a preset that follows the system appearance or choose a custom color. Select **Automatic** to restore the original color.
- **Resize the sidebar.** Drag its inner edge or double-click the divider to reset the width. Narrow layouts switch to icons. The browser remembers the width on each side, including when the sidebar floats.
- **Keep your place.** Preview links in Peek or compare two pages in Split View. Use **⌘⇧T** to reopen the last closed tab or pick one in **History → Recently Closed**. The tab returns to its space and, if still available, its folder.
- **Choose the engine per space.** Start with WebKit or use Chromium through CEF. Compare the same site in both engines, preview viewport sizes and adjust content blocking per space.
- **Work alongside an agent.** Open the terminal from the toolbar and run a local CLI next to the current page. An agent can inspect the page and use browser actions. The terminal runs with your macOS permissions. Review [how agent access works](SECURITY.md) before connecting a tool.

## Try it on your Mac

NFBrowser is an experimental [NFLab](https://nflab.org/) project. The current preview is distributed as source. The app targets **macOS 15.4+**. To build, use a Mac that can run full Xcode with the macOS 26 SDK. CI uses Xcode 26.6. Local tests also run on Xcode 27.2 with Apple Silicon.

```bash
git clone https://github.com/yanffernandes/nfbrowser.git
cd nfbrowser
./scripts/setup.sh
./scripts/test.sh
```

Setup checks the tools, prepares Chromium and generates `NFBrowser.xcodeproj`. Install [Homebrew](https://brew.sh/) if you need CMake, Ninja or Lefthook. The test command builds the app in the checkout and uses a temporary browser profile. It needs no signing team. See the [contributor guide](CONTRIBUTING.md) for SwiftTerm plugin approval and troubleshooting.

Before extracting an attached source ZIP, [verify its SHA-256 checksum](CONTRIBUTING.md#verify-a-source-archive).

To use Xcode, run `open NFBrowser.xcodeproj` and select **NFBrowser → My Mac**. To install a local development build, quit any running copy of NFBrowser and run `./scripts/install.sh --launch`. This updates `/Applications/NFBrowser.app`. Read the [update and recovery instructions](CONTRIBUTING.md#update-a-local-installation) before switching versions.

Choose **NF Browser → Check for Updates…** to check for a stable release. Automatic checks are optional in **Settings → General**. A signed release shows a card in the lower-right corner with release notes, download progress and a choice of when to restart. Source builds without the release key use the [manual update steps](CONTRIBUTING.md#update-a-local-installation).

## Bring your tabs

Use **File → Import from Another Browser…**. With Arc, the Bookmarks option includes saved spaces, tabs, pinned folders and favorites. History includes download records. Each category is optional. Keep the old browser until you have checked your spaces. Some websites require another sign-in. Extensions and browser preferences stay with the old browser.

The importer also supports Chrome, Dia, Edge, Brave, Vivaldi, Opera, Firefox, Zen, Safari and password CSV files. Available categories depend on the source.

## Chromium limits

The bundled Chromium 154 build lacks Widevine and the H.264, AAC and HEVC codecs. Some streaming services and videos will not play. Chrome Sync and Chrome Web Store extensions are unavailable in embedded Chromium tabs. Google may decline sign-in. Try a WebKit space if a site is incompatible.

## Contribute

[Pick a starter issue](https://github.com/yanffernandes/nfbrowser/contribute), read the [roadmap](ROADMAP.md) or [report a reproducible bug](https://github.com/yanffernandes/nfbrowser/issues/new/choose). Please follow the [code of conduct](CODE_OF_CONDUCT.md) and [report security issues privately](https://github.com/yanffernandes/nfbrowser/security/advisories/new).

## License and credits

NFBrowser is free software under the [GNU GPLv3](LICENSE) and comes without warranty. See [credits and third-party licenses](THIRD_PARTY_NOTICES.md) for the original authors, modifications and component licenses.
