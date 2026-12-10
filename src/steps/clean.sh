# shellcheck shell=bash
# Step "clean": frees the space taken by intermediate build files (object
# files, unpacked sources, the Wine build trees; about 5 GB), once their
# results are installed. Runs automatically at the end of a complete
# successful `./build.sh` (all steps, check passed) unless --keep-build.
#
# Kept: build/logs, the dep-* stamps (deps are installed in $MAW_PREFIX/deps
# and need no build tree), the installed Wine/AArchX, and the ocerz binary in
# external/AArchX. Cleared: the Wine stamps, so the next wine-build/wine-install
# rebuilds Wine from scratch instead of installing from a tree that is gone.
# Never touches files tracked by the submodules (so not `make -C AArchX clean`,
# which deletes AArchX's committed tests/unit/bin).

step_clean() {
    maw_log "Cleaning intermediate build files"
    local before
    before=$(du -sh "$MAW_BUILD_DIR" 2>/dev/null | awk '{print $1}')
    rm -rf "$MAW_BUILD_DIR/wine-tools" "$MAW_BUILD_DIR/wine-x86_64" \
        "$MAW_BUILD_DIR/src" "$MAW_BUILD_DIR/check-prefix" "$MAW_BUILD_DIR/probe"
    rm -f "$MAW_BUILD_DIR"/*.out
    maw_stamp_clear wine-tools
    maw_stamp_clear wine-configure
    maw_stamp_clear wine-build
    # AArchX objects and dependency files (ignored by its .gitignore).
    rm -f "$MAW_AARCHX_SRC"/src/*.o "$MAW_AARCHX_SRC"/src/*.d
    maw_info "build/ went from ${before:-?} to $(du -sh "$MAW_BUILD_DIR" 2>/dev/null | awk '{print $1}')"
}
