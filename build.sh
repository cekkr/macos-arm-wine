#!/usr/bin/env bash
# macos-arm-wine: builds Wine (external/wine) for x86_64 macOS and AArchX
# (external/AArchX), installs both, and wires Wine to run under AArchX's
# x86_64 -> arm64 translator on Apple silicon.
#
#   ./build.sh                 every step: prereqs deps aarchx-build wine-build
#                              aarchx-install wine-install integrate check
#   ./build.sh wine-build      only the named step(s), in the order given
#   ./build.sh uninstall       remove what was installed (see --with-aarchx)
#   ./build.sh --help
#
# Step implementations live in src/steps/, defaults in src/config.sh.
set -euo pipefail

MAW_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=src/lib/common.sh
. "$MAW_ROOT/src/lib/common.sh"

MAW_ALL_STEPS="prereqs deps aarchx-build wine-build aarchx-install wine-install integrate check"

usage() {
    cat <<EOF
Usage: ./build.sh [options] [step...]

Steps (default: all of them, in this order):
  prereqs         check the Mac, init submodules, brew-install build tools
  deps            build x86_64 freetype, gnutls (+gmp, nettle, libtasn1), MoltenVK into PREFIX/deps
  aarchx-build    build ocerz (+ native-mode API databases, AArchX.app)
  wine-build      build Wine's arm64 tools, then Wine for x86_64 (i386+x86_64 PE)
  aarchx-install  install ocerz into AARCHX_HOME and AArchX.app into ~/Applications
  wine-install    install Wine into PREFIX/wine
  integrate       install wine/winecfg/... launchers into PREFIX/bin, PATH line, smoke test
  check           boot a throwaway prefix in BUILD_DIR and run 64- and 32-bit cmd.exe
  uninstall       remove PREFIX, the PATH line and (with --with-aarchx) AArchX
  all             every step except uninstall

Options:
  --prefix DIR          install root (default: \$HOME/.macos-arm-wine)
  --aarchx-home DIR     AArchX install dir (default: \$HOME/.aarchx)
  --wineprefix DIR      default WINEPREFIX of the launchers (default: \$HOME/.wine-macos-arm)
  --build-dir DIR       build tree (default: ./build)
  -j, --jobs N          parallel jobs (default: CPU count)
  --build-only          run prereqs deps aarchx-build wine-build (deps still go to PREFIX/deps)
  --force               ignore stamps and redo finished work
  --verbose             stream build output (always logged to BUILD_DIR/logs)
  --no-gnutls           build Wine without TLS (no HTTPS in Windows programs)
  --no-moltenvk         build Wine without Vulkan (no Vulkan -> Metal)
  --no-apis             skip AArchX native-mode API databases (-native mode won't work)
  --no-app              do not build/install AArchX.app
  --no-modify-path      do not touch ~/.zprofile / ~/.bash_profile
  --link-homebrew       symlink the x86_64 wine into Homebrew's bin so AArchX.app lists it
  --with-aarchx         with uninstall: remove AArchX and AArchX.app too
  -h, --help            this text

Environment variables in src/config.sh override the same defaults.
EOF
}

steps=""
# shellcheck disable=SC2034 # MAW_UNINSTALL_AARCHX is read by src/steps/uninstall.sh
while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) MAW_PREFIX=${2:?}; shift ;;
        --prefix=*) MAW_PREFIX=${1#*=} ;;
        --aarchx-home) AARCHX_HOME=${2:?}; shift ;;
        --aarchx-home=*) AARCHX_HOME=${1#*=} ;;
        --wineprefix) MAW_DEFAULT_WINEPREFIX=${2:?}; shift ;;
        --wineprefix=*) MAW_DEFAULT_WINEPREFIX=${1#*=} ;;
        --build-dir) MAW_BUILD_DIR=${2:?}; shift ;;
        --build-dir=*) MAW_BUILD_DIR=${1#*=} ;;
        -j | --jobs) MAW_JOBS=${2:?}; shift ;;
        -j*) MAW_JOBS=${1#-j} ;;
        --jobs=*) MAW_JOBS=${1#*=} ;;
        --build-only) steps="$steps prereqs deps aarchx-build wine-build" ;;
        --force) MAW_FORCE=1 ;;
        --verbose) MAW_VERBOSE=1 ;;
        --no-gnutls) MAW_WITH_GNUTLS=0 ;;
        --no-moltenvk) MAW_WITH_MOLTENVK=0 ;;
        --no-apis) MAW_WITH_APIS=0 ;;
        --no-app) MAW_INSTALL_APP=0 ;;
        --no-modify-path) MAW_MODIFY_PATH=0 ;;
        --link-homebrew) MAW_LINK_HOMEBREW=1 ;;
        --with-aarchx) MAW_UNINSTALL_AARCHX=1 ;;
        -h | --help) usage; exit 0 ;;
        all) steps="$steps $MAW_ALL_STEPS" ;;
        prereqs | deps | aarchx-build | wine-build | aarchx-install | wine-install | integrate | check | uninstall)
            steps="$steps $1" ;;
        *) usage >&2; maw_die "unknown argument: $1" ;;
    esac
    shift
done
[ -n "$steps" ] || steps=$MAW_ALL_STEPS

# shellcheck source=src/config.sh
. "$MAW_ROOT/src/config.sh"
for f in "$MAW_ROOT"/src/steps/*.sh; do
    # shellcheck source=/dev/null
    . "$f"
done

case "$MAW_PREFIX" in /*) ;; *) maw_die "--prefix must be an absolute path" ;; esac
mkdir -p "$MAW_BUILD_DIR"

start=$(date +%s)
for step in $steps; do
    case "$step" in
        prereqs) step_prereqs ;;
        deps) step_deps ;;
        aarchx-build) step_aarchx_build ;;
        wine-build) step_wine_build ;;
        aarchx-install) step_aarchx_install ;;
        wine-install) step_wine_install ;;
        integrate) step_integrate ;;
        check) step_check ;;
        uninstall) step_uninstall ;;
    esac
done

maw_log "Done in $(( ($(date +%s) - start) / 60 )) min: $steps"
case " $steps " in
    *" integrate "*)
        cat <<EOF

Wine runs under AArchX. In a new terminal (or: export PATH="$MAW_WRAPPER_BIN:$AARCHX_HOME/bin:\$PATH"):
  wine --version
  wineboot -u                        # create the prefix (default $MAW_DEFAULT_WINEPREFIX)
  wine notepad
  wine /path/to/program.exe
  MACOS_ARM_WINE_RENDERER=vulkan wine game.exe   # Direct3D via wined3d -> Vulkan -> MoltenVK -> Metal
  MACOS_ARM_WINE_MODE=native wine program.exe    # AArchX native mode (no Rosetta cache)
EOF
        ;;
esac
