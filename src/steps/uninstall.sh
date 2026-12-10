# shellcheck shell=bash
# Step "uninstall": removes what this project installed. Wine prefixes
# (Windows programs and their data, e.g. $MAW_DEFAULT_WINEPREFIX) are user
# data and are never touched. AArchX is removed only with --with-aarchx.

step_uninstall() {
    maw_log "Uninstalling macos-arm-wine"
    local link
    if command -v brew >/dev/null 2>&1; then
        link="$(maw_brew_prefix)/bin/wine"
        case "$(readlink "$link" 2>/dev/null)" in
            "$MAW_PREFIX"/*) rm -f "$link"; maw_info "removed $link" ;;
        esac
    fi
    if [ -d "$MAW_PREFIX" ]; then
        [ -f "$MAW_MARKER" ] || maw_die "$MAW_PREFIX has no $(basename "$MAW_MARKER") marker; not deleting it"
        rm -rf "$MAW_PREFIX"
        maw_info "removed $MAW_PREFIX"
    else
        maw_info "nothing at $MAW_PREFIX"
    fi
    local f
    for f in "$HOME/.zprofile" "$HOME/.bash_profile"; do
        if [ -f "$f" ] && grep -qF "$MAW_PROFILE_MARK" "$f"; then
            local tmp="$f.maw.$$"
            grep -vF "$MAW_PROFILE_MARK" "$f" >"$tmp" || true
            cat "$tmp" >"$f"
            rm -f "$tmp"
            maw_info "removed the PATH line from $f"
        fi
    done
    rm -rf "$MAW_STAMP_DIR"

    if maw_enabled MAW_UNINSTALL_AARCHX; then
        local app="$HOME/Applications/AArchX.app"
        if [ -d "$app" ] && _maw_is_aarchx_app "$app"; then
            "$MAW_LSREGISTER" -u "$app" >/dev/null 2>&1 || true
            rm -rf "$app"
            maw_info "removed $app"
        fi
        if [ -x "$AARCHX_HOME/ocerz" ]; then
            rm -rf "$AARCHX_HOME"
            maw_info "removed $AARCHX_HOME"
        fi
        maw_info "AArchX's translation cache (~/Library/Caches/ocerz) is left in place"
    else
        maw_info "AArchX left installed in $AARCHX_HOME (use --with-aarchx to remove it)"
    fi
    maw_info "Wine prefixes such as $MAW_DEFAULT_WINEPREFIX are left in place"
}
