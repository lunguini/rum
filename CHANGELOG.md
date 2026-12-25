# Changelog

## 2.0.0-beta.5

### Changes

- Winetricks says in Terminal whether it installed the component
- Game logs name the DirectPlay in use, and Rum says so when Microsoft's could not be downloaded, instead of only starting without it

### Bug Fixes

- Winetricks works on Macs without Apple's developer tools. It needed one of them to find Wine, so it failed on current Gcenx and Sikarugir engines
- Winetricks works on Sikarugir 11, whose Wine could not find its libraries there
- DirectPlay's helper stops when the last program in the bottle closes. It kept its network port, so a game in another bottle could not host
- Running Processes lists programs again on Wine 11 engines, which print the list in another format

## 2.0.0-beta.4

### New Features

- Older games that use DirectPlay for multiplayer, such as Metal Fatigue and Heroes III, get Microsoft's DirectPlay automatically. Wine's own can't host games, so Rum recognises programs that need it, downloads it once (109 MB) and adds it to their bottle. DirectPlay already installed with Winetricks or by hand is left alone
- Change a bottle's Wine engine from any of its games: the button next to Engine in the library's details panel

### Bug Fixes

- Rum's download is 6 MB instead of 117 MB: the app no longer carries a copy of RumKit's source folder and build files

## 2.0.0-beta.3

### New Features

- Volume per bottle and per game, changed live while they play: Volume in a bottle's toolbar, and a Volume slider in the library's details panel. macOS asks once for System Audio Recording, which Rum needs to play a program's sound at another volume; bottles and games at full volume are left alone

### Changes

- WineMetalGL 4.6.0: shaders without `#version` that mix an int into float arithmetic now compile, as on Windows drivers, so games that ship them draw everything instead of white or missing sprites
- The About window credits Lunguini, and Whisky's author
- New `make vulkan-canary` checks that every installed Wine engine gives 32- and 64-bit programs a Vulkan device

### Bug Fixes

- Vulkan works again on Sikarugir engines. Sikarugir's template replaced MoltenVK with a Vulkan loader that finds no driver by itself, so programs that use Vulkan, such as Glide games through GlideVK, showed a black screen. Rum now tells the loader which driver to use, and launch logs name it
- 32-bit programs can use Vulkan on Gcenx engines. The MoltenVK those include refuses the memory Wine needs for 32-bit programs, so Rum gives them the older one from the engine's GStreamer. 64-bit programs keep the newer one

## 2.0.0-beta.2

### New Features

- OpenGL up to 4.6 through WineMetalGL: choose it under a bottle's Graphics → OpenGL and Rum installs it, for games that need OpenGL 3.3 or newer. Needs a Wine 11 engine (WineMetalGL 4.5.2)
- When a game reports that it needs newer OpenGL, Rum says so and offers to switch the bottle to WineMetalGL and relaunch it
- Sikarugir Wine 11 engines can be installed and used; before, every program they started exited immediately
- Steam draws again on Sikarugir Wine 11: Rum now keeps and uses the DXMT build Sikarugir's template pairs with its engines, and allows DXMT swap chains across processes (Chromium-based apps such as Steam need both). Existing installs fetch the template once in the background
- DXMT works on Sikarugir Wine 11: its loader ignores the variable Rum used to load DXMT, so Direct3D 11 quietly fell back to WineD3D at feature level 9_3 and Steam's window stayed blank
- Launches on Sikarugir Wine 11 are no longer stopped with "Wine failed to allocate virtual memory": the failed mapping attempts it logs at the top of the address space are harmless

### Changes

- New `make translate` fills missing translations with Claude (see `scripts/translate_strings.py`)
- Rum's bundle identifier is now `com.lunguini.rum`. Existing bottles, engines, library and settings carry over: Rum keeps using their current folders and copies its settings once. macOS may ask once whether Rum can access data from other apps, because your bottles live in the folder registered to the old identifier; choose Allow. Folder access and other privacy permissions are asked for again
- Help menu: Support Rum links (GitHub Sponsors, Ko-fi, and Gcenx's Wine builds), Report an Issue, and the Website item opens rum.lunguini.com. The library sidebar has a Support Rum link
- Removed the Discord link; Rum has no Discord server

### Fixes

- Shift+Play (run in Terminal) works again; it always failed with an AppleScript error
- `rum run` waits for Terminal and passes the program's arguments
- A damaged bottle list or bottle settings file is kept as a backup instead of being overwritten, so bottles no longer disappear from Rum
- Malformed `.exe` files can no longer crash Rum or the Quick Look thumbnail extension
- Bottle names and folder paths can't run commands through Open in Terminal or Install Rum CLI
- Wine, DXVK, DXMT and Sikarugir downloads are checked against GitHub's SHA-256 and HTTP status before installing
- Wine Manager lists Gcenx engines again, after Gcenx renamed its downloads
- Beta builds report their full version, and the update check offers newer betas
- The Winetricks list no longer stays empty after a failed download
- The library works with the keyboard (Tab, Space to select, Return to play) and VoiceOver
- "Use WineMetalGL and Relaunch" works while something else runs in the bottle, keeps play time tracking, and only switches the setting once WineMetalGL is installed
- The OpenGL hint no longer appears after a clean run because of a log line; it needs the game's own error dialog, or a failed exit
- Stopping bottles skips idle ones and stops several at once, so quitting with several bottles no longer runs out of time
- Updating or removing WineMetalGL asks before stopping your bottles; the engine-switch dialog says running programs are stopped
- Turning WineMetalGL off keeps the backup of Wine's own OpenGL when the file was changed by hand
- Rum now requires macOS Sequoia 15, which DXMT and WineMetalGL need; the README and website said 26
- Stop Bottle in a bottle's toolbar force-stops it, whichever Wine engine started it
- Switching a bottle's Wine engine stops the old engine's wineserver, so launches no longer fail with "version mismatch"
- Launch logs name the global default engine and the Wine a bottle was created with, instead of two "Wine Version" lines

## 2.0.0-beta.1

### New Features

- Guided setup that installs a Wine engine and checks it actually starts, falling back to another build if it doesn't
- Drag and drop `.exe` and `.bat` files onto the library, with a notice when a file can't be added or is already there
- Recently Added shelf on Home and a matching sort option in Games & Apps
- The drawer's Recently Played is now History

### Improvements

- Program icons show immediately and are cached on disk, instead of waiting for Steam artwork
- Missing covers are retried once per launch
- Engines installed from Wine Manager are checked and removed if they can't start
- Bottle creation reports an error when the prefix wasn't set up
- Always uses the latest Sikarugir template

### Fixes

- Retina Mode no longer shows N/A when the setting has never been changed
- Play and pin icons in History are readable in dark mode

## 2.0.0-alpha.1

### Preview

- First preview of Rum v2's game-library redesign, including library artwork and updated app branding.

## 1.2.1

### Fixes

- Winetricks verbs no longer fail with "command not found" for `grep`, `dirname`, `mkdir` and friends — `$PATH` was quoted so it was passed literally instead of being expanded, leaving winetricks without `/usr/bin` and `/bin`
- Winetricks now works with Sikarugir engines — the engine's support libraries are linked into its own `lib` folder, so `wineserver` no longer fails with `Library not loaded: @rpath/libinotify.0.dylib`. macOS SIP strips `DYLD_*` from `/bin/sh`, which winetricks runs under, so the engine can no longer rely on those variables surviving

## 1.2.0

### New Features

- Selectable Wine engines — pick a runtime per bottle or set a global default, with Gcenx and Sikarugir builds managed side by side
- Metal renderers — DXMT joins DXVK and WineD3D as a per-bottle graphics backend
- Virtual desktop settings — run a bottle inside a Wine virtual desktop at a chosen resolution
- DXVK frame rate limiter selectable from a preset picker (Unlimited/30/60/90/120/144/240)

### Improvements

- Renderer files are restored automatically after a managed or external Wine refresh repopulates a prefix
- DXVK-only controls are hidden when another renderer is selected
- Clearer renderer errors when a backend is unavailable or a bottle is already running under a different one
- Local runs use the current Rum build rather than an installed copy

### Fixes

- Wine no longer shows "updating your configuration" on every launch — `wineboot` now runs only when a bottle's engine actually changes
- Bottles created before engine identity was persisted now pin the engine they resolve to, so changing the global default no longer switches their runtime silently
- Fixed the Winetricks view opening an empty list — the winetricks script and verbs are downloaded on demand, with a retry state when the list can't be loaded

## 1.1.0

### New Features

- Per-bottle run history — tracks every executable run with timestamp, shows running indicators, and allows re-launching from the history list
- Pin/unpin programs directly from run history to the pinned programs grid
- Launch feedback — "Launching..." banner with spinner shown in both ProgramView and Open With flows

### Improvements

- Replaced Sparkle with a GitHub release update checker (Sparkle's appcast was never configured)
- Reworked bottle view — pinned programs and run history visible at a glance, Programs and Configuration moved to bottom bar
- History rows show filename, directory path, relative time, and pin/play button group
- Added folder usage descriptions (Downloads, Desktop, Documents) to fix repeated macOS permission prompts

## 1.0.3

### Fixes

- Fixed `.exe` files not appearing in Finder's "Open With" menu — added UTImportedTypeDeclarations for `com.microsoft.windows-executable`
- Fixed SwiftLint violations in Process+Extensions.swift
- Fixed SwiftLint config not excluding `WhiskyKit/.build/` dependency checkouts
- Updated default Wine version for new bottles to 11.6.0
- Removed standalone SwiftLint workflow — already runs as an Xcode build phase
- Restored SwiftLint install in release workflow (required by Xcode build phase)
- Fixed app version not matching git tag — release workflow now injects version from tag
- Added `contents: write` permission to release workflow for GitHub release creation

## 1.0.2

### Fixes

- Fixed high CPU usage (99% single core) after launching a Wine application via the Run button
- Fixed ad-hoc code signing in release workflow so macOS doesn't treat exported app as damaged
- Automated Homebrew cask updates in the release workflow — tap moved to `lunguini/tap`

## 1.0.1

### Fixes

- Fixed Sparkle update checker compatibility with Swift 6 concurrency
- Fixed `@Sendable` closure warning on program launch callback
- Fixed Sparkle dependency pinned to unstable branch — now uses stable 2.x releases
- Fixed SemanticVersion dependency using SSH URL that fails in CI — switched to HTTPS
- Fixed missing local package references for WhiskyKit in Xcode project
- Renamed product names to Rum/RumCmd/RumThumbnail so the built app is `Rum.app`
- Updated CLI install path to `/usr/local/bin/rum`
- Updated bundled CLI resource reference from `WhiskyCmd` to `RumCmd`

## 1.0.0

First release of Rum, forked from [Whisky](https://github.com/Whisky-App/Whisky) v2.3.5.

### Wine Engine

- Replaced CrossOver 22.1.1 / Game Porting Toolkit (GPTK) Wine build with [Gcenx's Wine Staging](https://github.com/Gcenx/macOS_Wine_builds) 11.x
- Wine is now downloaded directly from Gcenx's GitHub releases, preferring Wine Staging with fallback to Wine Devel
- Supports Wine 11+ unified `wine` binary (no longer requires separate `wine64`)
- Version checking uses GitHub API instead of the old plist-based system

### DXVK

- Added automatic [DXVK-macOS](https://github.com/Gcenx/DXVK-macOS) download and installation during setup
- DXVK is now enabled by default on new bottles for DirectX 9/10/11 compatibility
- Setup flow checks for DXVK alongside Rosetta and Wine, with dedicated download and install steps

### Run Button

- The Run button now allows launching multiple programs concurrently
- Button shows a loading spinner only while a program is starting, not for its entire runtime
- Once a program has started, the Run button becomes available again immediately

### Rebranding

- Renamed from Whisky to Rum across all user-facing strings, menus, and localized text (30+ languages)
- Updated bundle identifier to `com.adrianlungu.rum`
- Updated all GitHub and website URLs to point to `github.com/adrianlungu/rum`

### macOS Tahoe Compatibility

- Fixed deprecated `.foregroundColor()` calls → `.foregroundStyle()`
- Fixed deprecated `withAnimation(_:body:completion:)` closure pattern
- Fixed `@State` used with class type → `@ObservedObject` with `ObservableObject` conformance
- Removed dead `#available(macOS 10.15)` check (minimum target is macOS 14)
- Fixed `@Published` properties being modified from background threads in bottle creation

### Target

- macOS Tahoe (26.0) or later
- Apple Silicon (M-series) only
