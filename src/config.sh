# shellcheck shell=bash disable=SC2034 # variables are consumed by the sourced step scripts
# Default configuration for build.sh. Every value can be overridden from the
# environment (e.g. `MAW_PREFIX=/opt/maw ./build.sh`) or, for the common ones,
# from build.sh's command-line options. Sourced by build.sh after
# src/lib/common.sh; it MUST NOT have side effects other than setting variables.

# --- Install locations -------------------------------------------------------
# Root of everything this project installs except AArchX. No spaces allowed:
# autotools-based builds (Wine, gnutls, gmp) break on prefixes with spaces.
: "${MAW_PREFIX:=$HOME/.macos-arm-wine}"
# AArchX home. ~/.aarchx is the layout AArchX's own installer uses, so
# AArchX.app and its CrossOver scripts find the ocerz installed here.
: "${AARCHX_HOME:=$HOME/.aarchx}"
# Default Wine prefix used by the wrappers when WINEPREFIX is unset. User data:
# never deleted by uninstall.
: "${MAW_DEFAULT_WINEPREFIX:=$HOME/.wine-macos-arm}"

# --- Build locations ---------------------------------------------------------
: "${MAW_BUILD_DIR:=$MAW_ROOT/build}"
: "${MAW_JOBS:=$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"

# --- x86_64 toolchain ----------------------------------------------------------
# Wine's Unix side and its native dependencies are x86_64 Mach-O: AArchX
# translates x86_64 processes, so nothing arm64 can be loaded into them.
: "${MAW_X86_HOST:=x86_64-apple-darwin}"
: "${MAW_BUILD_TRIPLE:=aarch64-apple-darwin}"
: "${MAW_X86_DEPLOYMENT_TARGET:=11.0}"

# --- Component versions ------------------------------------------------------
# freetype, gmp, nettle and gnutls sources come from Homebrew (`brew fetch
# --build-from-source`), which verifies their checksums: their versions follow
# the local Homebrew formulae. MoltenVK is cloned at this tag.
: "${MOLTENVK_VERSION:=1.4.2}"
: "${MOLTENVK_REPO:=https://github.com/KhronosGroup/MoltenVK.git}"

# --- Feature toggles (1 = on, 0 = off) -------------------------------------------
: "${MAW_WITH_GNUTLS:=1}"      # TLS for Wine's schannel/secur32 (HTTPS in Windows apps)
: "${MAW_WITH_MOLTENVK:=1}"    # Vulkan -> Metal for winevulkan (Vulkan apps, DXVK, wined3d vulkan renderer)
: "${MAW_WITH_APIS:=1}"        # generate AArchX native-mode API databases (needed by `-native`)
: "${MAW_INSTALL_APP:=0}"      # also build/install AArchX.app (optional GUI; Wine does not need it)
: "${MAW_MODIFY_PATH:=1}"      # add the wrapper and ocerz dirs to PATH in the shell profile
: "${MAW_LINK_HOMEBREW:=0}"    # symlink the x86_64 wine into Homebrew's bin so AArchX.app lists it

# --- Derived paths (not meant to be overridden) --------------------------------
MAW_DEPS_PREFIX="$MAW_PREFIX/deps"
MAW_WINE_PREFIX="$MAW_PREFIX/wine"
MAW_WRAPPER_BIN="$MAW_PREFIX/bin"
MAW_MARKER="$MAW_PREFIX/.macos-arm-wine"
MAW_WINE_SRC="$MAW_ROOT/external/wine"
MAW_AARCHX_SRC="$MAW_ROOT/external/AArchX"
MAW_LOG_DIR="$MAW_BUILD_DIR/logs"
MAW_STAMP_DIR="$MAW_BUILD_DIR/stamps"
MAW_SRC_CACHE="$MAW_BUILD_DIR/src"
MAW_PROFILE_MARK="# added by macos-arm-wine"
