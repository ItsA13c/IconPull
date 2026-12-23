# IconPull

An iOS app that pulls every app icon out of an `.ipa` and saves them as PNGs.

1. Tap **Open IPA** and choose a file.
2. The icons appear in **Files › On My iPhone › IconPull › _App Name_ › `icon-1.png`, `icon-2.png`, …**

`icon-1.png` is the primary icon, followed by its dark and tinted versions, alternate icons, and any
App Store artwork in the archive. Each one is saved once, at the largest size the IPA contains
(normally 1024×1024). Tap an icon in the app to share it.

Extracting an app with the same name again replaces its earlier `icon-n.png` files.

## Install

Download `IconPull.ipa` from [Releases](../../releases). It is **unsigned**, so install it with a
sideloading tool that signs it for you. Requires iOS 17 or later.

## How it works

- `ZipArchive.swift`: a small memory-mapped ZIP reader; only the files needed are unpacked.
- `CatalogReader.m`: reads `Assets.car`, where the full-size icons live. iOS has no public API for
  this, so it uses the private CoreUI framework, which means the app can't go on the App Store.
- `IconExtractor.swift`: matches icons to `Info.plist`, falls back to loose PNGs, writes the output.

No dependencies, no network access. CI builds synthetic IPAs and runs the extractor on them in the
iOS simulator before anything is released.
