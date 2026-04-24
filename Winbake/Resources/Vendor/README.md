# Vendor

This directory ships third-party binaries inside the app bundle.

Populate it by running:

```
./scripts/fetch-vendor.sh
```

That script depends on Homebrew and copies:

- `wimlib-imagex` (LGPLv3) — used by the helper to split `install.wim`
  into `install.swmN` parts so a FAT32 USB can hold a Windows 11 image.
- The dylibs wimlib-imagex links to, with install names rewritten so
  they load via `@loader_path` instead of the Homebrew prefix.

Both pieces of work are required because the runtime helper has no way
to resolve `/opt/homebrew/...` paths — the bundle must be self-contained.

## Licensing

wimlib is LGPLv3. MIT-licensed Winbake may link/invoke it so long as:

1. We keep wimlib's source available — we satisfy this by not modifying
   it and linking to upstream at <https://wimlib.net/>.
2. Users can replace the bundled binary with their own build. They can —
   this is an unencrypted file in `Contents/Resources/Vendor/`.

Do not commit the actual binaries to git. They're regenerated per build.
