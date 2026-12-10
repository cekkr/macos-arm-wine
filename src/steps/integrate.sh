# shellcheck shell=bash
# Step "integrate": makes the installed Wine and AArchX work together.
#   - $MAW_PREFIX/bin/macos-arm-wine-launcher from src/templates/wine-launcher.sh,
#     symlinked as wine, wine64, wineserver, winecfg, regedit, ...
#   - PATH line in the shell profile (MAW_MODIFY_PATH=1)
#   - optional Homebrew-bin symlink so AArchX.app lists this Wine (MAW_LINK_HOMEBREW=1)
#   - smoke test: `wine --version` through ocerz

# Commands from Wine's bin/ that get a launcher symlink when Wine installed them.
MAW_WINE_COMMANDS="wineboot winecfg wineconsole winedbg winefile winemine winepath msiexec notepad regedit regsvr32"

step_integrate() {
    [ -x "$MAW_WINE_PREFIX/bin/wine" ] || maw_die "Wine is not installed: run ./build.sh wine-install"
    [ -x "$AARCHX_HOME/ocerz" ] || maw_die "AArchX is not installed: run ./build.sh aarchx-install"

    maw_log "Installing launchers into $MAW_WRAPPER_BIN"
    mkdir -p "$MAW_WRAPPER_BIN"
    local launcher="$MAW_WRAPPER_BIN/macos-arm-wine-launcher" renderer=gl
    # wined3d's OpenGL renderer draws nothing under ocerz; Vulkan (MoltenVK)
    # works, so it is the default whenever this install has MoltenVK.
    [ -f "$MAW_DEPS_PREFIX/lib/libMoltenVK.dylib" ] && renderer=vulkan
    maw_info "default Direct3D renderer: $renderer (MACOS_ARM_WINE_RENDERER overrides)"
    sed -e "s|@MAW_WINE_PREFIX@|$MAW_WINE_PREFIX|g" \
        -e "s|@AARCHX_HOME@|$AARCHX_HOME|g" \
        -e "s|@MAW_DEFAULT_WINEPREFIX@|$MAW_DEFAULT_WINEPREFIX|g" \
        -e "s|@MAW_DEFAULT_RENDERER@|$renderer|g" \
        "$MAW_ROOT/src/templates/wine-launcher.sh" >"$launcher.new"
    chmod 755 "$launcher.new"
    mv -f "$launcher.new" "$launcher"

    local cmd
    # Drop links from an earlier install, then link what this Wine provides.
    find "$MAW_WRAPPER_BIN" -type l -lname macos-arm-wine-launcher -delete
    for cmd in wine wine64 wineserver; do
        ln -sfn macos-arm-wine-launcher "$MAW_WRAPPER_BIN/$cmd"
    done
    for cmd in $MAW_WINE_COMMANDS; do
        [ -e "$MAW_WINE_PREFIX/bin/$cmd" ] && ln -sfn macos-arm-wine-launcher "$MAW_WRAPPER_BIN/$cmd"
    done
    maw_info "commands: $(cd "$MAW_WRAPPER_BIN" && find . -type l | sed 's|^\./||' | sort | tr '\n' ' ')"

    _maw_integrate_path
    _maw_integrate_homebrew

    maw_log "Smoke test: wine --version under ocerz"
    local out
    if out=$("$MAW_WRAPPER_BIN/wine" --version 2>&1); then
        maw_info "$out"
    else
        printf '%s\n' "$out" >&2
        maw_die "wine --version failed under ocerz"
    fi
}

# Prints a path with a leading $HOME kept symbolic, for the profile line.
_maw_home_rel() {
    # shellcheck disable=SC2016 # a literal $HOME is wanted in the profile
    case "$1" in
        "$HOME"/*) printf '$HOME%s' "${1#"$HOME"}" ;;
        *) printf '%s' "$1" ;;
    esac
}

_maw_integrate_path() {
    local profile dirs line
    if ! maw_enabled MAW_MODIFY_PATH; then
        maw_info "PATH not modified; add $MAW_WRAPPER_BIN and $AARCHX_HOME/bin to PATH yourself"
        return 0
    fi
    profile=$(maw_profile_file)
    if [ -z "$profile" ]; then
        maw_warn "unknown login shell ${SHELL:-}; add $MAW_WRAPPER_BIN and $AARCHX_HOME/bin to PATH yourself"
        return 0
    fi
    dirs="$(_maw_home_rel "$MAW_WRAPPER_BIN"):$(_maw_home_rel "$AARCHX_HOME/bin")"
    line="export PATH=\"$dirs:\$PATH\"  $MAW_PROFILE_MARK"
    if [ -f "$profile" ] && grep -qF "$MAW_PROFILE_MARK" "$profile"; then
        # Rewrite our line in place (paths may have changed).
        local tmp="$profile.maw.$$"
        grep -vF "$MAW_PROFILE_MARK" "$profile" >"$tmp" || true
        printf '%s\n' "$line" >>"$tmp"
        cat "$tmp" >"$profile"
        rm -f "$tmp"
        maw_info "updated PATH line in $profile"
    else
        printf '\n%s\n' "$line" >>"$profile"
        maw_info "added PATH line to $profile; open a new terminal to use it"
    fi
}

_maw_integrate_homebrew() {
    maw_enabled MAW_LINK_HOMEBREW || return 0
    # AArchX.app lists an x86_64 wine found in Homebrew's bin (app/AArchX.m,
    # find_wines). The link targets the real binary: the app resolves symlinks
    # and checks the architecture, and runs it under ocerz itself.
    local link
    link="$(maw_brew_prefix)/bin/wine"
    if [ -e "$link" ] || [ -L "$link" ]; then
        case "$(readlink "$link" 2>/dev/null)" in
            "$MAW_WINE_PREFIX"/*) ;;
            *) maw_warn "$link exists and is not ours; not linking"; return 0 ;;
        esac
    fi
    ln -sfn "$MAW_WINE_PREFIX/bin/wine" "$link"
    maw_info "linked $link -> $MAW_WINE_PREFIX/bin/wine (AArchX.app's Windows programs menu)"
}
