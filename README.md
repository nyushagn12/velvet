# Velvet

Boot iOS 26 — and more — on your iPhone.

Velvet is a small jailbroken-iOS app (iPhone 8 Plus, A11, iOS 16.7.x, Dopamine
rootless) that downloads or imports a simulator runtime, prepares it with one
of three boot engines, and boots it through the Sim26Booter helper.

## Flow

1. **Target** — iOS 26 (default), or iOS 27 / iOS 18 (experimental, Sol only).
2. **Engine** — Solarium (default), Legacy (fallback), Sol (experimental).
3. **Device profile** — iPhone 8 Plus (native) or a spoofed profile.
4. **Get the runtime** — download from the catalog, import a `.simruntime` /
   `.zip` from Files, or paste a direct link. Files stay until you delete them
   in **Settings**.
5. **Set Up** — extracts/validates the `.simruntime`, applies the engine
   overlay.
6. **Boot** — inspects the runtime, prepares the simulated device, then runs
   the helper and waits for the system to report itself up.

## Layout

```
Velvet/
  App/        app delegate
  Core/       paths, state, catalog, downloads, SHA-256, process, zip,
              runtime inspection, simulated device home, boot chain
  Engines/    VLVEngine base + Solarium / Legacy / Sol, VLVBooter bridge
  UI/         single-screen flow, settings, log viewer
  SelfTest/   in-app pipeline and boot-chain harness (Settings > Diagnostics)
Resources/    Info.plist, catalog.json
scripts/      Xcode project generator
Makefile      Theos build (rootless .deb)
.revyl/       cloud simulator build recipe
```

## Building the .deb (device)

Building on Linux needs a Mach-O linker and signer in the Theos toolchain:
`ld64.lld` (the Makefile passes it to clang) and `ldid` for signing, both of
which the Makefile expects on the toolchain path. On macOS the stock clang and
`ldid` are used instead.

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

## Boot chain

Booting a simulator runtime is more than starting the image: `launchd_sim` needs
a runtime root with the simulator's own `launchd_sim` and `dyld_sim`, a writable
device home, a bootstrap job dictionary, and a host-side supervisor
(SimRenderServer, SimFramebuffer, `launchd_sim_trampoline`). Velvet owns the
host-side half of that:

1. **Inspect** — `VLVRuntimeInspection` checks `Contents/Info.plist`
   (`CFBundlePackageType`, `DTPlatformName`), `RuntimeRoot/sbin/launchd_sim`,
   `usr/lib/dyld_sim`, the dyld shared cache and `SpringBoard.app`. A runtime
   that cannot boot is rejected with the specific missing piece instead of an
   opaque helper error. Wrong-platform images (a device `iphoneos` runtime) are
   rejected too.
2. **Prepare** — `VLVSimulatorHome` creates the simulated device directory
   (`Device/data/{Containers,Library,Media,tmp,var/run}`) and writes
   `data/var/run/launchd_bootstrap.plist`: the job dictionary with `Label`,
   `Program`/`ProgramArguments`, `MachServices` and the `SIMULATOR_*`
   environment (`SIMULATOR_UDID`, `SIMULATOR_MODEL_IDENTIFIER`,
   `SIMULATOR_ROOT`, `SIMULATOR_DATA_DIRECTORY`, …). The UDID is deterministic,
   so one prepared runtime always boots as the same device.
3. **Launch** — spawns the helper in its own process group, with a guaranteed
   `PATH` and without inherited `DYLD_*`.
4. **Observe** — streams the helper's output into the log live, and treats the
   boot as successful when a line reports the system up (`VELVET_BOOT_READY`, or
   a SpringBoard line saying it is ready/running/started), or when the helper
   exits 0 after handing over. A helper that exits non-zero reports its status
   and last line; one that never reports readiness within 180 s is stopped and
   reported as not ready.

Supervisors stay resident after a successful boot; **Stop** (or a failed boot)
signals the whole process group, not just the leader. A helper that outlives the
grace period (shells defer `SIGTERM` until the child they are waiting on exits,
and a supervisor may ignore it) is killed with `SIGKILL` after three seconds, so
a stop always ends the tree. Velvet also counts the stop as done only once the
helper's output pipe closes, which cannot happen while any descendant survives.

None of the checks are simulated on device: a missing helper or an unbootable
runtime fails with an actionable message. Velvet never reports a fake successful
boot.

## Boot contract (v2)

Velvet does not contain the simulator boot machinery. It drives a helper,
`sim26booter`, shipped by the companion package `com.hxrizxn.velvet.booter`.
[Sim26Booter](https://github.com/khanhduytran0/Sim26Booter) (MIT) is the
reference implementation of the mechanism (its `SimBootProcess.md` documents the
launchd/trampoline/port handshake this chain mirrors); the CLI contract below is
Velvet's.

Velvet looks for it at:

```
/var/jb/usr/bin/sim26booter
/var/jb/usr/local/bin/sim26booter
/usr/bin/sim26booter
```

It is invoked as:

```
sim26booter --runtime <path> --target <id> --profile <id> --engine <id> \
            --data <device data dir> [engine flags]
```

Engine flags:

| Engine   | Flags |
| -------- | ----- |
| Solarium | `--mode stable` |
| Legacy   | `--mode legacy` |
| Sol      | `--mode experimental --passthrough gpu,hid --translate-unsupported` |

The helper must print a line containing `VELVET_BOOT_READY` once the simulated
system is up, and may keep running as its supervisor.

## Getting a runtime

Velvet does not ship a runtime, and the catalog leaves the URLs empty on
purpose: a runtime is 6–10 GB and Apple gates most of them behind a (free)
Apple ID. The app explains this in **Settings > About > Get a Runtime**.

| Route | Works where | Notes |
| ----- | ----------- | ----- |
| Xcode > Settings > Platforms > iOS 26 > Get, then copy the mount path from `xcrun simctl runtime list` | Mac | The supported path. `ditto -c -k --sequesterRsrc --keepParent "iOS 26.simruntime" iOS26.zip`, then AirDrop the zip to the phone. |
| [developer.apple.com/download/all](https://developer.apple.com/download/all/?q=simulator%20runtime) | Any browser with an Apple ID | The `.dmg` must be opened on a computer: iOS has no `hdiutil`. 7-Zip 22.00+ reads APFS images, so extract `Library/Developer/CoreSimulator/Profiles/Runtimes/*.simruntime` on Linux or Windows. |
| [speedwagon](https://github.com/timsutton/speedwagon) | Linux, Windows | Downloads the pre-iOS 18 runtimes that Apple still publishes unauthenticated on `devimages-cdn.apple.com` (e.g. `com.apple.pkg.iPhoneSimulatorSDK15_5-15.5.1.1653527639.dmg`, 5.4 GB). iOS 18 and later entries in Apple's public index resolve to MobileAsset identifiers instead of a direct file, so they need one of the routes above. |
| A link you already have | Anything | **Get Runtime > Download from URL…** stores the link per target and downloads it with resume support. Only use links you trust: Velvet can only verify a checksum the catalog provides, and it provides none for pasted links. |

Imported and downloaded payloads stay on disk until **Settings > Downloads >
Delete**. `.dmg` is deliberately unsupported on-device.

## Payload formats

- `.simruntime` bundle (directory) — copied into the runtime directory.
- `.zip` — extracted on-device (stored + deflate, ZIP64, symlinks, exec bits).
- `.dmg` — not supported on-device; extract a `.simruntime` first.

Catalog entries live in `Resources/catalog.json`. Empty `url` disables
**Download** for that target; **Import File** (Files) still works, and
**Download from URL** stores a link you paste.

## Self-Test (Settings > Diagnostics)

The app ships its own harness: **Settings > Diagnostics > Run Self-Test**. It
runs 18 checks against the real Velvet sources and shows PASS/FAIL rows with a
verdict header. The whole run takes about 12 seconds on a stock simulator.

What it covers:

| Group | Checks |
| ----- | ------ |
| Core | paths/byte formatting, SHA-256 known vectors + a streamed 8 MiB file, state store round-trip, process capture (including a non-empty child `PATH`) |
| Archives | ZIP extraction (stored/deflate, symlinks, exec bits, non-ASCII), ZIP path traversal rejection |
| Downloads | loopback HTTP download + checksum, checksum mismatch, cancellation + resume (asserts a `Range` request and the final hash), stale resume blob whose partial file is gone (must be discarded instead of handed to CFNetwork) |
| Engines | directory payload, ZIP payload, `.dmg` rejection, per-target gating |
| Boot chain | runtime inspection (good, no `launchd_sim`, wrong platform, missing bundle), simulated device home (tree, bootstrap plist, stable UDID), boot lifecycle (ready helper that stays resident, failing helper with its exit status and last line, helper that never reports readiness and must be stopped and reaped) |

The suite only ever runs fixture helpers it wrote itself: on a jailbroken device
the boot-contract check reports `SKIP` when a real `sim26booter` is installed,
so a self-test can never take over `launchd_sim`.

Rows report the failure detail inline, and the on-device log
(**Settings > Diagnostics > View Log**) keeps the full output. Uncaught
exceptions and fatal signals are appended to that log as `[crash]` entries
(signal plus backtrace), so a failing run leaves a breadcrumb instead of a
silent disappearance.

If a test takes the process down before anything is flushed (jetsam, watchdog,
a crash inside CFNetwork), the suite has already written the name of the test it
was running to `selftest-progress.json` in the app's data directory.
**Settings > Diagnostics > Export Diagnostics** bundles that last step with the
log into a shareable text file, which is what a bug report needs.


## What is verified where

- **Stock iOS Simulator (Revyl, no jailbreak):** the whole UI flow, downloads,
  extraction, engine preparation, and the boot-chain host machinery (helper
  spawning, live output, readiness/timeout/stop handling) via the self-test.
  Downloads there produce a structurally valid placeholder runtime and the boot
  helper is a labelled stub, because there is no `/var/jb` and no A11 hardware.
- **Jailbroken iPhone 8 Plus (iOS 16.7.x, Dopamine):** the same code plus the
  real runtime images and the real `sim26booter` helper. Only this device can
  prove a runtime actually boots.

Latest simulator run (build `c8d708bb`): self-test 18/18, Import/Get Runtime
sheets render, Download → Payload ready → Set Up → Ready to boot → Running, and
**Export Diagnostics** produces a 9 KB report containing the last self-test step.

## Credits

- [Sim26Booter](https://github.com/khanhduytran0/Sim26Booter) by khanhduytran0 (MIT)
- Icon and app by Hxrizxn
