# macos-arm-wine — AI Agent Reference

This is the quick operational reference for agents working in this repository.

**macos-arm-wine** is build-and-install glue. It does three things on an Apple silicon Mac:

1. Compiles Wine, from the `external/wine` submodule, as an **x86_64** macOS program.
2. Compiles AArchX, from the `external/AArchX` submodule: its `ocerz` translates x86_64 to arm64.
3. Installs both and wires them together, so `wine program.exe` runs Wine's x86_64 processes under `ocerz`. Vulkan is translated to Metal by an x86_64 MoltenVK.

Maturity: **Experimental/scaffold.** The scripts are new. Section [Current Status](#current-status-known-gaps-and-roadmap-snapshot) lists which steps have been run and verified.

This project is NOT:

- a fork of Wine or AArchX. Their code lives in the submodules, pinned to upstream commits. Local fixes are carried as patch files in `patches/` and applied at build time; see "Patching the submodules".
- a native arm64 Wine. Wine can build for aarch64 macOS, but that build cannot use AArchX: AArchX translates whole x86_64 processes, not PE modules.
- Rosetta-based. AArchX's default *cache* mode reads the x86_64 shared cache that ships with Rosetta, but never runs Rosetta's translator.
- a Homebrew formula, DXVK/DXMT bundle, CrossOver or Whisky replacement.

## Read This First

Sources of truth, in order of authority:

1. **This file**: project-wide contracts and ownership.
2. **[`build.sh`](build.sh) and [`src/`](src)**: the executable truth for build, install and integration behavior. When this file and the scripts disagree, inspect the script, then fix whichever is wrong in the same change.
3. **[`external/AArchX/README.md`](external/AArchX/README.md) and [`external/AArchX/docs/`](external/AArchX/docs)**: how `ocerz` runs Wine. The key pages are [`compatibility.md`](external/AArchX/docs/compatibility.md) ("Wine and i386"), [`getting-started.md`](external/AArchX/docs/getting-started.md) (Wine and CrossOver integration), [`reference.md`](external/AArchX/docs/reference.md) (flags and `OCERZ_*` variables) and [`install.sh`](external/AArchX/docs/install.sh) (the install layout this project copies).
4. **[`external/wine/configure.ac`](external/wine/configure.ac) and [`external/wine/aclocal.m4`](external/wine/aclocal.m4)**: Wine's build options. `WINE_CHECK_SONAME` and the `darwin*` host section govern how this project's dependencies are found.
5. **[`README.md`](README.md)**: user-facing setup and usage. It must agree with `build.sh --help`.
6. **[`LICENSE`](LICENSE)**: the Unlicense (public domain), for this repository's own files only. Wine is LGPL-2.1-or-later; AArchX is LGPL-2.1-or-later.

There are no nested `AGENTS.md` files. The submodules carry their own contributor docs: `external/AArchX/CONTRIBUTING.md` and `external/AArchX/FINDINGS_FOR_CLAUDE.md`. Those govern changes *upstream*, not here.

## Collaboration and Maintenance Rules

- **Patching the submodules is allowed, through patch files only.** Fix a Wine or AArchX bug with a patch when no workaround from `src/` (configure arguments, environment variables, registry settings) fixes it as well.
  - Patches live outside the submodules, in `patches/wine/` and `patches/AArchX/`. Each one is a `git format-patch` file named `NNNN-short-description.patch`, applied in name order. Its message says what it fixes, the symptom, and whether it was reported upstream (with the link).
  - Never commit edits inside `external/*`, and never move a submodule pointer to a local commit. The submodules stay pinned to upstream commits, and the build applies the patches to their working trees.
  - `maw_apply_patches` in [`src/lib/common.sh`](src/lib/common.sh) applies them at the start of `wine-build` and `aarchx-build`, so a step run alone never compiles unpatched code. It skips a patch that `git apply --reverse --check` shows is already applied, and fails the build on one that does not apply. It keeps a copy of every applied patch in `build/patches-applied/<name>/`; when a patch was edited or removed since, it reverses all recorded patches (newest first) and applies the current set again.
  - The `wine-build` stamp is keyed to the Wine commit plus `maw_patch_key wine`, so a patch change reruns `make`, incrementally. The `wine-tools` and `wine-configure` stamps stay keyed to the commit alone: a patch change neither wipes the tree nor reconfigures. AArchX has no stamp; its `make` is incremental.
  - `.gitmodules` sets `ignore = dirty` on `external/wine`, so a patched Wine tree does not show in `git status`; use `git -C external/wine status` to see its working tree. A patched `external/AArchX` still shows as modified. Either way that is expected; never commit it. If `build/patches-applied` is lost while a patch that has since been removed is still applied, `git -C external/<name> checkout -- <files>` restores the files the patch touched.
  - Each patch gets a line in "Critical Implementation Contracts" and in `README.md` ("Patches").
  - On a submodule bump, re-check every patch: drop it if upstream fixed the bug, refresh it if it no longer applies.
- **Bumping a submodule is a deliberate change.** Use `git -C external/<name> fetch && git -C external/<name> checkout <rev>`, then `git add external/<name>`.
  - `external/wine` is pinned to the **`wine-11.16`** tag on purpose; see the contract "Wine version pin". Never move it past `wine-11.19` without re-running `./build.sh check` against the AArchX in `external/AArchX`.
  - After any bump, re-check every contract below that cites upstream code: Wine's `WINE_CHECK_SONAME`, the darwin loader flags, `--enable-archs` and `pipe2`; AArchX's runtime lookup, `is_wine_loader` and `find_wines`.
  - Then re-run the full build and `./build.sh check`. The Wine stamps are keyed to the Wine commit, so the tools and tree rebuild by themselves.
- **Keep scripts bash-3.2 compatible.** macOS `/bin/bash` is 3.2, so use no associative arrays, `mapfile` or `${v,,}`. Guard empty arrays under `set -u`.
- **Run `shellcheck -x build.sh src/*.sh src/*/*.sh` before committing.** Install it with `brew install shellcheck`. It must pass. Intentional exceptions carry an inline `# shellcheck disable=... # reason`.
- **Keep docs in sync.** A new option, step, toggle or install path must update `usage()` in [`build.sh`](build.sh), [`README.md`](README.md) and this file in the same commit.
- **Generated and runtime data:** `build/` is the only build tree and is git-ignored. AArchX's objects, `runtime/apis` and `AArchX.app` are written inside `external/AArchX`, where AArchX's own `.gitignore` ignores them. Never commit any of these.
- Preserve unrelated user changes. Never `git clean` the submodules to "fix" a build. Remove `build/<dir>` or the matching stamp instead.

## Essential Project Principles

### Wine's Unix side is x86_64; nothing arm64 may be loaded into it

- AArchX translates whole x86_64 Mach-O processes (`ocerz <wine> <program>`). Every native library Wine `dlopen`s must therefore be x86_64.
- So Homebrew's bottles cannot be used at run time: they are arm64-only. This includes Homebrew's `molten-vk`. The `deps` step rebuilds freetype, gmp, nettle, libtasn1, gnutls and MoltenVK for x86_64.
- Homebrew *is* used for build tools (`mingw-w64`, `bison`, `pkgconf`, `cmake`, `gettext`) and as a checksum-verified source of dependency tarballs (`brew fetch --build-from-source`).
- Rejected: pointing `PKG_CONFIG_PATH`, `-L` or `DYLD_*` at `/opt/homebrew` for the x86_64 tree.
- Exception: the arm64 `build/wine-tools` tree links Homebrew's freetype, because its tools run on the build machine and are never loaded by Wine.

### Run Wine's processes under ocerz, never directly

- Every user-facing command is the launcher in `PREFIX/bin`, which `exec`s `ocerz -cache|-native -- <wine-root>/bin/wine …`.
- `WINELOADER` and `WINESERVER` point at the real x86_64 binaries. Processes that Wine starts itself are then x86_64, and `ocerz` keeps translating them. This mirrors AArchX.app's CrossOver scripts (`write_crossover_shims` in [`external/AArchX/app/AArchX.m`](external/AArchX/app/AArchX.m)).
- Rejected: running `<wine-root>/bin/wine` or Wine's `winecfg`-style shell scripts directly. They would run under Rosetta, or fail if Rosetta is missing.

### Interoperate with AArchX's own layout instead of inventing one

- `ocerz` is installed at `$AARCHX_HOME/ocerz` (default `~/.aarchx`), with `runtime/apis` beside it and `bin/ocerz` as a symlink, exactly like [`external/AArchX/docs/install.sh`](external/AArchX/docs/install.sh). AArchX.app, the CrossOver shims and the launcher all find it there.

### User data is never deleted

- Uninstall removes `$MAW_PREFIX` only when the `.macos-arm-wine` marker file is present. It never removes Wine prefixes such as `~/.wine-macos-arm`, nor AArchX's translation cache.

## Critical Implementation Contracts

- **Absolute sonames.** On darwin, Wine's `WINE_CHECK_SONAME` records only the *file name* of a library, for example `libfreetype.6.dylib`, taken from `otool -L` ([`external/wine/aclocal.m4`](external/wine/aclocal.m4)). A bare name would need `DYLD_FALLBACK_LIBRARY_PATH` at run time.
  - `_maw_wine_configure_args` in [`src/steps/wine.sh`](src/steps/wine.sh) pre-answers the autoconf cache with absolute paths: `ac_cv_lib_soname_freetype`, `ac_cv_lib_soname_gnutls`, and `ac_cv_lib_soname_vulkan=` (empty) plus `ac_cv_lib_soname_MoltenVK`.
  - `_maw_wine_check_configure` fails the build if `config.h` lacks an absolute `SONAME_LIBFREETYPE`/`SONAME_LIBGNUTLS`, or a `SONAME_LIBVULKAN` naming `libMoltenVK.dylib`.
  - Do not "simplify" this into a `DYLD_*` variable. That would break AArchX.app's own Wine launches (`--link-homebrew`), which do not go through our launcher.
- **Dependency install names.** The x86_64 dependencies live in `$MAW_PREFIX/deps` with absolute install names, because autotools uses `--prefix`. `_maw_dep_moltenvk` rewrites MoltenVK's `@rpath` id with `install_name_tool -id` and then **must** re-sign it ad hoc (`codesign --force --sign -`). An unsigned, modified dylib fails to load.
- **Cross-compilation needs the arm64 tool tree.** Wine's configure refuses to cross-compile without `--with-wine-tools` ([`external/wine/configure.ac`](external/wine/configure.ac), "you must use the --with-wine-tools option").
  - `build/wine-tools` is a native arm64 configure plus `make __tooldeps__ nls/all`. It needs MinGW too, because `--without-mingw` is an error on `aarch64-*` hosts, so it uses `--enable-archs=x86_64`.
  - `nls/all` is mandatory. `wrc` reads `locale.nls` from `<its tree>/nls` (`get_nlsdir` in [`external/wine/tools/tools.h`](external/wine/tools/tools.h)), and an out-of-tree tools build only gets those links from `nls/all`. Without it the x86_64 build fails with `unable to load locale.nls`.
  - The tools tree is configured `--with-freetype`. `sfnt2fon`, which builds `fonts/*.fon`, needs FreeType, or it fails with "needs to be built with FreeType support". This is Homebrew's arm64 freetype (listed in `MAW_BREW_FORMULAE`), which is correct because the tool runs on the build machine. It is the one place an arm64 Homebrew library is allowed.
- **Wine version pin (`wine-11.16`).** Wine 11.20–11.22 reworked the x86_64 memory layout: commits `f8da67d3bca` "Reserve the entire low 8G", `3480ed6ff12` "Grow the reserved areas", `0c1230b9ee1` "Randomize virtual memory allocations", and others.
  - Under `ocerz` (AArchX 1.0.7) the newer code makes `reserve_area` in `dlls/ntdll/unix/virtual.c` spin forever. `ocerz` denies a `VM_FLAGS_FIXED` `mach_vm_map` (`KERN_NO_SPACE`) for a hole that `mach_vm_region` still reports as free, and Wine retries the same hole.
  - Symptom: `wineboot --init` at 100% CPU with an empty `system32`, and `OCERZ_STRACE_EXE=wineboot.exe` shows endless `mach_vm_map FIXED denied … size=0x100000000`.
  - Wine 12.0-rc1 reproduced it. AArchX documents Wine 11.8 and 11.16 Staging as working, and wine-11.16 predates every change listed above.
  - This is an AArchX/Wine incompatibility to report upstream. A fix may be carried as a patch (see "Patching the submodules"); until one is verified with `./build.sh check`, keep the pin.
- **No `pipe2`.** The macOS 27 SDK declares `pipe2`, so Wine's configure sets `HAVE_PIPE2`. Under `ocerz` (AArchX 1.0.7), `pipe2` returns success but loses the second descriptor (`fd[1] == 0`). Wine's `server_pipe()` then sends `wineserver` bogus `reply_fd`/`wait_fd`; the server logs `init_first_thread( … reply_fd=0, wait_fd=0 …)` followed by `*killed*`, and every Wine command hangs.
  - `_maw_wine_configure_args` passes `ac_cv_func_pipe2=no`, and `_maw_wine_check_configure` fails if `HAVE_PIPE2` comes back.
  - Re-check this when bumping the SDK or AArchX. Any other function that is new in the macOS 26/27 SDK and that Wine detects needs the same treatment.
  - Probe for this class of bug: a tiny x86_64 C program run with `ocerz -cache -- ./probe`.
- **Patch `patches/wine/0001-wined3d-recreate-spirv-shader-data-after-reset.patch`.** `wined3d_device_reset` (with `reset_state`, as d3d9's `Reset` does) calls `adapter_uninit_3d` then `adapter_init_3d`. For Vulkan, `adapter_vk_uninit_3d_cs` runs `shader_destroy` on every shader of the device, which frees and NULLs `shader->backend_data`. The shaders themselves survive: the application's, and the fixed-function ones cached in `device->ffp_vertex_shaders`/`ffp_pixel_shaders`. Nothing precompiles them again.
  - Symptom: a d3d9 game that resets its device crashes on the next draw. The error is "Access violation reading location 0x00000018" in `shader_spirv_resource_bindings_init+0xcb`, called from `shader_spirv_apply_draw_state`. GTA San Andreas does this at start-up.
  - The patch recreates the backend data on first use in `shader_spirv_resource_bindings_init`, the first reader on every draw and dispatch, as the GL backend does by compiling lazily. The bug is still present in wine-12.0-rc1 and not yet reported upstream.
- **Patch `patches/wine/0002-wined3d-static-topology-for-vulkan-triangle-fans.patch`.** With `VK_EXT_extended_dynamic_state2`, wined3d builds every triangle pipeline with the topology class (`TRIANGLE_LIST`) and sets the real topology per draw with `vkCmdSetPrimitiveTopologyEXT` (`context_vk.c`). Metal has no fan primitive. MoltenVK emulates fans (fan → indexed triangle list) only for pipelines whose own topology is `TRIANGLE_FAN`, so a fan that arrives only as dynamic state is drawn wrong.
  - Symptom: a 4-vertex fan quad covers only one diagonal half and the rest stays black. RenderWare's Im2D draws GTA San Andreas's menus and loading screens this way.
  - The patch puts `TRIANGLE_FAN` in the pipeline key for fans; other primitive types keep sharing the class pipelines. Not yet reported upstream.
- **Default renderer: Vulkan.** Under `ocerz` (AArchX 1.0.7), wined3d's OpenGL renderer creates contexts but every GL command buffer fails. Apple's driver logs `GLDRendererMetal command buffer completion error … IOGPUCommandQueueErrorDomain Code=1`, and nothing is drawn, not even a clear.
  - Only Wine processes are affected. A plain x86_64 CGL program (legacy or 4.1 core, offscreen or in an `NSOpenGLView` drawn from a second thread) renders under `ocerz -cache`, even when the binary is named `wine`. The same Wine build renders under Rosetta. With `OCERZ_NO_FILEMAP=1`, the GL path also ends in a guest `UD2` in `libdispatch.dylib+0x315ac` on a workqueue thread.
  - `step_integrate` therefore renders the launcher with `vulkan` as the default `WINE_D3D_CONFIG` renderer when MoltenVK is installed, and `gl` otherwise. This is an AArchX bug to report upstream.
- **WoW64 only.** The x86_64 build uses `--enable-archs=i386,x86_64`. No i386 Mach-O exists, and 32-bit Windows programs run in the 64-bit process; AArchX documents this mode ("Wine and i386").
- **The loader must stay named `wine`.** `ocerz` gives Wine processes a fixed memory-arena base when the loader's basename is `wine`/`wine64`, or when the binary has a `WINE_RESERVE` segment (`is_wine_loader` in [`external/AArchX/src/main.c`](external/AArchX/src/main.c)).
  - The x86_64 build gets `WINE_RESERVE` through `-no_huge` zerofill (no preloader): `darwin*` → `x86_64` in `configure.ac`.
  - Never rename or wrap `<wine-root>/bin/wine` itself. Launchers live in a separate `bin/`.
- **pkg-config isolation.** `maw_x86_env` sets `PKG_CONFIG_LIBDIR=$MAW_DEPS_PREFIX/lib/pkgconfig` and unsets `PKG_CONFIG_PATH`. Removing that lets arm64 Homebrew `.pc` files leak into x86_64 links.
- **x86 CPU features.** gmp builds with `--disable-assembly`, nettle with `--disable-fat`, and gnutls with `--disable-hardware-acceleration`. That keeps the crypto stack off runtime-dispatched AES-NI/SHA-NI/AVX paths, which a translator may not implement.
  - Unknown — verify before changing deps: which x86 extensions `ocerz` supports.
- **Safe deletion.** `maw_safe_rm_prefix_dir` refuses paths outside `$MAW_PREFIX`, or when the marker is missing. All deletions under the prefix must go through it, except `step_uninstall`, which does the same marker check itself.

## Architecture and Data/Control Flow

Build-time flow:

`./build.sh [steps]` → [`src/lib/common.sh`](src/lib/common.sh) + [`src/config.sh`](src/config.sh) + every [`src/steps/*.sh`](src/steps) is sourced → `step_<name>` runs in the order given.

Default order: `prereqs` → `deps` → `aarchx-build` → `wine-build` → `aarchx-install` → `wine-install` → `integrate` → `check`. Then comes an automatic `clean`, only for a complete run (no steps named, or `all`) that reached the end, and not with `--keep-build`.

- `prereqs`: checks the host, initializes the submodules, `brew install`s the tools.
- `deps`: `brew fetch -s` → `build/src/<dep>` → `configure --host=x86_64-apple-darwin` → `$MAW_PREFIX/deps`. MoltenVK is `git clone vX` → `fetchDependencies --macos` → `make macos` (universal) → copy, set the id, re-sign.
- `aarchx-build`: `patches/AArchX` → `make -C external/AArchX ocerz apis`, plus `app` only with `--with-app`.
- `wine-build`: `patches/wine` → `build/wine-tools` (arm64 `__tooldeps__ nls/all`) → `build/wine-x86_64` (cross configure + make).
- `aarchx-install`: `$AARCHX_HOME/{ocerz,runtime/apis,bin/ocerz}`, plus `~/Applications/AArchX.app` only with `--with-app`.
- `wine-install`: `make install` → `$MAW_PREFIX/wine`.
- `integrate`: launcher + symlinks in `$MAW_PREFIX/bin` → PATH line → optional Homebrew link → `wine --version` smoke test.
- `clean`: deletes `build/{wine-tools,wine-x86_64,src,check-prefix}` and AArchX's `src/*.{o,d}`, and clears the Wine stamps.
- `check`: throwaway prefix in `build/check-prefix` → `wineboot -u` → 64-bit `cmd /c ver` → 32-bit `syswow64\\cmd.exe`, each with a timeout.

Run-time flow:

`wine foo.exe` (`$MAW_PREFIX/bin/wine` → `macos-arm-wine-launcher`) → `exec $AARCHX_HOME/ocerz -cache -- $MAW_PREFIX/wine/bin/wine foo.exe` → ocerz translates the x86_64 Wine loader → Wine starts `wineserver` and child programs as x86_64 processes, which ocerz keeps translating. Inside those processes:

- `winemac.drv` uses Apple's x86_64 frameworks, from the Rosetta shared cache in cache mode or bridged to arm64 in native mode.
- `winevulkan` `dlopen`s `$MAW_PREFIX/deps/lib/libMoltenVK.dylib` (Vulkan → Metal).
- `secur32`/`bcrypt` `dlopen` `$MAW_PREFIX/deps/lib/libgnutls.*.dylib`.
- the font code `dlopen`s `libfreetype.*.dylib`.

Trust boundaries:

- Dependency sources come from Homebrew's checksummed URLs.
- MoltenVK comes from a git tag of `KhronosGroup/MoltenVK`, and its `fetchDependencies` clones pinned revisions.
- Submodules are pinned by commit in this repo.

## Linked Source Tree and File Reference

### [`build.sh`](build.sh)

The only entry point. It parses options and steps, sources the libraries, runs the steps in order and prints usage hints. Change it to add a step, an option or a top-level toggle. Build logic belongs in `src/steps/`, not here.

- **Key parts:**
  - `usage()`: the authoritative option and step list, mirrored in the README.
  - The argument loop: options set the `MAW_*` variables *before* [`src/config.sh`](src/config.sh) is sourced. Config only fills in unset values (`: "${VAR:=default}"`), so options win. `--build-only` appends `prereqs deps aarchx-build wine-build`.
  - `MAW_ALL_STEPS`: the default order. Builds come before installs, so a failed build leaves the previous install intact.
  - `full_run`/`keep_build`: a run with no steps named (or with `all`) that reaches the end calls `step_clean`, unless `--keep-build` was given. Under `set -e`, reaching the end means every step, including `check`, succeeded.
  - The dispatch `case`: maps a step name to its `step_*` function.
- **Depends on:** every file in `src/`.
- **Common mistakes:**
  - Setting a default here instead of in `config.sh`.
  - Adding a step to the dispatch but not to the argument `case`, `usage()` and `MAW_ALL_STEPS`.
  - Forgetting that `set -euo pipefail` is active for every sourced step.

### [`src/config.sh`](src/config.sh)

All defaults: install paths, build paths, the x86_64 triple and deployment target, the MoltenVK version, feature toggles and derived paths. It must have no side effects.

- **Key variables:**
  - Install paths: `MAW_PREFIX` (default `~/.macos-arm-wine`), `AARCHX_HOME` (`~/.aarchx`), `MAW_DEFAULT_WINEPREFIX` (`~/.wine-macos-arm`).
  - Build: `MAW_BUILD_DIR`, `MAW_JOBS`.
  - Toolchain: `MAW_X86_HOST`/`MAW_BUILD_TRIPLE`, `MAW_X86_DEPLOYMENT_TARGET` (11.0).
  - MoltenVK: `MOLTENVK_VERSION`, `MOLTENVK_REPO`.
  - Toggles: `MAW_WITH_GNUTLS`, `MAW_WITH_MOLTENVK`, `MAW_WITH_APIS`, `MAW_INSTALL_APP` (default 0: AArchX.app is optional, and Wine reaches `ocerz` through the launcher), `MAW_MODIFY_PATH`, `MAW_LINK_HOMEBREW`.
  - Derived paths, which are not overridable: `MAW_DEPS_PREFIX`, `MAW_WINE_PREFIX`, `MAW_WRAPPER_BIN`, `MAW_MARKER`, `MAW_*_SRC`, `MAW_LOG_DIR`, `MAW_STAMP_DIR`, `MAW_SRC_CACHE`, `MAW_PROFILE_MARK`.
- **Common mistakes:**
  - Prefixes with spaces break autotools; `step_prereqs` rejects them.
  - Changing `MAW_PROFILE_MARK` orphans existing PATH lines, which uninstall then can no longer find.

### [`src/lib/common.sh`](src/lib/common.sh)

Shared helpers with no step logic.

- **Key functions:**
  - `maw_run_logged <name> cmd…`: runs a command with output appended to `build/logs/<name>.log`. On failure it prints the last 40 lines and exits. `MAW_VERBOSE=1` streams the output through `tee`, which relies on `pipefail` from `build.sh`.
  - `maw_stamp_done <name> [key]`/`maw_stamp_set <name> [key]`/`maw_stamp_clear`: completion stamps in `build/stamps`. The first line is `key=<key>`, and a stamp only counts for the same key; the Wine steps use the Wine commit (plus the patch set for `wine-build`). `MAW_FORCE=1` ignores stamps.
  - `maw_patch_files <name>`, `maw_patch_key <name>`, `maw_apply_patches <name> <src>`: the submodule patches; see "Patching the submodules".
  - `maw_brew_source <formula>`: `brew fetch --build-from-source`, then prints `brew --cache --build-from-source`.
  - `maw_extract`: fresh untar with `--strip-components 1`.
  - `maw_x86_env`: exports the x86_64 cross environment (`CC`/`CXX`/`OBJC`, `-arch x86_64`, `CPPFLAGS`/`LDFLAGS` on the deps prefix, `MACOSX_DEPLOYMENT_TARGET`, isolated `PKG_CONFIG_LIBDIR`). **Always call it in a subshell.**
  - `maw_check_arch <file> <arch>`: `lipo -archs` assertion.
  - `maw_dep_dylib <glob>`: finds a dependency dylib in `$MAW_DEPS_PREFIX/lib`, preferring a real file over a symlink.
  - `maw_safe_rm_prefix_dir`: the guarded `rm -rf`.
  - `maw_profile_file`: `~/.zprofile` or `~/.bash_profile`, chosen from `$SHELL`.
- **Called by:** every step.
- **Common mistakes:**
  - Calling `maw_x86_env` outside a subshell leaks x86_64 `CC` into the arm64 tools build.
  - `maw_die` inside a `( … )` subshell only exits that subshell, so every subshell is followed by `|| exit 1`.

### [`src/steps/prereqs.sh`](src/steps/prereqs.sh)

Step `prereqs`. It verifies the host, then `brew install`s whatever is missing from `MAW_BREW_FORMULAE`. Host checks:

- an arm64 Mac;
- Xcode CLT and an SDK;
- the full Xcode (`xcodebuild`), only when MoltenVK is enabled;
- that clang can link x86_64;
- whether Rosetta's x86_64 shared cache exists. Only a warning: native mode works without it.
- that the submodules are initialized; `git submodule update --init` runs if not.

- **Key symbols:** `step_prereqs`, `MAW_BREW_FORMULAE`.
- **Common mistakes:** Do not install Rosetta automatically. It is a system change, so the step only prints the `softwareupdate` command.

### [`src/steps/deps.sh`](src/steps/deps.sh)

Step `deps`: x86_64 native dependencies, installed into `$MAW_PREFIX/deps`. It also writes the prefix marker.

- **Key functions:**
  - `_maw_autotools_dep <stamp> <formula> <configure args>`: the generic `brew fetch` → extract → cross `configure`/`make`/`make install` pipeline, with a stamp.
  - `_maw_dep_freetype`: zlib from the SDK; png, bzip2, harfbuzz and brotli off.
  - `_maw_dep_gnutls`: gmp (`ABI=64 --disable-assembly`) → nettle (`--disable-fat`, explicit include/lib paths) → libtasn1 → gnutls (bundled libunistring, no p11-kit or idn, hardware acceleration off, no tools, docs or NLS). gnutls 3.8 no longer bundles libtasn1: `--with-included-libtasn1` is ignored with a warning, and configure then fails with "Libtasn1 4.9 was not found".
  - `_maw_dep_moltenvk`: reuses Homebrew's `libMoltenVK.dylib` only if `lipo` shows x86_64. Otherwise it clones `v$MOLTENVK_VERSION`, runs `./fetchDependencies --macos` and `make macos`, which builds a universal binary. It then copies the dylib, rewrites its id and re-signs it.
  - `step_deps`: orders the builds and applies the toggles.
- **Outputs:** `$MAW_PREFIX/deps/{lib,include}`, `build/src/*`, `build/logs/dep-*.log`, `build/logs/moltenvk-*.log`.
- **Common mistakes:**
  - Dependency versions follow the local Homebrew formulae, so after `brew update` a re-run with `--force` may build newer versions. Wine's soname paths come from globs (`libfreetype.*.dylib`), so they adapt.
  - Adding a dependency without a matching `ac_cv_lib_soname_*` in `wine.sh`.

### [`src/steps/aarchx.sh`](src/steps/aarchx.sh)

Steps `aarchx-build` and `aarchx-install`.

- **Key functions:**
  - `step_aarchx_build`: `maw_apply_patches AArchX`, then `make -C external/AArchX -j ocerz`, an arm64 check, `ocerz version`, then optionally `make apis` (native-mode API databases generated from the local SDK) and `make app`.
  - `step_aarchx_install`: refuses a non-empty `$AARCHX_HOME` without `ocerz`. It replaces `ocerz`/`ocerz-umbrella` through a temp file and rename, refreshes `runtime/apis`, sets the `bin/ocerz` symlink and copies the `tools/fetch_guest32_*.sh` helpers. Only with `--with-app` (`MAW_INSTALL_APP=1`), it then installs `AArchX.app` into `~/Applications`, unless an app with another bundle id is there. The app is never required: the Wine launchers exec `ocerz` directly. When `AARCHX_HOME` is not `~/.aarchx` it sets `defaults write io.github.mont127.aarchx OcerzPath`.
  - `_maw_is_aarchx_app`: bundle-id check. `MAW_AARCHX_APP_ID` and `MAW_LSREGISTER` are shared with uninstall.
- **Constraints:** `ocerz` finds `runtime/apis` next to its *real* path (`ad_default_root` in [`external/AArchX/src/apidb.c`](external/AArchX/src/apidb.c)), so the runtime must sit beside the installed binary, not in `bin/`.
- **Common mistakes:**
  - Symlinking `$AARCHX_HOME/ocerz` to the submodule build output. Then `make clean` in the submodule breaks the install, and a running Wine keeps the old inode anyway.

### [`src/steps/wine.sh`](src/steps/wine.sh)

Steps `wine-build` and `wine-install`.

- **Key functions:**
  - `_maw_wine_path`: puts Homebrew's keg-only `bison` first, because Xcode's bison 2.3 is too old.
  - `_maw_wine_tools`: the arm64 `build/wine-tools` tree (`--enable-archs=x86_64`, `--with-freetype` for `sfnt2fon`, every other optional library off) plus `make __tooldeps__ nls/all`.
  - `_maw_wine_configure_args`: fills `MAW_WINE_ARGS`. It covers prefix, host and build triples, `--with-wine-tools`, `--enable-archs=i386,x86_64` and `--disable-tests`, turns off Linux/X11-only features, and adds the freetype/gnutls/MoltenVK flags with absolute `ac_cv_lib_soname_*`.
  - `_maw_wine_key`: the Wine submodule commit, used as the stamp key for `wine-tools` and `wine-configure`. Switching Wine versions therefore rebuilds the tools from scratch: `build/wine-tools` is wiped.
  - `_maw_wine_build_key`: the commit plus `maw_patch_key wine`, the key of the `wine-build` stamp.
  - `step_wine_build`: applies `patches/wine` (`maw_apply_patches`), then configures once per `wine-configure` stamp, with `CC`/`CXX` from `maw_x86_env` and `CFLAGS` unset. It then runs `make -j`, which takes tens of minutes, and checks that `loader/wine` is x86_64.
  - `_maw_wine_check_configure`: assertions on `include/config.h`: the absolute sonames, and that `HAVE_PIPE2` is not defined.
  - `step_wine_install`: wipes `$MAW_PREFIX/wine` through the guarded delete, then `make install`, then checks the arch.
- **Outputs:** `build/wine-tools`, `build/wine-x86_64`, `$MAW_PREFIX/wine/{bin,lib,share}`.
- **Common mistakes:**
  - Changing configure arguments without `--force`. The `wine-configure` stamp keeps the old configuration.
  - Exporting `CFLAGS` into Wine's configure.
  - Configuring without `--host`/`--build`. configure then runs x86_64 test programs under Rosetta and skips the cross-tools logic.

### [`src/steps/integrate.sh`](src/steps/integrate.sh)

Step `integrate`.

- **Key functions:**
  - `step_integrate`: renders [`src/templates/wine-launcher.sh`](src/templates/wine-launcher.sh) with `sed` (`@MAW_WINE_PREFIX@`, `@AARCHX_HOME@`, `@MAW_DEFAULT_WINEPREFIX@`, and `@MAW_DEFAULT_RENDERER@`: `vulkan` when `$MAW_DEPS_PREFIX/lib/libMoltenVK.dylib` exists, else `gl`; see the contract "Default renderer: Vulkan") into `$MAW_PREFIX/bin/macos-arm-wine-launcher`. It deletes stale launcher symlinks (`find -lname`) and links `wine`, `wine64`, `wineserver` and every entry of `MAW_WINE_COMMANDS` that Wine installed. Last, it runs the `wine --version` smoke test.
  - `_maw_integrate_path`: keeps exactly one PATH line tagged `MAW_PROFILE_MARK` in the login profile, rewriting it in place on re-runs. On by default (`MAW_MODIFY_PATH=1`): the line puts the compiled Wine's launchers (`$MAW_PREFIX/bin`) and `$AARCHX_HOME/bin` on `PATH`.
  - `_maw_home_rel`: writes `$HOME` symbolically in that line.
  - `_maw_integrate_homebrew` (`--link-homebrew`): `$(brew --prefix)/bin/wine` → the real x86_64 `wine`, so AArchX.app's `find_wines` lists it. It never overwrites a foreign file.
- **Common mistakes:**
  - Linking the *launcher* into Homebrew's bin. AArchX.app requires an x86_64 Mach-O and wraps it with `ocerz` itself.

### [`src/steps/check.sh`](src/steps/check.sh)

Step `check`, the end-to-end test of the installed launchers. It is the only check that exercises `wineserver`, process creation and WoW64. `wine --version` touches none of them, and both known AArchX incompatibilities (`pipe2`, `reserve_area`) passed `--version` and then hung.

- **Key functions:**
  - `_maw_with_timeout <secs> cmd…`: a background job plus a watchdog, returning 124 on timeout. Stock macOS has no `timeout(1)`.
  - `step_check`: wipes and creates `build/check-prefix` with `WINEDLLOVERRIDES=mscoree,mshtml=` (no Mono or Gecko prompts) and `WINEDEBUG=-all`.
    - It runs `wineboot -u` with a 600 s limit, which covers first-run translation; then `wine cmd /c ver`, which must print "Microsoft Windows"; then `wine C:\windows\syswow64\cmd.exe /c echo wow64-ok`.
    - On failure it runs `wineserver -k`. The log is `build/logs/check.log`.
- **Common mistakes:** pointing it at the user's `WINEPREFIX`. It must stay a throwaway prefix under `build/`.

### [`src/steps/clean.sh`](src/steps/clean.sh)

Step `clean`. It frees the intermediate build files (about 5 GB) once their results are installed. It runs automatically after a complete successful build; see `full_run` in [`build.sh`](build.sh).

- **Key function:** `step_clean`:
  - deletes `build/wine-tools`, `build/wine-x86_64`, `build/src` (unpacked dependency sources and the MoltenVK clone), and `build/check-prefix`. Other files in `build/`, such as a captured console log, are left alone;
  - deletes `external/AArchX/src/*.o` and `*.d`;
  - clears the `wine-tools`, `wine-configure` and `wine-build` stamps.
- **Keeps:** `build/logs`, `build/patches-applied`, the `dep-*` stamps (deps live installed in `$MAW_PREFIX/deps` and need no tree), the installed Wine and AArchX, and the `ocerz` binary in `external/AArchX`.
- **Consequences:** after a clean, `wine-install` alone fails ("Wine is not built yet"). The next `wine-build` reconfigures and rebuilds Wine from scratch, about 20 min. Use `--keep-build` when iterating on Wine.
- **Common mistakes:**
  - Using `make -C external/AArchX clean`. It deletes AArchX's *tracked* `tests/unit/bin` and dirties the submodule.
  - Deleting a build tree without clearing its stamp. The step would then be skipped against a missing tree.

### [`src/steps/uninstall.sh`](src/steps/uninstall.sh)

Step `uninstall`.

- **Key function:** `step_uninstall` removes:
  - our Homebrew symlink, only if it points into `$MAW_PREFIX`;
  - `$MAW_PREFIX`, only when the marker is present;
  - the tagged PATH lines in `~/.zprofile` and `~/.bash_profile`;
  - the stamps;
  - with `--with-aarchx` (`MAW_UNINSTALL_AARCHX=1`), `$AARCHX_HOME` and `~/Applications/AArchX.app`, after bundle-id and `ocerz` checks.
- **Never removes:** Wine prefixes, `~/Library/Caches/ocerz`, `build/` (use `clean`), AArchX's own installer PATH line.

### [`src/templates/wine-launcher.sh`](src/templates/wine-launcher.sh)

POSIX `sh` template for the run-time launcher. It is the only code that runs every time a user starts Wine.

- **Dispatch on `basename $0`:**
  - `wine`, `wine64`, `macos-arm-wine-launcher` → `bin/wine`;
  - `wineserver` → `bin/wineserver`;
  - any other name → `bin/wine <name>`, e.g. `winecfg` → `wine winecfg`.
- **ocerz lookup:** `MACOS_ARM_WINE_OCERZ`, then `@AARCHX_HOME@/ocerz`, then `~/.aarchx/ocerz`, then `/opt/homebrew/bin/ocerz`. Exit 127 if none is found. There is deliberately no silent fallback to Rosetta.
- **Environment it sets:**
  - `MACOS_ARM_WINE_MODE` (`cache` by default, or `native`) → `-cache`/`-native`;
  - `WINELOADER`/`WINESERVER` → the real binaries;
  - `WINEPREFIX` → `@MAW_DEFAULT_WINEPREFIX@` if unset;
  - `SDL_NO_SIGNAL_HANDLERS=1`, the same as AArchX's CrossOver shims;
  - `MACOS_ARM_WINE_RENDERER` (default `@MAW_DEFAULT_RENDERER@`) → `WINE_D3D_CONFIG=renderer=…` unless that is already set.
- **Common mistakes:** Bash-isms (it runs under `/bin/sh`) and dropping `--` before the target path (`ocerz` parses its own flags until `--`).

### [`patches/`](patches)

Local fixes to the submodules, as `git format-patch` files: `patches/wine/` and `patches/AArchX/` (the latter does not exist until it has a patch). See the rule "Patching the submodules" and the contracts naming each patch.

- `wine/0001-wined3d-recreate-spirv-shader-data-after-reset.patch`: see the contract of that name.
- `wine/0002-wined3d-static-topology-for-vulkan-triangle-fans.patch`: see the contract of that name.

### [`.gitmodules`](.gitmodules)

Declares `external/AArchX` (`https://github.com/mont127/AArchX.git`) and `external/wine` (`https://github.com/wine-mirror/wine.git`). The pinned commits are recorded in the superproject index (`git submodule status`). `external/wine` has `ignore = dirty`: the applied `patches/wine` edits stay out of `git status`, while a moved submodule pointer still shows.

### [`external/wine`](external/wine)

Upstream Wine (wine-mirror), pinned to the `wine-11.16` tag; see the contract "Wine version pin". Not edited in place: local changes are patch files in `patches/wine/`. The relevant upstream files are:

- [`configure.ac`](external/wine/configure.ac): options, the `darwin*` section with loader flags and `WINE_RESERVE`, the Vulkan/MoltenVK soname logic, and the `--with-wine-tools` requirement.
- [`aclocal.m4`](external/wine/aclocal.m4): `WINE_CHECK_SONAME`.
- [`tools/makedep.c`](external/wine/tools/makedep.c): the `__tooldeps__` target.

### [`external/AArchX`](external/AArchX)

Upstream AArchX (`ocerz` 1.0.7 when added). Not edited in place: local changes are patch files in `patches/AArchX/`. The relevant upstream files are:

- [`Makefile`](external/AArchX/Makefile): the `ocerz`, `apis`, `app` and `check` targets.
- [`src/main.c`](external/AArchX/src/main.c): `is_wine_loader`, `apply_wine_defaults`.
- [`src/apidb.c`](external/AArchX/src/apidb.c): runtime lookup.
- [`app/AArchX.m`](external/AArchX/app/AArchX.m): `find_wines`, `write_crossover_shims`.
- [`docs/install.sh`](external/AArchX/docs/install.sh): the install layout copied here.

### [`README.md`](README.md)

User-facing requirements, build, use and uninstall. Must match `build.sh --help`.

### [`.gitignore`](.gitignore)

Ignores `/build/` and `.DS_Store`.

### [`LICENSE`](LICENSE)

The Unlicense, for this repository's own files only.

## Features and Recurring Development Pitfalls

### One-command build and install — Experimental/scaffold

- **Behavior:** `./build.sh` runs every step. Re-runs skip finished work through stamps, and `--force` redoes it. Steps can run alone, for example `./build.sh wine-build`.
- **Flow and owners:** [`build.sh`](build.sh) → `step_*` in [`src/steps/`](src/steps).
- **Constraints:** needs network for `brew` and `git`, a few GB of disk, and roughly an hour on first run. `deps` writes into `$MAW_PREFIX/deps` even with `--build-only`, because Wine's configure needs the final absolute paths.
- **Tests and gaps:** no automated tests. The checks are `shellcheck` and the in-script assertions (`maw_check_arch`, `_maw_wine_check_configure`, the smoke test).

### Wine under AArchX — Experimental/scaffold

- **Behavior:** `wine`, `winecfg` and the other launchers run the x86_64 WoW64 Wine under `ocerz` in cache mode by default. The default prefix is `~/.wine-macos-arm`.
- **Flow:** [`src/templates/wine-launcher.sh`](src/templates/wine-launcher.sh) → `ocerz` → `$MAW_PREFIX/wine/bin/wine`.
- **Constraints:** cache mode needs Rosetta's x86_64 shared cache, while native mode needs `runtime/apis` (`MAW_WITH_APIS=1`). AArchX's own docs list Wine compatibility; see [`external/AArchX/docs/compatibility.md`](external/AArchX/docs/compatibility.md).

### Vulkan → Metal (MoltenVK) — Experimental/scaffold

- **Behavior:** `winevulkan` loads the x86_64 MoltenVK. wined3d renders Direct3D through Vulkan by default (the launcher sets `WINE_D3D_CONFIG=renderer=vulkan`), with fixed-function state compiled to HLSL (`ffp_hlsl`, always on for Vulkan). DXVK and DXMT are not bundled.
- **Owners:** `_maw_dep_moltenvk` in [`src/steps/deps.sh`](src/steps/deps.sh); the Vulkan args in `_maw_wine_configure_args`.
- **Status:** a 32-bit Direct3D 9 test program draws its fixed-function triangle and clear correctly under `ocerz`. GTA San Andreas needs `patches/wine/0001` and `0002`. A 4-vertex triangle-fan quad fills the whole target with `0002` and only one diagonal half without it. wined3d logs `validate_state_table … should have a representative` for fixed-function states at device creation; that is harmless.

### TLS (gnutls) — Experimental/scaffold

- **Behavior:** Wine's schannel, and with it HTTPS in Windows programs, uses the x86_64 gnutls. `--no-gnutls` turns it off.

### AArchX.app integration — Experimental/scaffold

- **Behavior:** opt-in with `--with-app`. `AArchX.app` is installed and finds `~/.aarchx/ocerz`. With `--link-homebrew` as well, its *Windows programs* menu also lists this Wine. Without the app, everything works through the `wine` launchers.

### Pitfall: "Just use Homebrew's molten-vk/freetype"

- **Symptom:** the x86_64 Wine links or loads arm64 dylibs, and `dlopen` fails inside `ocerz`, so fonts or Vulkan are missing.
- **Cause and invariant:** Homebrew bottles on Apple silicon are arm64-only. Every run-time dependency must be x86_64. `maw_check_arch` enforces this for each dependency.
- **Status:** deliberate design constraint.

### Pitfall: stale stamps after changing build options

- **Symptom:** a toggle such as `--no-gnutls`, or a configure-argument edit, has no effect.
- **Cause:** the `wine-configure` and `dep-*` stamps in `build/stamps` short-circuit the steps.
- **Safe pattern:** re-run with `--force`, or delete the relevant stamp file.
- **Status:** deliberate limitation.

### Pitfall: running Wine's own binaries directly

- **Symptom:** Wine starts under Rosetta instead of AArchX, or fails with "Bad CPU type" when Rosetta is absent.
- **Cause:** the files in `$MAW_PREFIX/wine/bin` are x86_64, and their `winecfg`-style scripts exec `wine` directly.
- **Safe pattern:** use `$MAW_PREFIX/bin/*`, which runs everything under `ocerz`.
- **Status:** deliberate design.

## Interface Ownership Map

- `./build.sh` options and steps → [`build.sh`](build.sh) (`usage`, the argument loop, the dispatch).
- Configuration variables (`MAW_*`, `AARCHX_HOME`, `MOLTENVK_*`) → [`src/config.sh`](src/config.sh).
- Run-time commands `wine`, `wine64`, `wineserver`, `wineboot`, `winecfg`, `wineconsole`, `winedbg`, `winefile`, `winemine`, `winepath`, `msiexec`, `notepad`, `regedit`, `regsvr32` → [`src/templates/wine-launcher.sh`](src/templates/wine-launcher.sh), linked by `step_integrate`.
- Run-time environment `MACOS_ARM_WINE_MODE`, `MACOS_ARM_WINE_OCERZ`, `MACOS_ARM_WINE_RENDERER` → the launcher template.
- Install layout (`~/.macos-arm-wine/{bin,wine,deps}`, `~/.aarchx`, the profile PATH line, and `~/Applications/AArchX.app` with `--with-app`) → [`src/steps/aarchx.sh`](src/steps/aarchx.sh), [`src/steps/wine.sh`](src/steps/wine.sh), [`src/steps/integrate.sh`](src/steps/integrate.sh).
- `ocerz` flags and `OCERZ_*` variables → upstream [`external/AArchX/docs/reference.md`](external/AArchX/docs/reference.md).

## Build, Run, Debug, and Release

Prerequisites: an Apple silicon Mac, Xcode (the full app for MoltenVK), Homebrew, and network access. These commands mutate Homebrew, `~/.macos-arm-wine`, `~/.aarchx`, `~/Applications` and the shell profile, as noted.

```sh
git submodule update --init                # fetch external/wine and external/AArchX
./build.sh --help                          # options and steps
./build.sh                                 # full build + install + integrate (mutates the system as listed above)
./build.sh --build-only                    # prereqs deps aarchx-build wine-build (deps still go to PREFIX/deps)
./build.sh wine-build --force              # redo one step
./build.sh --verbose deps                  # stream build output
./build.sh check                           # end-to-end: throwaway prefix, 64- and 32-bit cmd.exe under ocerz
./build.sh clean                           # delete intermediate build files (auto after a full run; --keep-build skips)
./build.sh uninstall [--with-aarchx]       # remove the install (Wine prefixes kept)
shellcheck -x build.sh src/*.sh src/*/*.sh # lint (brew install shellcheck)
```

Debugging:

- Logs: `build/logs/<step>.log`. A failure prints the last 40 lines.
- Configure results: `build/wine-x86_64/include/config.h` (the `SONAME_*` lines) and `build/logs/wine-configure.log`.
- Architectures: `lipo -archs <file>`.
- Run-time: `OCERZ_STDERR_FILE=/tmp/ocerz.log wine …`, `WINEDEBUG=+loaddll wine …`, `ocerz -strace`. See AArchX's [`troubleshooting.md`](external/AArchX/docs/troubleshooting.md).
- Upstream AArchX test suite (about 30 minutes): `make -C external/AArchX check`.

Release: Not applicable. There are no packaged releases; users build from source.

## Test Ownership Map

- Script correctness → `shellcheck` (above). No unit tests exist.
- Dependency architecture → `maw_check_arch` calls in [`src/steps/deps.sh`](src/steps/deps.sh) and [`src/steps/wine.sh`](src/steps/wine.sh).
- Soname wiring → `_maw_wine_check_configure` in [`src/steps/wine.sh`](src/steps/wine.sh).
- Loader smoke test → `wine --version` in `step_integrate`.
- End-to-end, covering `wineserver`, process creation and WoW64 → `step_check` in [`src/steps/check.sh`](src/steps/check.sh) (`./build.sh check`). Run it after any Wine or AArchX bump or a configure change.
- **Known gaps:** no CI, no automated test of Vulkan or TLS under `ocerz`, and no test of `uninstall`.

## Data, Security, Privacy, and Compatibility Boundaries

- **Canonical vs. derived:** sources are canonical: the submodules, `patches/`, plus Homebrew or git for dependencies. `build/patches-applied` records what was applied to the submodules' working trees. Everything under `build/`, `$MAW_PREFIX`, `$AARCHX_HOME/runtime/apis` and `external/AArchX/runtime/apis` is derived and can be rebuilt.
- **User data:** Wine prefixes (`$WINEPREFIX`, default `~/.wine-macos-arm`) and `~/Library/Caches/ocerz` are user data. Scripts MUST NOT delete them.
- **Shared state with other tools:**
  - `$AARCHX_HOME` is shared with AArchX's official installer, which uses the same layout. Installing replaces `ocerz` but keeps other files, such as `runtime/guest32`.
  - `~/Applications/AArchX.app` is replaced only when its bundle id is `io.github.mont127.aarchx`.
  - The Homebrew `bin/wine` link is created only on request and only when the name is free.
- **Integrity and signing:** dependency tarballs are verified by Homebrew's checksums. The MoltenVK and submodule sources are git-pinned. Nothing is signed with a developer identity; dylibs that are modified get ad-hoc signatures.
- **Secrets:** none are used or stored.
- **Compatibility:** x86_64 code targets macOS `MAW_X86_DEPLOYMENT_TARGET` (11.0). Scripts target bash 3.2, and the launcher targets POSIX `sh`.

## Current Status, Known Gaps, and Roadmap Snapshot

### Shipped

- The git submodules `external/wine` and `external/AArchX`.

### Experimental / Scaffold

- `build.sh` and every step in `src/steps/`, plus the run-time launcher. The verification log below says what has actually run.

### Verification log (keep current)

Verified on 2026-12-10: macOS 27.2.1 on an 8-core Apple silicon Mac, Xcode SDK 27.2, Homebrew 7.0.15, Wine `wine-11.16`, AArchX 1.0.7 (`95aec7dc`).

- `shellcheck -x` passes on all scripts.
- `./build.sh prereqs deps` builds x86_64 freetype 2.15.0, gmp 6.3.0, nettle 4.0, libtasn1 4.21.0 and gnutls 3.8.14, plus a universal MoltenVK 1.4.2, with absolute install names. Takes about 7 min.
- `./build.sh aarchx-build` builds ocerz, the native-mode API databases and AArchX.app. Takes about 7 min.
- `./build.sh wine-build` builds the arm64 tools and the x86_64 WoW64 Wine. Takes about 19 min.
- `./build.sh --aarchx-home <scratch> --no-app --no-modify-path aarchx-install wine-install integrate check` passes:
  - the smoke test prints `wine-11.16`;
  - in `check`, a new prefix boots, 64-bit `cmd /c ver` prints "Microsoft Windows 10.0.19045", and 32-bit `syswow64\cmd.exe` runs;
  - no `ocerz` processes are left afterwards.
- A plain `./build.sh` (default `AARCHX_HOME=~/.aarchx`, no app) exits 0. It installs `~/.aarchx/ocerz` and adds the PATH line to `~/.zprofile`, so a new login shell resolves `wine` to `~/.macos-arm-wine/bin/wine` and prints `wine-11.16`. `check` passes, and the automatic `clean` shrinks `build/` from about 5 GB to 40 MB (logs and stamps).
- Later on 2026-12-10, with `patches/wine/0001` and `0002`:
  - `./build.sh wine-build wine-install integrate check` applies the patches, rebuilds Wine (29 min from a cleaned tree) and passes `check`. A later patch change reran only `make` (under a minute).
  - `maw_apply_patches` was exercised on a scratch repository under `/bin/bash` 3.2: fresh apply, re-run (skips), edited patch (reverses, then re-applies), removed patch (reverses) and a patch that does not apply (fails the build).
  - A 32-bit Direct3D 9 test program renders correctly under `ocerz` on the Vulkan renderer: fixed-function triangle, clear, and a 4-vertex fan quad.
  - GTA San Andreas (1.0 US) gets past device creation and reset to its first images on the Vulkan renderer. Its intro movies still abort: `unimplemented function winegstreamer.dll.winegstreamer_create_wm_sync_reader`, because this Wine has no GStreamer.
- **Not yet run:**
  - `--with-app` (AArchX.app);
  - `./build.sh uninstall`;
  - `--link-homebrew`;
  - a Vulkan program or an HTTPS client under `ocerz`.

### Known Gaps

- No CI and no automated tests.
- DXVK and DXMT (D3D → Vulkan/Metal) are not built. Direct3D goes through wined3d (OpenGL, or Vulkan with `MACOS_ARM_WINE_RENDERER=vulkan`).
- SDL2, gstreamer and ffmpeg are not built for x86_64, so there is no SDL joystick backend and no gstreamer media playback. Without `winegstreamer`, `wmvcore`'s delay import of `winegstreamer_create_wm_sync_reader` cannot be resolved, and a program that plays a video through it aborts ("unimplemented function winegstreamer.dll.winegstreamer_create_wm_sync_reader"). GTA San Andreas's intro movies hit this.
- Unknown — verify before changing deps: which x86 CPU extensions `ocerz` translates. The crypto stack is built without runtime-dispatched SIMD for that reason.
- wined3d's OpenGL renderer draws nothing under `ocerz`; see the contract "Default renderer: Vulkan".
- Native mode (`MACOS_ARM_WINE_MODE=native`) cannot run this Wine: `ocerz` stops with `bridge: /usr/lib/libSystem.B.dylib __thread_set_tsd_base not implemented` (exit 72), called from `ntdll.so`, which sets the gs base on macOS.
- Wine processes occasionally fail to start under `ocerz` with `could not load kernel32.dll, status c0000135`, `failed to load …/ntdll.dll error c000007b`, or `map_file_into_view mmap error Bad address` (then `explorer` does not start and no window can be created). Running the command again works.
- Display modes come from the Mac display, which has no 4:3 low resolutions. A game that needs one fails with, for example, "Cannot find 800x600 video mode". The per-program fix is the registry value `HKCU\Software\Wine\AppDefaults\<exe>\X11 Driver\EmulateModeset=Y` (read by win32u for every driver): Wine then offers its standard virtual modes, scaled to the screen.

### Near-Term Priorities

1. Run `./build.sh uninstall` and record the result above.
2. Exercise a native Vulkan program and an HTTPS client under `ocerz`.
3. Report the `pipe2`, `reserve_area` and Wine OpenGL incompatibilities to AArchX upstream, and `patches/wine/0001`/`0002` to Wine. Once fixed there, re-test newer Wine and drop the pin, the `ac_cv_func_pipe2=no` workaround, the patch or the Vulkan default.

## Task Start and Handoff Checklist

1. Read this file, then the owning `src/steps/*.sh` file and the upstream file it cites.
2. Check `git status` and `git submodule status` (plus `git -C external/wine status`, which `ignore = dirty` hides from the first). Never commit changes inside `external/*`.
3. Check the change against the principles: x86_64-only run-time dependencies, everything under `ocerz`, AArchX's layout, and no deletion of user data.
4. Edit the scripts, keeping bash 3.2 compatibility and running each `maw_x86_env` in a subshell.
5. Run `shellcheck -x build.sh src/*.sh src/*/*.sh`, plus the affected step(s) with `--force`. Read `build/logs/*.log` on failure.
6. Update `usage()`, `README.md` and this file (file subsections, contracts, verification log) in the same commit.
