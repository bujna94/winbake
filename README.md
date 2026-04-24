# Winbake

> Bake a Windows USB on your Mac.

Winbake is a small, native macOS app for turning a Windows ISO into a bootable
USB installer — one of the last things on macOS where your options are "run
an Electron app that feels wrong" or "memorise a sequence of `diskutil` and
`dd` incantations from a Reddit thread."

_Screenshot placeholder — add `docs/screenshot.png` once the UI settles._

## Features

- **Bring your own ISO.** Click or drag a Windows `.iso` onto Winbake.
  Grab one from [Microsoft's download page](https://www.microsoft.com/software-download/windows11) in Safari if you don't have one.
- **Safe by design.** The internal system disk is *filtered out in code*,
  not just hidden. Destructive actions are triple-confirmed.
- **Handles `install.wim > 4 GB`** via wimlib splitting, so a single
  FAT32 partition works on any UEFI PC.
- **Mac-native.** SwiftUI, vibrancy, SF Symbols, dark-mode-correct.
- **Zero telemetry.** No analytics, no crash SDK, no phoning home.

## Non-goals (v1)

- **No in-app Microsoft downloader.** Microsoft's public download flow
  is now a full SPA with no stable public API, so scraping it is a
  maintenance tax. Winbake links out to their download page and you
  hand the resulting file back. See [ROADMAP.md](ROADMAP.md) for what
  might change that.
- No Mac App Store — sandbox forbids raw disk writes and privileged helpers.
- No Linux / BSD ISO support (Windows only for now).
- No Legacy BIOS support; UEFI only.
- No auto-update in v1 (Sparkle may come later).

## Install

Grab the latest `.dmg` from the
[Releases page](https://github.com/bujna94/winbake/releases).
It's Developer ID signed and notarized by Apple, so macOS will open it
without Gatekeeper warnings.

## Build from source

### Prerequisites

- macOS 14+ with Xcode 15+ (Xcode 26 tested)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
  — `brew install xcodegen`
- Swift 5.9+ toolchain (ships with Xcode)

### Quick start (Debug, no signing)

```bash
git clone https://github.com/bujna94/winbake.git
cd winbake
xcodegen generate
open Winbake.xcodeproj
```

Hit **Run** in Xcode. Debug builds ad-hoc sign locally (`CODE_SIGN_IDENTITY=-`)
so you don't need a Developer ID cert to iterate on UI/services. The helper
tool won't actually be registerable with SMAppService without a real
signature, but the rest of the app works.

### Release (Developer ID + notarization)

You need:

- Apple Developer Program membership
- A **Developer ID Application** certificate in the login keychain
- Your Team ID (10-char alphanumeric)
- An **app-specific password** for your Apple ID
  ([create one here](https://support.apple.com/en-us/102654))

One-time: store notarytool credentials:

```bash
xcrun notarytool store-credentials "winbake-notary" \
  --apple-id "you@example.com" \
  --team-id  "ABCD123456" \
  --password "app-specific-password"
```

Then:

```bash
DEVELOPMENT_TEAM=ABCD123456 ./scripts/build-release.sh
./scripts/notarize.sh build/Winbake.dmg
```

Output lands at `build/Winbake.dmg`, signed, notarized, and stapled.

### Cutting a release via CI

Push a tag:

```bash
git tag v0.1.0
git push origin v0.1.0
```

`.github/workflows/release.yml` builds on a fresh macOS runner, signs with a
cert imported from Secrets, notarizes, builds the `.dmg`, and attaches it to a
GitHub Release. The required secrets are:

| Secret | What it is |
|---|---|
| `DEVELOPMENT_TEAM` | Your 10-character Apple Team ID |
| `APPLE_ID` | Your Apple ID email |
| `APPLE_APP_SPECIFIC_PASSWORD` | An app-specific password |
| `DEVELOPER_ID_CERT_P12_BASE64` | `base64 -i DeveloperID.p12` output |
| `DEVELOPER_ID_CERT_PASSWORD` | The .p12's export password |

## Architecture

Winbake is an app + privileged helper. The app is a standard SwiftUI +
MVVM-ish codebase; the helper is a launchd daemon registered via
`SMAppService`. They talk over XPC on the mach service
`com.winbake.Winbake.Helper`.

```
Winbake.app
├── Contents/MacOS/Winbake            ← SwiftUI app, runs as the user
├── Contents/MacOS/WinbakeHelper      ← CLI tool, runs as root via launchd
└── Contents/Library/LaunchDaemons/
    └── com.winbake.Winbake.Helper.plist
```

The service layer is protocol-first:

- `ISOProvider` — two implementations: `LocalFileISOProvider` and
  `MicrosoftISOProvider`. The MS endpoint logic is confined to
  `MSDownloader.swift` so when Microsoft shuffles their download page
  (they do, regularly) it's a single-file patch.
- `DiskService` — enumerates *removable* disks via DiskArbitration,
  filtering internal/system disks in code. Never surfaces them to the UI.
- `FlashService` — orchestrates the bake pipeline, reporting progress
  on an `AsyncStream<FlashProgress>`.
- `HelperClient` — the app's XPC client; every privileged operation goes
  through it.

### Why a helper?

Partitioning, raw writes, and daemon registration require privileges
that an App Store sandbox explicitly forbids. A small helper running as
root under launchd is the well-trodden Apple-endorsed approach; the app
itself stays unprivileged.

Connection authorization uses `SecCode` + a codesign requirement that
pins the caller to the same Team ID as the helper. Without that, any
local process could drive privileged disk operations.

### Why not sandboxed?

The app reads arbitrary files chosen by the user (an ISO) and talks to a
privileged helper. Both are off-limits in the App Store sandbox. Winbake
is distributed via Developer ID notarization — the same path used by
Transmit, Linear, 1Password, etc.

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md). Be kind — see
[`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md).

## License

[MIT](LICENSE) — see the file for the full text.

---

_Winbake is not affiliated with or endorsed by Microsoft Corporation.
"Windows" is a trademark of Microsoft Corporation._
