# Contributing to Winbake

Thanks for your interest! Winbake is a small, focused app — the bar for
inclusion is "does this make the core Windows-USB workflow better or more
reliable on macOS?" Feature creep is politely declined.

## Ground rules

- Be kind. See [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md).
- Discuss significant changes in an issue before opening a PR.
- One logical change per pull request. Small PRs get merged; large PRs get
  stuck in review.
- No new third-party dependencies without prior discussion. Apple-native
  frameworks first.

## Dev environment

- macOS 14+, Xcode 15+ (Xcode 26 tested)
- Swift 5.9+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Getting started

```bash
git clone https://github.com/bujna94/winbake.git
cd winbake
xcodegen generate
open Winbake.xcodeproj
```

The `Winbake.xcodeproj` is **generated** and ignored by git. Edit
`project.yml` instead and re-run `xcodegen generate`.

### Run in debug without signing

The Debug configuration sets `CODE_SIGN_IDENTITY=-` so you can build and run
without a Developer ID cert. The privileged helper won't actually be
registerable with SMAppService until the binary is signed by a real Team ID,
but the UI and non-privileged services work fine.

## Layout

```
Winbake/            — main app target (SwiftUI)
  App/              — @main entry point
  Views/            — one SwiftUI view per step of the flow
  ViewModels/       — ObservableObject state
  Services/         — ISO / Disk / Flash / XPC
  Models/           — value types
  Resources/        — asset catalog
WinbakeHelper/      — privileged helper tool (launchd daemon)
Shared/             — code compiled into both targets (XPC protocol)
Tests/WinbakeTests/ — unit tests
scripts/            — build + notarize shell scripts
.github/workflows/  — CI
```

## Pull requests

- Describe *why*, not just *what*.
- Add or update tests where it's reasonable. Tests must pass locally.
- Keep formatting consistent with the surrounding code.

## Security issues

Please **don't** open a public issue for security-sensitive reports. Email
the maintainer instead (see `README.md`).
