<div align="center">

<img src="./images/rum-v2-header.png" alt="Rum" width="612">

  *Wine, but a bit sweeter*

[Website](https://rum.lunguini.com) · [Releases](https://github.com/lunguini/rum/releases) · [Changelog](CHANGELOG.md)

</div>

Rum runs Windows games and apps on Apple Silicon Macs. It is a native SwiftUI app around
[Wine](https://www.winehq.org): it sets Wine up for you, keeps your games in a library with cover
art and play time, and picks the right graphics translation for each one, so you don't need the
terminal. Rum started as a fork of [Whisky](https://github.com/Whisky-App/Whisky) and is now
developed independently.

Rum 2 is in beta. Rum 1 is still available if you need it (see [Install](#install)).

## Features

- **Game library.** Cover art, play time, Recently Played, Recently Added and History. Drop an
  `.exe` or `.bat` on the window to add it, then press Play.
- **Guided setup.** On first launch Rum installs Rosetta, a Wine engine, graphics runtimes and a
  default bottle. It checks that the engine actually starts before using it, and falls back to
  another build if it doesn't.
- **Several Wine engines.** Keep Gcenx, Sikarugir and imported CrossOver or Game Porting Toolkit
  engines side by side, and choose one per bottle.
- **Modern Direct3D.** DXVK, DXMT, D3DMetal and WineD3D, per bottle or per game. Rum checks the
  renderer before launch, rather than leaving you to find out from a crash.
- **OpenGL up to 4.6.** One click switches a bottle to [WineMetalGL](#opengl) for games that need
  newer OpenGL than macOS provides.
- **Bottles without the terminal.** Create bottles, run Winetricks, open the C: drive or a Wine
  terminal, and change Windows version, Retina mode, virtual desktop and sync settings.
- **Helpful failures.** When a launch fails, Rum says why and what to try, for example macOS
  blocking a folder or a game needing newer OpenGL, and links the Wine log.
- **Stop anything.** Force Stop a single game, or Stop Bottle to end everything running in a bottle,
  whichever Wine engine started it.
- **Command line.** The `rum` CLI lists, creates and runs bottles for scripts and shells.

## Install

Requires an Apple Silicon (M-series) Mac with macOS Sequoia 15 or later. Rum is developed and
tested on macOS Tahoe 26.

### Homebrew

```bash
brew install --cask lunguini/tap/rum      # Rum 2 (beta)
brew install --cask lunguini/tap/rum@1    # Rum 1
```

Only one version can be installed at a time. To switch, uninstall the other one first, for
example `brew uninstall --cask rum@1`; your bottles and library stay in place. If you installed
the v2 alpha as `rum@2`, run `brew uninstall --cask rum@2` before installing `rum`, or keep
updating `rum@2`.

> **Note:** Homebrew 6.0 and later only load casks from a third-party tap once it is trusted.
> Installing by the full name, as above, trusts that cask. If you prefer
> `brew tap lunguini/tap` and `brew install --cask rum`, run `brew trust --cask lunguini/tap/rum`
> first.

### Manual

Download `Rum.zip` from the [latest release](https://github.com/lunguini/rum/releases), extract
it and move `Rum.app` to Applications. Rum isn't notarized yet, so macOS blocks the first launch:
right-click `Rum.app`, choose **Open**, then **Open** again.

Rum tells you when a new release is out (**Rum → Check for Updates…**) and links to it; Homebrew
installs update with `brew upgrade`.

## Getting started

1. **Open Rum.** The guided setup installs everything it needs. Basic setup is right for most
   people; Advanced lets you pick the engine and runtimes.
2. **Add a game.** Drop its `.exe` on the window to add it to the library, in the default bottle.
   For a game that needs installing, drop the installer, run it with Play, then add the
   installed game's `.exe` the same way.
3. **Press Play.** Hold Shift while pressing Play to run it in Terminal and watch Wine's output.
4. **If it doesn't run**, open the bottle's settings:
   - **Graphics → Renderer**: try another Direct3D renderer. DXMT suits most Direct3D 10/11
     games, DXVK covers Direct3D 9 to 11, and D3DMetal covers 11/12 when your engine provides it.
     You can also set a renderer for a single game in its details in the library.
   - **Graphics → OpenGL**: choose WineMetalGL if the game needs OpenGL 3.3 or newer. Rum
     suggests this itself when a game reports it.
   - **Configuration → Runtime**: try another Wine engine.
   - **Stop Bottle**: if Wine got stuck, or a launch says another engine is still running.

Rum writes a log for every launch: choose **File → Open Logs Folder** (⌘L) to find them. They are the
most useful thing to attach to a [bug report](https://github.com/lunguini/rum/issues).

## Graphics

### Direct3D

| Renderer | Covers | Notes |
|---|---|---|
| DXVK | Direct3D 9, 10, 11 via Vulkan | Default for new bottles when installed |
| DXMT | Direct3D 10, 11 via Metal | 64-bit bottles, engine with DXMT support |
| D3DMetal | Direct3D 11, 12 via Metal | 64-bit bottles, from Game Porting Toolkit or CrossOver |
| WineD3D | Wine's built-in Direct3D on OpenGL | Always available |

Rum checks before each launch that the bottle's engine can load the chosen renderer, and falls
back to WineD3D with a note when it can't.

Rum doesn't download or redistribute Apple's D3DMetal runtime. Import a compatible Game Porting
Toolkit installation, or use an engine that already includes it, under Apple's license.

### OpenGL

Wine normally draws OpenGL through Apple's OpenGL framework. It stops at OpenGL 4.1 core and 2.1
compatibility, so many games that need OpenGL 3.3 or newer fail to start. Choose **WineMetalGL**
under a bottle's Graphics → OpenGL to use [WineMetalGL](https://github.com/metalsharp/WineMetalGL)
instead, which implements OpenGL up to 4.6 on Metal.

Rum downloads a pinned WineMetalGL release the first time you choose it, checks it against the
release's SHA-256, and adds it to the bottle without changing the Wine engine. Choosing Apple
OpenGL again puts Wine's own OpenGL back. WineMetalGL needs an x86_64 Wine 11 engine (Gcenx 11.x,
Sikarugir 11 or CrossOver 26); with an older engine the bottle keeps Apple OpenGL. Wine Manager
can update or remove it.

## Wine engines

Wine Manager installs Gcenx and Sikarugir engines side by side, and can import an installed
CrossOver or Game Porting Toolkit. Rum checks each engine it installs by starting it,
and removes it if it can't.

Each bottle follows the global default engine until you pin one under Configuration → Runtime.
Changing the default never changes a pinned bottle. When a bottle changes engine, Rum stops the old
engine's Wine server and refreshes the prefix once.

DXMT is installed separately from Wine Manager, from the
[official DXMT releases](https://github.com/3Shain/dxmt/releases), and is offered only for engines
that can load it.

Sikarugir builds its engines for Sikarugir.app and doesn't support them in other launchers. Its
Wine 11 engines only start programs when the launcher sets `SikarugirAppWine11=1`, so Rum sets it
for Sikarugir engines. A later Sikarugir build may need something else; Gcenx 11.x engines work
without it.

## Command line

Choose **Rum → Install Rum CLI…** to link the `rum` command into `/usr/local/bin`.

```bash
rum list                          # bottles Rum knows about
rum create "My Bottle"            # create a bottle
rum run "My Bottle" setup.exe     # run a program in a bottle
eval "$(rum shellenv "My Bottle")"  # use the bottle's Wine in this shell
```

`rum --help` lists every command, including `add` (an existing bottle), `remove` (from Rum's list)
and `delete` (from disk).

## Development

Rum is an Xcode project (scheme `Rum`) with its Wine and bottle logic in the `RumKit` Swift
package. [SwiftLint](https://github.com/realm/SwiftLint) must be installed, because the build runs
it.

```bash
make build            # Debug build
make lint             # swiftlint --strict, required before a release
make test             # RumKit tests
make graphics-canary  # load DXMT/D3DMetal in throwaway prefixes (needs CrossOver)
make vulkan-canary    # create a Vulkan device on every installed engine (needs Go)
```

`make graphics-canary` creates disposable prefixes, stages the installed DXMT and D3DMetal
payloads, and checks that Wine can create a D3D11 device without touching a real bottle. Set the
`RUM_GRAPHICS_CANARY_ENABLED` repository variable to `true` to run it in CI on a self-hosted
`macOS`/`rum-graphics` runner.

`make vulkan-canary` launches a small probe through Rum on each installed Wine engine, as a 32-bit and
a 64-bit program, in throwaway bottles and without opening a window. Run it after an engine or the
Sikarugir template is updated: both have broken Vulkan before. `ENGINE=<id>` checks a single engine.

### Translations

The interface's text lives in two String Catalogs: `Rum/Localizable.xcstrings` for the app and
`RumKit/Sources/RumKit/Resources/Localizable.xcstrings` for RumKit's error messages and renderer
descriptions. Building in Xcode extracts new strings into them automatically; from the command
line, run `make strings`. `make translate`
then fills every missing language with Claude (sign in with `ant auth login` or set
`ANTHROPIC_API_KEY`); add `ARGS="--review"` for a second pass by Sonnet, or `ARGS="--dry-run"` to
count what's missing.

See [CONTRIBUTING.md](CONTRIBUTING.md) for more.

## Sponsoring

Rum is free and open source. If it's useful to you, you can back it through
[GitHub Sponsors](https://github.com/sponsors/lunguini) or [Ko-fi](https://ko-fi.com/adyjay). Many of
the Wine and DXVK builds Rum installs come from [Gcenx](https://ko-fi.com/gcenx), who welcomes
support too.

## Credits

Rum is possible thanks to:

- [Wine](https://www.winehq.org) by WineHQ, and CodeWeavers for their work on Wine and CrossOver
- [Wine Staging builds](https://github.com/Gcenx/macOS_Wine_builds) and
  [DXVK-macOS](https://github.com/Gcenx/DXVK-macOS) by Gcenx (DXVK by doitsujin)
- [Sikarugir engines](https://github.com/Sikarugir-App/Engines) by the Sikarugir/Gcenx community
- [DXMT](https://github.com/3Shain/dxmt) by 3Shain
- [WineMetalGL](https://github.com/metalsharp/WineMetalGL) by MetalSharp
- [Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit) and D3DMetal by Apple
- [MoltenVK](https://github.com/KhronosGroup/MoltenVK) by the Khronos Group
- [SemanticVersion](https://github.com/SwiftPackageIndex/SemanticVersion),
  [swift-argument-parser](https://github.com/apple/swift-argument-parser) and
  [SwiftyTextTable](https://github.com/scottrhoyt/SwiftyTextTable)

Based on [Whisky](https://github.com/Whisky-App/Whisky) by Isaac Marovitz.
