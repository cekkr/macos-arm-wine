# shellcheck shell=bash
# Step "prereqs": checks the host and installs build tools with Homebrew.
# Changes nothing outside Homebrew and the git submodules.

# freetype here is arm64, for Wine's build-time sfnt2fon only (src/steps/wine.sh).
MAW_BREW_FORMULAE="mingw-w64 bison pkgconf cmake gettext freetype"

step_prereqs() {
    maw_log "Checking host"
    [ "$(uname -s)" = Darwin ] || maw_die "macOS only"
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] || maw_die "Apple silicon (arm64) Mac required"
    case "$MAW_PREFIX$AARCHX_HOME$MAW_BUILD_DIR" in
        *" "*) maw_die "MAW_PREFIX, AARCHX_HOME and MAW_BUILD_DIR must not contain spaces" ;;
    esac
    case "$MAW_PREFIX" in /*) ;; *) maw_die "MAW_PREFIX must be an absolute path" ;; esac
    case "$AARCHX_HOME" in /*) ;; *) maw_die "AARCHX_HOME must be an absolute path" ;; esac

    xcode-select -p >/dev/null 2>&1 || maw_die "Xcode Command Line Tools missing: xcode-select --install"
    xcrun --sdk macosx --show-sdk-path >/dev/null 2>&1 || maw_die "no macOS SDK found by xcrun"
    maw_need_cmd clang
    maw_need_cmd make
    maw_need_cmd git
    maw_need_cmd brew "install Homebrew from https://brew.sh"
    if maw_enabled MAW_WITH_MOLTENVK; then
        xcodebuild -version >/dev/null 2>&1 ||
            maw_die "MoltenVK needs the full Xcode app (xcodebuild); install Xcode or pass --no-moltenvk"
        maw_need_cmd python3
    fi

    # x86_64 code must be compilable and linkable with the SDK.
    local probe="$MAW_BUILD_DIR/probe"
    mkdir -p "$MAW_BUILD_DIR"
    printf 'int main(void){return 0;}\n' >"$probe.c"
    clang -arch x86_64 "$probe.c" -o "$probe" >/dev/null 2>&1 ||
        maw_die "clang cannot build x86_64 binaries with this SDK"
    rm -f "$probe" "$probe.c"

    # AArchX cache mode (the mode used for Wine) reads Apple's x86_64 shared
    # cache, which ships with Rosetta. Native mode works without it.
    local found=0 d
    for d in /System/Volumes/Preboot/Cryptexes/Rosetta /System/Volumes/Preboot/Cryptexes/OS; do
        [ -f "$d/System/Library/dyld/dyld_shared_cache_x86_64" ] && found=1
    done
    if [ "$found" = 0 ]; then
        maw_warn "Rosetta's x86_64 shared cache is missing: AArchX cache mode (the default for Wine) will not work."
        maw_warn "Install it with: softwareupdate --install-rosetta --agree-to-license"
        maw_warn "or run Wine in native mode: MACOS_ARM_WINE_MODE=native wine ..."
    fi

    maw_log "Checking submodules"
    if [ ! -f "$MAW_WINE_SRC/configure" ] || [ ! -f "$MAW_AARCHX_SRC/Makefile" ]; then
        maw_run_logged submodules git -C "$MAW_ROOT" submodule update --init
    fi
    [ -f "$MAW_WINE_SRC/configure" ] || maw_die "external/wine is empty"
    [ -f "$MAW_AARCHX_SRC/Makefile" ] || maw_die "external/AArchX is empty"

    maw_log "Installing build tools with Homebrew"
    local f missing=""
    for f in $MAW_BREW_FORMULAE; do
        brew list --formula "$f" >/dev/null 2>&1 || missing="$missing $f"
    done
    if [ -n "$missing" ]; then
        # shellcheck disable=SC2086 # word splitting is intended
        maw_run_logged brew-install brew install $missing
    else
        maw_info "all present: $MAW_BREW_FORMULAE"
    fi
    maw_need_cmd x86_64-w64-mingw32-gcc "brew install mingw-w64"
    maw_need_cmd i686-w64-mingw32-gcc "brew install mingw-w64"
    [ -x "$(maw_brew_prefix bison)/bin/bison" ] || maw_die "Homebrew bison missing (Xcode's bison 2.3 is too old for Wine)"
}
