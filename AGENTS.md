# AGENTS.md — Velvet (Sim26Booter)

## Project Overview & Metadata
- **App Name:** Velvet
- **Author / Maintainer:** Hxrizxn
- **Description:** "Boot iOS 26 and more on your iPhone!"
- **Purpose:** Minimalist jailbroken iOS utility that downloads simulator/runtime images, configures a spoofed device profile, prepares the runtime via selectable boot engines, and boots them on-device.
- **Target Device & OS:** iPhone 8 Plus (A11 Bionic, arm64 / ARMv8.2-A, 3 GB RAM, 128 GB storage) running **iOS 16.7.16** with the **Dopamine (rootless)** jailbreak.
- **Distribution / Install:** Packaged as a rootless **`.deb`** for **Sileo** (`Architecture: iphoneos-arm64`), installing into `/var/jb/Applications/Velvet.app` and appearing on SpringBoard (`uicache`).

## Strict Anti-Hallucination & Web Search Rules
- **Verify Everything First:** Before writing or modifying code, inspect all existing files, headers, build scripts, and local directories. Never assume a file or helper exists without reading it first.
- **Mandatory Web Search for External Info:** Whenever you need external documentation, iOS 16 SDK APIs, Dopamine rootless paths/entitlements, or third-party GitHub repo details, you **MUST** call `websearch` or `webfetch` before answering or writing code.
- **Cite Real Sources:** When using external info, include the exact URLs returned by `webfetch`/`websearch`. Never guess URLs, private Apple frameworks, or undocumented flags from memory—if you cannot verify an API via local files or web tools, explicitly say so.
- **Batch Tool Calls:** Read related files together and plan edits before executing to avoid unnecessary back-and-forth turns and rate-limit spikes.

## UI & UX Design Rules
- **Minimalist & Simple:** Keep the interface clean, uncluttered, and straightforward—no bloated dashboards, heavy animations, or unnecessary nested menus.
- **Clear Linear Flow:** Present the core workflow clearly:
  1. **Select Simulator Target** (default: **iOS 26**; experimental options via **Sol**: **iOS 27**, **iOS 18**)
  2. **Select Engine** (default: **Solarium**; alternatives: **Legacy**, **Sol**)
  3. **Select Device Profile** (model identifier / hardware profile reported to the simulator)
  4. **Download** -> persists on disk until explicitly removed via **Delete** in **Settings**
  5. **Setup** -> unpacks, patches, and configures runtime + profile for the chosen engine
  6. **Boot** -> enabled once setup succeeds; boots the simulator environment

## Simulator Engines (Sim26Booter Core)
Keep all three engines modular and isolated so experimental changes never break stable ones:
1. **Solarium (Default — Recommended):**
   - Primary stability-focused `sim26booter` engine tuned specifically for **iOS 26** on iPhone 8 Plus.
   - Prioritize reliability, clean boot lifecycle, and predictable memory/CPU usage.
2. **Legacy (Fallback):**
   - Original baseline `sim26booter` engine kept intact as a safe fallback. Never overwrite or break Legacy behavior when modifying Solarium or Sol.
3. **Sol (Experimental):**
   - Next-gen experimental `sim26booter` engine adding:
     - Experimental hardware/service passthrough (GPU acceleration, cellular/calls simulation, etc.).
     - Experimental multi-OS simulator support beyond iOS 26 (such as **iOS 27** and **iOS 18**).
     - Partial instruction translation/emulation for newer ARM instructions unsupported natively by A11 Bionic (ARMv8.2-A).
   - Clearly label **Sol** and its extra OS targets as experimental in the UI.

## Testing with Revyl (Non-Jailbroken Cloud iOS Simulator)
- **Revyl MCP Integration:** When asked to test UI flows, navigation, state persistence, or layouts, use the connected **Revyl** MCP tools to run builds on a simulated iPhone.
- **Stock Simulator Compatibility (`#if targetEnvironment(simulator)`):**
  - Revyl runs a **non-jailbroken** stock iOS Simulator—it does **not** have `/var/jb`, Dopamine rootless privileges, `ldid` entitlements, or real A11 virtualization hardware.
  - Wrap all jailbreak-only operations (rootless `/var/jb` paths, privileged daemon execution, `uicache`, and real engine boot calls) inside `#if !targetEnvironment(simulator)` blocks, and provide clean mock/stub implementations inside `#if targetEnvironment(simulator)` so the **exact same codebase** builds and runs smoothly on Revyl for UI/flow testing without duplicating files.

## Environment & Hardware Constraints (Dopamine Rootless + A11)
- **Rootless Paths Only:** Never hardcode `/` rootful paths like `/Applications` or `/Library`. Use `/var/jb/...` (e.g., `/var/jb/Applications/Velvet.app`, `/var/jb/usr/bin/`) or resolve `jbroot()` dynamically.
- **Host SDK Target:** Compile the Velvet host app strictly against **iOS 16.0–16.7** APIs (do NOT use iOS 17/18/26-only SwiftUI/UIKit symbols in the host binary).
- **Hardware Reality (A11 Bionic / 3 GB RAM / 128 GB Storage):**
  - **Storage (128 GB):** Ample room for downloaded simulator images; persist downloads on disk until the user taps **Delete** in **Settings**, supporting resumable downloads and checksum verification.
  - **RAM (3 GB):** Respect iOS jetsam limits—stream large archives/DMGs directly to disk (`FileHandle` / `URLSession` download tasks) rather than loading multi-GB files into memory.
- **`.deb` Packaging Metadata:**
  - `Package: com.hxrizxn.velvet`, `Name: Velvet`, `Author: Hxrizxn`, `Maintainer: Hxrizxn`, `Description: Boot iOS 26 and more on your iPhone!`, `Architecture: iphoneos-arm64`.
