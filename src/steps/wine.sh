# shellcheck shell=bash
# Steps "wine-build" and "wine-install".
#
# Wine is cross-compiled: the build machine is arm64, the host (where Wine
# runs) is x86_64 macOS, translated at run time by AArchX. That takes two
# trees:
#   build/wine-tools   arm64 build of Wine's own tools (winebuild, widl, wrc,
#                      makedep...), configured natively, `make __tooldeps__ nls/all`.
#   build/wine-x86_64  the real build, --host=x86_64-apple-darwin and
#                      --with-wine-tools=build/wine-tools.
# PE code is built for i386 and x86_64 with MinGW-w64 (new WoW64: 32-bit
# Windows programs run in the 64-bit Unix process, so no i386 Mach-O exists).

_maw_wine_path() {
    # Homebrew's bison (keg-only) ahead of Xcode's 2.3.
    PATH="$(maw_brew_prefix bison)/bin:$PATH"
    export PATH
}

# Stamp key: the Wine commit. Tools and tree from different Wine versions
# must never be mixed.
_maw_wine_key() { git -C "$MAW_WINE_SRC" rev-parse HEAD 2>/dev/null || echo unknown; }
# The compile stamp also follows patches/wine, so adding or editing a patch
# reruns make (incrementally) without reconfiguring.
_maw_wine_build_key() { echo "$(_maw_wine_key)+patches=$(maw_patch_key wine)"; }

_maw_wine_tools() {
    local dir="$MAW_BUILD_DIR/wine-tools" key
    key=$(_maw_wine_key)
    if maw_stamp_done wine-tools "$key"; then
        maw_info "Wine tools: already built (MAW_FORCE=1 to rebuild)"
        return 0
    fi
    maw_log "Building Wine's tools for the arm64 build machine"
    rm -rf "$dir"
    mkdir -p "$dir"
    (
        _maw_wine_path
        cd "$dir" || exit 1
        # Only the tools are built from this tree, so optional libraries are
        # off, except FreeType: sfnt2fon (builds fonts/*.fon) needs it. This
        # is Homebrew's arm64 freetype, right for a tool run on this machine.
        maw_run_logged wine-tools-configure "$MAW_WINE_SRC/configure" \
            --enable-archs=x86_64 --disable-tests --without-x --with-freetype \
            --without-gnutls --without-vulkan --without-sdl --without-gstreamer \
            --without-ffmpeg --without-wayland
        # nls/all links the .nls tables into this tree: wrc, run from
        # wine-tools/tools/wrc, reads locale.nls from wine-tools/nls
        # (get_nlsdir in tools/tools.h), not from the source tree.
        maw_run_logged wine-tools-build make -j"$MAW_JOBS" __tooldeps__ nls/all
    ) || exit 1
    maw_stamp_set wine-tools "$key"
}

# Arguments for the x86_64 configure: optional libraries are either our
# x86_64 deps or off. ac_cv_lib_soname_* pre-answers WINE_CHECK_SONAME with the
# absolute dylib path, so Wine dlopens exactly that file; the default answer is
# the bare file name, which would need DYLD_FALLBACK_LIBRARY_PATH at run time.
_maw_wine_configure_args() {
    local lib
    # shellcheck disable=SC2054 # --enable-archs takes a comma list
    MAW_WINE_ARGS=(
        --prefix="$MAW_WINE_PREFIX"
        --host="$MAW_X86_HOST" --build="$MAW_BUILD_TRIPLE"
        --with-wine-tools="$MAW_BUILD_DIR/wine-tools"
        --enable-archs=i386,x86_64
        --disable-tests
        --without-x --without-wayland --without-fontconfig
        --without-sdl --without-gstreamer --without-ffmpeg
        --without-krb5 --without-gssapi --without-netapi --without-usb
        --without-v4l2 --without-pulse --without-alsa --without-oss
        --without-dbus --without-sane --without-gphoto --without-capi
        --without-udev --without-inotify --without-va --without-hwloc
        # pipe2 is new in the macOS 27 SDK, and ocerz returns it with the
        # second descriptor lost (fd[1] == 0). Wine's server_pipe() would
        # then hand wineserver bogus reply/wait fds and every client hangs
        # at init_first_thread. Without it Wine uses pipe() + FD_CLOEXEC.
        ac_cv_func_pipe2=no
    )

    lib=$(maw_dep_dylib 'libfreetype.*.dylib') || maw_die "x86_64 freetype missing: run ./build.sh deps"
    MAW_WINE_ARGS+=(--with-freetype
        "FREETYPE_CFLAGS=-I$MAW_DEPS_PREFIX/include/freetype2"
        "FREETYPE_LIBS=-L$MAW_DEPS_PREFIX/lib -lfreetype"
        "ac_cv_lib_soname_freetype=$lib")

    if maw_enabled MAW_WITH_GNUTLS; then
        lib=$(maw_dep_dylib 'libgnutls.*.dylib') || maw_die "x86_64 gnutls missing: run ./build.sh deps"
        MAW_WINE_ARGS+=(--with-gnutls "ac_cv_lib_soname_gnutls=$lib")
    else
        MAW_WINE_ARGS+=(--without-gnutls)
    fi

    if maw_enabled MAW_WITH_MOLTENVK; then
        lib="$MAW_DEPS_PREFIX/lib/libMoltenVK.dylib"
        [ -f "$lib" ] || maw_die "x86_64 MoltenVK missing: run ./build.sh deps"
        # Empty libvulkan answer: Wine falls through to MoltenVK and defines
        # SONAME_LIBVULKAN as the MoltenVK path (configure.ac, "vulkan").
        MAW_WINE_ARGS+=(--with-vulkan "ac_cv_lib_soname_vulkan=" "ac_cv_lib_soname_MoltenVK=$lib")
    else
        MAW_WINE_ARGS+=(--without-vulkan)
    fi
}

step_wine_build() {
    maw_log "Applying patches/wine to external/wine"
    maw_apply_patches wine "$MAW_WINE_SRC"
    _maw_wine_tools

    local dir="$MAW_BUILD_DIR/wine-x86_64" key build_key
    key=$(_maw_wine_key)
    build_key=$(_maw_wine_build_key)
    maw_log "Building Wine $(sed 's/^Wine version //' "$MAW_WINE_SRC/VERSION") for x86_64 macOS (i386+x86_64 PE)"
    if ! maw_stamp_done wine-configure "$key"; then
        _maw_wine_configure_args
        rm -rf "$dir"
        mkdir -p "$dir"
        (
            _maw_wine_path
            maw_x86_env
            # Let Wine pick its default flags (-g -O2) for every compiler.
            unset CFLAGS CXXFLAGS
            cd "$dir" || exit 1
            maw_run_logged wine-configure "$MAW_WINE_SRC/configure" "${MAW_WINE_ARGS[@]}" \
                "CC=$CC" "CXX=$CXX" "PKG_CONFIG=$PKG_CONFIG"
        ) || exit 1
        _maw_wine_check_configure "$dir"
        maw_stamp_set wine-configure "$key"
        maw_stamp_clear wine-build
    fi
    if ! maw_stamp_done wine-build "$build_key"; then
        (
            _maw_wine_path
            export MACOSX_DEPLOYMENT_TARGET="$MAW_X86_DEPLOYMENT_TARGET"
            cd "$dir" || exit 1
            maw_info "compiling (long: tens of minutes); progress: tail -f $MAW_LOG_DIR/wine-build.log"
            maw_run_logged wine-build make -j"$MAW_JOBS"
        ) || exit 1
        maw_check_arch "$dir/loader/wine" x86_64
        maw_stamp_set wine-build "$build_key"
    else
        maw_info "Wine: already built (MAW_FORCE=1 to rebuild)"
    fi
}

# Fails when configure silently dropped a library this build was asked for.
_maw_wine_check_configure() {
    local h="$1/include/config.h"
    ! grep -q '^#define HAVE_PIPE2 1' "$h" || maw_die "Wine configure enabled pipe2, which hangs under ocerz (see _maw_wine_configure_args)"
    grep -q '^#define SONAME_LIBFREETYPE "/' "$h" || maw_die "Wine configure did not pick up x86_64 freetype (see $MAW_LOG_DIR/wine-configure.log)"
    if maw_enabled MAW_WITH_GNUTLS; then
        grep -q '^#define SONAME_LIBGNUTLS "/' "$h" || maw_die "Wine configure did not pick up x86_64 gnutls (see $MAW_LOG_DIR/wine-configure.log)"
    fi
    if maw_enabled MAW_WITH_MOLTENVK; then
        grep -q '^#define SONAME_LIBVULKAN ".*libMoltenVK.dylib"' "$h" || maw_die "Wine configure did not pick up MoltenVK (see $MAW_LOG_DIR/wine-configure.log)"
    fi
}

step_wine_install() {
    local dir="$MAW_BUILD_DIR/wine-x86_64"
    [ -f "$MAW_STAMP_DIR/wine-build" ] || maw_die "Wine is not built yet: run ./build.sh wine-build"
    maw_log "Installing Wine into $MAW_WINE_PREFIX"
    mkdir -p "$MAW_PREFIX"
    [ -f "$MAW_MARKER" ] || printf 'Managed by macos-arm-wine (%s). Safe to delete with ./build.sh uninstall.\n' "$MAW_ROOT" >"$MAW_MARKER"
    # A clean tree, so files from an older Wine never linger.
    maw_safe_rm_prefix_dir "$MAW_WINE_PREFIX"
    (
        _maw_wine_path
        cd "$dir" || exit 1
        maw_run_logged wine-install make install
    ) || exit 1
    maw_check_arch "$MAW_WINE_PREFIX/bin/wine" x86_64
    [ -x "$MAW_WINE_PREFIX/bin/wineserver" ] || maw_die "wineserver missing after install"
}
