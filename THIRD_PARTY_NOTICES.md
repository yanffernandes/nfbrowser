# NF Browser credits and licenses

## Project history

NF Browser is a modified version of [Ora Browser](https://github.com/the-ora/browser/tree/4e6cfd1c35a374aaddae495f3ae241521d0ca4ed). We thank the Ora Browser contributors for the original macOS browser.

The NF Browser contributors began modifying the project on October 4, 2026. Changes include the agent terminal, Chromium support, browser imports, split tabs and updates to the sidebar. The [commit history](https://github.com/yanffernandes/nfbrowser/commits/main/) records individual changes and authors.

NF Browser is distributed under the [GNU General Public License version 3](LICENSE), without warranty. The components below retain their own licenses. In the Mac app, choose **NF Browser → About NF Browser → Show Licenses in Finder** to read the notices offline.

## Included source and scripts

- [SplitView](https://github.com/stevengharris/SplitView) by Steven Harris. The files in `NFBrowser/Shared/Layout/SplitView` come from `Sources/SplitView` and may include local changes. [MIT](Vendor/SplitView/LICENSE).
- [Zigzag](https://github.com/ZigaoWang/zigzag). Copyright 2026 Zigao Wang. We modified its browser import readers to populate NF Browser spaces. The changes cover `ChromiumBrowserImporter`, `ChromiumCrypto`, `FirefoxBrowserImporter`, `FirefoxCrypto`, `SafariBrowserImporter`, `CSVPasswordImporter`, `SignInCookieImporter` and `SQLiteCopyReader` in `BrowserImportTypes.swift`, all under `NFBrowser/Features/Importer/Services`. Zigzag branding and artwork are excluded. [Apache License 2.0](Vendor/Zigzag/LICENSE) and [upstream notice](Vendor/Zigzag/NOTICE).
- [mark.js 8.11.1](https://github.com/julkue/mark.js/tree/8.11.1) by Julian Kühnel. Find in Page uses `NFBrowser/Resources/WebScripts/mark.js`. [MIT](Vendor/mark.js/LICENSE).
- [Chromium Embedded Framework](https://github.com/chromiumembedded/cef/tree/14c5a08). The macOS message pump in `NFChromiumRuntime.mm` adapts the cefclient example. [CEF license](Vendor/ChromiumEmbeddedFramework/LICENSE). The setup script downloads CEF 154.0.34 with Chromium 154.0.8037.98. The distribution includes `Vendor/CEF/dist/CREDITS.html`, copied to the app's Licenses folder as `Chromium-Credits.html`.

## Swift packages

The versions come from `Package.resolved` and include transitive and build dependencies.

| Package | Version | License |
| --- | --- | --- |
| [FaviconFinder](https://github.com/will-lumley/FaviconFinder) | 5.1.5 | [MIT](Vendor/FavIconFinder/LICENSE) |
| [Inject](https://github.com/krzysztofzablocki/Inject) | 1.6.0 | [MIT](Vendor/Inject/LICENSE) |
| [PunycodeSwift](https://github.com/futamura/PunycodeSwift) | 3.0.0 | [MIT](Vendor/PunycodeSwift/LICENSE) |
| [SafariConverterLib](https://github.com/AdguardTeam/SafariConverterLib) | 4.2.2 | [GNU GPLv3](LICENSE) |
| [Sparkle](https://github.com/sparkle-project/Sparkle/tree/2.10.1) | 2.10.1 | [MIT and bundled component notices](Vendor/Sparkle/LICENSE) |
| [Swift Argument Parser](https://github.com/apple/swift-argument-parser) | 1.5.0 | [Apache 2.0 with Runtime Library Exception](Vendor/swift-argument-parser/LICENSE) |
| [swift-psl](https://github.com/ameshkov/swift-psl) | 1.1.182 | [MIT](Vendor/swift-psl/LICENSE) |
| [SwiftSoup](https://github.com/scinfu/SwiftSoup) | 2.13.9 | [MIT](Vendor/SwiftSoup/LICENSE) |
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) | 1.20.0 | [MIT](Vendor/SwiftTerm/LICENSE) |

The swift-psl resources use the [Public Suffix List](https://publicsuffix.org/list/). Its data is available as [source text](https://github.com/publicsuffix/list/blob/6cd82aff889e3d64e5e03bc5c1f43da1934a960a/public_suffix_list.dat) under the [Mozilla Public License 2.0](Vendor/PublicSuffixList/LICENSE).
