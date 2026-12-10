# Velvet

Boot iOS 26 — and more — on your iPhone.

Velvet is a small jailbroken-iOS app (iPhone 8 Plus, A11, iOS 16.7.x, Dopamine
rootless) that downloads or imports a simulator runtime, prepares it with one
of three boot engines, and boots it through the Sim26Booter helper.

## Flow

1. **Target** — iOS 26 (default), or iOS 27 / iOS 18 (experimental, Sol only).
2. **Engine** — Solarium (default), Legacy (fallback), Sol (experimental).
3. **Device profile** — iPhone 8 Plus (native) or a spoofed profile.
4. **Download** — streamed to disk, resumable, optional SHA-256 check. Files
   stay until you delete them in **Settings**.
5. **Set Up** — extracts/validates the `.simruntime`, applies the engine
   overlay.
6. **Boot** — enabled once setup succeeds.

## Layout

```
Velvet/
  App/        app delegate
  Core/       paths, state, catalog, downloads, SHA-256, process, zip
  Engines/    VLVEngine base + Solarium / Legacy / Sol, VLVBooter bridge
  UI/         single-screen flow, settings, log viewer
Resources/    Info.plist, catalog.json
scripts/      Xcode project generator
Makefile      Theos build (rootless .deb)
.revyl/       cloud simulator build recipe
```

## Building the .deb (device)

Requires [Theos](https://theos.dev) and a `$THEOS` checkout.

```sh
make package FINALPACKAGE=1
```

The package installs `/var/jb/Applications/Velvet.app` and refreshes the icon
cache on install (`iphoneos-arm64`, rootless).

## Building for the iOS Simulator (Revyl)

```sh
python3 scripts/gen_xcodeproj.py     # regenerate after adding/removing files
revyl build --build-profile development --platform ios
revyl device start --platform ios --build-version-id <id>
```

Simulator builds replace the jailbreak-only pieces with stubs
(`TARGET_OS_SIMULATOR`): downloads generate a structurally valid placeholder
runtime, the boot helper is simulated, and the UI is identical. Nothing about
the device path is compiled differently on the simulator beyond those stubs.

## Boot contract (v1)

Velvet does not contain the simulator boot machinery. It drives a helper,
`sim26booter`, shipped by the companion package `com.hxrizxn.velvet.booter`
(built from [Sim26Booter](https://github.com/khanhduytran0/Sim26Booter), MIT).

Velvet looks for it at:

```
/var/jb/usr/bin/sim26booter
/var/jb/usr/local/bin/sim26booter
/usr/bin/sim26booter
```

It is invoked as:

```
sim26booter --runtime <path> --target <id> --profile <id> --engine <id> [engine flags]
```

Engine flags:

| Engine   | Flags |
| -------- | ----- |
| Solarium | `--mode stable` |
| Legacy   | `--mode legacy` |
| Sol      | `--mode experimental --passthrough gpu,hid --translate-unsupported` |

If the helper is missing, **Boot** fails with an actionable message; Velvet
never reports a fake successful boot on a real device.

## Payload formats

- `.simruntime` bundle (directory) — copied into the runtime directory.
- `.zip` — extracted on-device (stored + deflate, ZIP64, symlinks, exec bits).
- `.dmg` — not supported on-device; extract a `.simruntime` first.

Catalog entries live in `Resources/catalog.json`. Empty `url` disables
**Download** for that target; **Import Image** (Files) still works.

## Credits

- [Sim26Booter](https://github.com/khanhduytran0/Sim26Booter) by khanhduytran0 (MIT)
- Icon and app by Hxrizxn
