# shellcheck shell=bash
# Steps "aarchx-build" and "aarchx-install".
#
# AArchX builds in its own tree with its Makefile (outputs are ignored by its
# .gitignore). The install reproduces the layout of AArchX's own installer
# (external/AArchX/docs/install.sh): $AARCHX_HOME/ocerz, its runtime/ beside
# it (ocerz finds runtime/apis next to its real path, src/apidb.c), bin/ocerz
# as a symlink for PATH, and AArchX.app in ~/Applications.

MAW_AARCHX_APP_ID=io.github.mont127.aarchx
MAW_LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

step_aarchx_build() {
    maw_log "Applying patches/AArchX to external/AArchX"
    maw_apply_patches AArchX "$MAW_AARCHX_SRC"
    maw_log "Building AArchX (ocerz)"
    maw_run_logged aarchx-build make -C "$MAW_AARCHX_SRC" -j"$MAW_JOBS" ocerz
    maw_check_arch "$MAW_AARCHX_SRC/ocerz" arm64
    "$MAW_AARCHX_SRC/ocerz" version >/dev/null 2>&1 || maw_die "the freshly built ocerz does not run"
    maw_info "$("$MAW_AARCHX_SRC/ocerz" version 2>&1 | head -n 1)"

    if maw_enabled MAW_WITH_APIS; then
        maw_log "Generating AArchX native-mode API databases from the macOS SDK"
        maw_run_logged aarchx-apis make -C "$MAW_AARCHX_SRC" apis
    fi
    if maw_enabled MAW_INSTALL_APP; then
        maw_log "Building AArchX.app"
        maw_run_logged aarchx-app make -C "$MAW_AARCHX_SRC" app
    fi
}

_maw_is_aarchx_app() {
    [ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null)" = "$MAW_AARCHX_APP_ID" ]
}

step_aarchx_install() {
    [ -x "$MAW_AARCHX_SRC/ocerz" ] || maw_die "AArchX is not built yet: run ./build.sh aarchx-build"
    maw_log "Installing AArchX into $AARCHX_HOME"
    if [ -e "$AARCHX_HOME" ] && [ ! -x "$AARCHX_HOME/ocerz" ] && [ -n "$(ls -A "$AARCHX_HOME" 2>/dev/null)" ]; then
        maw_die "$AARCHX_HOME exists and is not an AArchX install; set AARCHX_HOME"
    fi
    mkdir -p "$AARCHX_HOME/bin" "$AARCHX_HOME/runtime" "$AARCHX_HOME/tools"
    # Replace atomically-ish: copy beside, then rename over (a running ocerz
    # keeps its old inode).
    local f
    for f in ocerz ocerz-umbrella; do
        [ -f "$MAW_AARCHX_SRC/$f" ] || continue
        cp "$MAW_AARCHX_SRC/$f" "$AARCHX_HOME/.$f.new"
        chmod 755 "$AARCHX_HOME/.$f.new"
        mv -f "$AARCHX_HOME/.$f.new" "$AARCHX_HOME/$f"
    done
    ln -sfn ../ocerz "$AARCHX_HOME/bin/ocerz"
    if [ -d "$MAW_AARCHX_SRC/runtime/apis" ]; then
        rm -rf "$AARCHX_HOME/runtime/apis"
        cp -R "$MAW_AARCHX_SRC/runtime/apis" "$AARCHX_HOME/runtime/apis"
    fi
    # Helpers the official layout ships (32-bit Mac game runtimes); optional.
    for f in fetch_guest32_cxx.sh fetch_guest32_x11.sh; do
        [ -f "$MAW_AARCHX_SRC/tools/$f" ] && install -m 755 "$MAW_AARCHX_SRC/tools/$f" "$AARCHX_HOME/tools/$f"
    done
    "$AARCHX_HOME/ocerz" version >/dev/null 2>&1 || maw_die "installed ocerz does not run"
    maw_info "installed $("$AARCHX_HOME/ocerz" version 2>&1 | head -n 1)"

    if maw_enabled MAW_INSTALL_APP && [ -d "$MAW_AARCHX_SRC/AArchX.app" ]; then
        local app="$HOME/Applications/AArchX.app"
        if [ -e "$app" ] && ! _maw_is_aarchx_app "$app"; then
            maw_warn "$app exists and is not AArchX; leaving it alone"
        else
            mkdir -p "$HOME/Applications"
            rm -rf "$app"
            cp -R "$MAW_AARCHX_SRC/AArchX.app" "$app"
            if [ "$AARCHX_HOME" != "$HOME/.aarchx" ]; then
                defaults write "$MAW_AARCHX_APP_ID" OcerzPath "$AARCHX_HOME/ocerz"
            fi
            "$MAW_LSREGISTER" -f "$app" >/dev/null 2>&1 || true
            maw_info "installed $app"
        fi
    fi
}
