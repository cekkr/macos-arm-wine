# macos-arm-wine

Wine for Apple silicon Macs. Wine runs as an x86_64 build, and
[AArchX](https://github.com/mont127/AArchX) translates it to arm64. AArchX is an
open-source x86_64→arm64 translator. Vulkan goes to Metal through MoltenVK.

Both projects are git submodules, built from source by one script:

| Submodule | Upstream | Role |
| --- | --- | --- |
| `external/wine` | https://github.com/wine-mirror/wine | Wine, pinned to `wine-11.16`, cross-compiled for x86_64 macOS with WoW64 (32- and 64-bit Windows programs) |
| `external/AArchX` | https://github.com/mont127/AArchX | `ocerz`, the x86_64→arm64 translator that runs Wine's processes |

## Requirements

- An Apple silicon Mac.
- Xcode. The full app is needed to build MoltenVK; without it, pass `--no-moltenvk`.
- [Homebrew](https://brew.sh). The script installs `mingw-w64`, `bison`, `pkgconf`, `cmake` and `gettext` itself.
- Rosetta's x86_64 shared cache, for AArchX's default *cache* mode:
  `softwareupdate --install-rosetta --agree-to-license`.
  AArchX does not use Rosetta's translator, only the x86_64 system libraries it ships.

## Build and install

```sh
git clone --recurse-submodules https://github.com/cekkr/macos-arm-wine.git
cd macos-arm-wine
./build.sh            # takes about an hour the first time
```

This installs:

- `~/.aarchx/ocerz`, the AArchX translator. This is the same layout AArchX's own installer uses. Wine's launchers call it directly, so no app is needed. `--with-app` also installs AArchX's optional GUI, `AArchX.app`, into `~/Applications`.
- `~/.macos-arm-wine/wine`, the x86_64 Wine.
- `~/.macos-arm-wine/deps`, the x86_64 freetype, gnutls and MoltenVK.
- `~/.macos-arm-wine/bin`, with `wine`, `wineserver`, `winecfg`, `regedit`, … These launchers run Wine under `ocerz`.
- a `PATH` line in `~/.zprofile` (or `~/.bash_profile`). It puts the compiled Wine's commands (`~/.macos-arm-wine/bin`) and `ocerz` on `PATH` in every new terminal; `--no-modify-path` skips it.

Last, `./build.sh` runs `check`. It creates a throwaway prefix under `build/` and runs 64- and 32-bit `cmd.exe` under AArchX.

When the whole build succeeds, `./build.sh` deletes the intermediate build files (about 5 GB of objects, Wine build trees and unpacked sources). Logs are kept. Pass `--keep-build` to keep them; a later Wine rebuild is then incremental instead of starting over. `./build.sh clean` cleans on demand.

Wine is pinned to 11.16 on purpose. Wine 11.20 and later changed how the 64-bit process reserves memory, and that change makes `wineboot` hang under AArchX 1.0.7. AGENTS.md has the details.

`./build.sh --help` lists the steps and options. Steps can be run one at a time,
e.g. `./build.sh wine-build`. Finished work is skipped on re-runs; `--force` redoes it.

## Use

```sh
wineboot -u                    # create the prefix (default ~/.wine-macos-arm)
wine notepad
wine /path/to/setup.exe
wine game.exe                                  # Direct3D → wined3d → Vulkan → MoltenVK → Metal (default)
MACOS_ARM_WINE_RENDERER=gl wine game.exe       # wined3d's OpenGL renderer instead
MACOS_ARM_WINE_MODE=native wine program.exe    # AArchX native mode
```

Direct3D uses wined3d's Vulkan renderer by default. Under AArchX, wined3d's
OpenGL renderer runs but draws nothing, so `gl` is only the default in a build
without MoltenVK (`--no-moltenvk`).

Older games that insist on a fixed resolution such as 800x600 ("Cannot find
800x600 video mode", GTA San Andreas) see only the Mac display's own modes.
Let Wine offer the standard ones, scaled to the screen, for that program:

```sh
wine reg add 'HKCU\Software\Wine\AppDefaults\gta_sa.exe\X11 Driver' /v EmulateModeset /d Y /f
```

## Patches

Wine and AArchX are pinned to upstream commits and never edited in place. Local
fixes are patch files in `patches/wine/` and `patches/AArchX/`, which
`wine-build` and `aarchx-build` apply to the submodules' working trees before
compiling. `git status` does not list the patched Wine tree, because
`.gitmodules` sets `ignore = dirty` for it; a patched AArchX shows as modified. Adding, editing or
removing a patch takes effect on the next build. Current patches:

- `patches/wine/0001-wined3d-recreate-spirv-shader-data-after-reset.patch`: fixes a
  crash in wined3d's Vulkan renderer after a Direct3D 9 device reset
  (`shader_spirv_resource_bindings_init`, access violation at `0x18`).
- `patches/wine/0002-wined3d-static-topology-for-vulkan-triangle-fans.patch`: on
  MoltenVK, quads drawn as triangle fans (2D menus and loading screens in older
  games) showed only one diagonal half, the other black.

## Uninstall

```sh
./build.sh uninstall                 # keeps AArchX and your Wine prefixes
./build.sh uninstall --with-aarchx   # also removes ~/.aarchx and AArchX.app
```
