# Third-Party Notices

This repository includes third-party source code and other third-party components that remain subject to their own licenses.

## SplitView

- Upstream project: [stevengharris/SplitView](https://github.com/stevengharris/SplitView)
- Upstream source path: `Sources/SplitView`
- Local path: `NFBrowser/Shared/Layout/SplitView`
- License: MIT
- Included license text: `Vendor/SplitView/LICENSE`

The files in `NFBrowser/Shared/Layout/SplitView` were copied from the upstream `SplitView` project and may include local modifications.

## Zigzag browser import

- Upstream project: [ZigaoWang/zigzag](https://github.com/ZigaoWang/zigzag)
- License: Apache License 2.0
- Included license text: `Vendor/Zigzag/LICENSE`
- Copyright Zigao Wang

The browser-data readers under `NFBrowser/Features/Importer/Services` (`ChromiumBrowserImporter`, `ChromiumCrypto`, `FirefoxBrowserImporter`, `FirefoxCrypto`, `SafariBrowserImporter`, `CSVPasswordImporter`, `SignInCookieImporter`, and the SQLite copy reader) are adapted from Zigzag's import. They read another browser's files on this Mac and write into NF Browser's spaces. The Zigzag name, logo and trademarks are not used.

## SwiftTerm

- Upstream project: [migueldeicaza/SwiftTerm](https://github.com/migueldeicaza/SwiftTerm)
- Version: 1.20.0
- License: MIT
- License text: `Vendor/SwiftTerm/LICENSE`
