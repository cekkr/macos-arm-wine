# shellcheck shell=bash
# Step "deps": builds the native libraries Wine's x86_64 Unix side loads, as
# x86_64 Mach-O, into $MAW_DEPS_PREFIX. Homebrew's bottles are arm64-only and
# cannot be loaded into an x86_64 process running under AArchX, so they are
# rebuilt from Homebrew's (checksum-verified) source archives.
#
# The install names are absolute ($MAW_DEPS_PREFIX/lib/...), and step "wine"
# hands those absolute paths to Wine's configure, so Wine dlopens them without
# any DYLD_* variable.

# _maw_autotools_dep <stamp> <formula> <configure args...>
_maw_autotools_dep() {
    local stamp=$1 formula=$2; shift 2
    if maw_stamp_done "dep-$stamp"; then
        maw_info "$stamp: already built (MAW_FORCE=1 to rebuild)"
        return 0
    fi
    maw_log "Building x86_64 $formula"
    local archive src
    archive=$(maw_brew_source "$formula")
    src="$MAW_SRC_CACHE/$stamp"
    maw_extract "$archive" "$src"
    (
        maw_x86_env
        cd "$src" || exit 1
        maw_run_logged "dep-$stamp-configure" ./configure \
            --host="$MAW_X86_HOST" --build="$MAW_BUILD_TRIPLE" \
            --prefix="$MAW_DEPS_PREFIX" --enable-shared --disable-static "$@"
        maw_run_logged "dep-$stamp-build" make -j"$MAW_JOBS"
        maw_run_logged "dep-$stamp-install" make install
    ) || exit 1
    maw_stamp_set "dep-$stamp"
}

_maw_dep_freetype() {
    _maw_autotools_dep freetype freetype \
        --with-zlib=yes --with-bzip2=no --with-png=no --with-harfbuzz=no --with-brotli=no
    maw_check_arch "$(maw_dep_dylib 'libfreetype.*.dylib')" x86_64
}

_maw_dep_gnutls() {
    # gmp: --disable-assembly keeps it to plain C, so no CPU-specific x86
    # extension has to be translated (and cross-assembling is avoided).
    _maw_autotools_dep gmp gmp ABI=64 --disable-assembly --enable-cxx=no
    # nettle: no fat binary (no runtime AES-NI/SHA-NI dispatch), no docs.
    _maw_autotools_dep nettle nettle --disable-documentation --disable-fat \
        --disable-openssl --with-include-path="$MAW_DEPS_PREFIX/include" \
        --with-lib-path="$MAW_DEPS_PREFIX/lib"
    # libtasn1: gnutls 3.8 no longer bundles it.
    _maw_autotools_dep libtasn1 libtasn1 --disable-doc
    # gnutls: everything Wine does not use is off; libunistring is the bundled
    # copy, so no further x86_64 library is needed.
    _maw_autotools_dep gnutls gnutls \
        --with-included-unistring --without-p11-kit \
        --without-idn --without-brotli --without-zstd --without-tpm --without-tpm2 \
        --disable-hardware-acceleration --disable-doc --disable-manpages \
        --disable-tools --disable-tests --disable-cxx \
        --disable-nls --disable-libdane --disable-full-test-suite
    maw_check_arch "$(maw_dep_dylib 'libgnutls.*.dylib')" x86_64
}

_maw_dep_moltenvk() {
    if maw_stamp_done dep-moltenvk; then
        maw_info "MoltenVK: already built (MAW_FORCE=1 to rebuild)"
        return 0
    fi
    local dest="$MAW_DEPS_PREFIX/lib/libMoltenVK.dylib" dylib=""
    mkdir -p "$MAW_DEPS_PREFIX/lib"

    # Homebrew's molten-vk is used when it happens to carry an x86_64 slice.
    if brew list --formula molten-vk >/dev/null 2>&1; then
        local brewed
        brewed="$(maw_brew_prefix molten-vk)/lib/libMoltenVK.dylib"
        if [ -f "$brewed" ] && lipo -archs "$brewed" 2>/dev/null | grep -qw x86_64; then
            maw_log "Using Homebrew's universal MoltenVK"
            dylib=$brewed
        else
            maw_info "Homebrew's molten-vk is $(lipo -archs "$brewed" 2>/dev/null || echo '?')-only; building a universal one"
        fi
    fi

    if [ -z "$dylib" ]; then
        maw_log "Building MoltenVK $MOLTENVK_VERSION (universal; this takes a while)"
        local src="$MAW_SRC_CACHE/MoltenVK-$MOLTENVK_VERSION"
        if [ ! -d "$src/.git" ]; then
            rm -rf "$src"
            mkdir -p "$MAW_SRC_CACHE"
            maw_run_logged moltenvk-clone git clone --depth 1 --branch "v$MOLTENVK_VERSION" "$MOLTENVK_REPO" "$src"
        fi
        (
            cd "$src" || exit 1
            maw_run_logged moltenvk-fetch-deps ./fetchDependencies --macos
            maw_run_logged moltenvk-build make macos
        ) || exit 1
        dylib=$(find "$src/Package/Release/MoltenVK" -name libMoltenVK.dylib -path '*macOS*' | head -n 1)
        [ -n "$dylib" ] || maw_die "MoltenVK build produced no macOS libMoltenVK.dylib"
    fi

    maw_check_arch "$dylib" x86_64
    rm -f "$dest"
    cp "$dylib" "$dest"
    chmod u+w "$dest"
    # Logged: install_name_tool warns that the signature is invalidated; re-signed next.
    maw_run_logged moltenvk-install-name install_name_tool -id "$dest" "$dest"
    codesign --force --sign - "$dest" >/dev/null 2>&1 || maw_die "could not re-sign $dest"
    maw_stamp_set dep-moltenvk
}

step_deps() {
    mkdir -p "$MAW_PREFIX" "$MAW_DEPS_PREFIX"
    [ -f "$MAW_MARKER" ] || printf 'Managed by macos-arm-wine (%s). Safe to delete with ./build.sh uninstall.\n' "$MAW_ROOT" >"$MAW_MARKER"
    _maw_dep_freetype
    if maw_enabled MAW_WITH_GNUTLS; then _maw_dep_gnutls; else maw_info "gnutls: disabled"; fi
    if maw_enabled MAW_WITH_MOLTENVK; then _maw_dep_moltenvk; else maw_info "MoltenVK: disabled"; fi
}
