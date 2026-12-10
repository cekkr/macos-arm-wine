# shellcheck shell=bash
# Shared helpers for build.sh and the step scripts in src/steps/.
# Must stay compatible with macOS's /bin/bash 3.2: no associative arrays,
# no mapfile, no ${var,,}, and guard empty arrays under `set -u`.

maw_log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
maw_info() { printf '    %s\n' "$*"; }
maw_warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
maw_die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

maw_need_cmd() {
    command -v "$1" >/dev/null 2>&1 || maw_die "'$1' not found${2:+: $2}"
}

# True when the toggle variable named $1 is "1".
maw_enabled() { [ "${!1:-0}" = 1 ]; }

# maw_run_logged <log-name> <command> [args...]
# Runs a command with output going to $MAW_LOG_DIR/<log-name>.log. On failure
# prints the log's tail and exits. MAW_VERBOSE=1 streams the output too.
maw_run_logged() {
    local name=$1; shift
    local log="$MAW_LOG_DIR/$name.log"
    mkdir -p "$MAW_LOG_DIR"
    maw_info "[$name] $*"
    if [ "${MAW_VERBOSE:-0}" = 1 ]; then
        # build.sh sets pipefail, so the pipeline fails when the command does.
        if ! "$@" 2>&1 | tee -a "$log"; then
            maw_die "[$name] failed; full log: $log"
        fi
    else
        if ! "$@" >>"$log" 2>&1; then
            printf '\n--- last 40 lines of %s ---\n' "$log" >&2
            tail -n 40 "$log" >&2
            maw_die "[$name] failed; full log: $log"
        fi
    fi
}

# Stamps let a re-run skip finished work. MAW_FORCE=1 ignores them.
# An optional key (e.g. the Wine submodule commit) is stored in the stamp; a
# stamp written for another key does not count, so bumping a submodule
# rebuilds what depends on it.
maw_stamp_done() {
    [ "${MAW_FORCE:-0}" != 1 ] && [ -f "$MAW_STAMP_DIR/$1" ] &&
        [ "$(head -n 1 "$MAW_STAMP_DIR/$1")" = "key=${2:-}" ]
}
maw_stamp_set() { mkdir -p "$MAW_STAMP_DIR"; printf 'key=%s\n%s\n' "${2:-}" "$(date)" >"$MAW_STAMP_DIR/$1"; }
maw_stamp_clear() { rm -f "$MAW_STAMP_DIR/$1"; }

# Local fixes to a submodule are git patches in patches/<name>/*.patch,
# applied in name order to the submodule's working tree before it is built;
# nothing is committed inside external/*. A copy of each applied patch is kept
# in build/patches-applied/<name>, so a patch removed or edited since the last
# build is reversed first.
maw_patch_files() {
    local f
    for f in "$MAW_ROOT/patches/$1"/*.patch; do
        [ -f "$f" ] && printf '%s\n' "$f"
    done
    return 0
}

# A key for the patch set of <name>, for stamps: "none", or a hash of the
# patches' names and contents.
maw_patch_key() {
    local files f
    files=$(maw_patch_files "$1")
    [ -n "$files" ] || { echo none; return 0; }
    while IFS= read -r f; do
        basename "$f"
        cat "$f"
    done <<<"$files" | shasum -a 256 | cut -c1-16
}

# maw_apply_patches <name> <source dir>
maw_apply_patches() {
    local name=$1 src=$2 rec="$MAW_BUILD_DIR/patches-applied/$1" files f stale=0
    files=$(maw_patch_files "$name")
    mkdir -p "$rec"

    # Anything applied before that is not exactly in today's set: reverse every
    # recorded patch, newest first, then apply the current set from scratch.
    for f in "$rec"/*.patch; do
        [ -f "$f" ] || continue
        cmp -s "$f" "$MAW_ROOT/patches/$name/$(basename "$f")" || stale=1
    done
    if [ "$stale" = 1 ]; then
        local old=("$rec"/*.patch) i
        for ((i = ${#old[@]} - 1; i >= 0; i--)); do
            f=${old[$i]}
            [ -f "$f" ] || continue
            if git -C "$src" apply -R --check "$f" 2>/dev/null; then
                maw_info "reversing old patch $(basename "$f")"
                git -C "$src" apply -R "$f" || maw_die "could not reverse $f in $src"
            else
                maw_warn "old patch $(basename "$f") is not applied in $src; dropping its record"
            fi
            rm -f "$f"
        done
    fi

    [ -n "$files" ] || return 0
    while IFS= read -r f; do
        if git -C "$src" apply -R --check "$f" 2>/dev/null; then
            maw_info "patch $(basename "$f"): already applied"
        elif git -C "$src" apply --check "$f" 2>/dev/null; then
            maw_info "patch $(basename "$f"): applying"
            git -C "$src" apply "$f" || maw_die "could not apply $f to $src"
        else
            maw_die "patch $f does not apply to $src: refresh it for the current submodule commit (AGENTS.md, \"Patching the submodules\")"
        fi
        cp "$f" "$rec/"
    done <<<"$files"
}

maw_brew_prefix() { brew --prefix "$@"; }

# maw_brew_source <formula>: downloads (and checksum-verifies) the formula's
# source archive through Homebrew and prints its cached path.
maw_brew_source() {
    local formula=$1 path
    brew fetch --build-from-source --quiet "$formula" >/dev/null 2>&1 ||
        brew fetch --build-from-source "$formula" >&2 ||
        maw_die "brew could not fetch the source of $formula"
    path=$(brew --cache --build-from-source "$formula") || maw_die "brew --cache failed for $formula"
    [ -f "$path" ] || maw_die "source archive for $formula not found at $path"
    printf '%s\n' "$path"
}

# maw_extract <archive> <dest-dir>: fresh extraction with the top-level
# directory stripped, so <dest-dir> is the source root.
maw_extract() {
    local archive=$1 dest=$2
    rm -rf "$dest"
    mkdir -p "$dest"
    tar -xf "$archive" -C "$dest" --strip-components 1 || maw_die "could not unpack $archive"
}

# Exports the cross-compilation environment for x86_64 Mach-O code. Call in
# a subshell so it does not leak into native (arm64) builds.
maw_x86_env() {
    export CC="clang -arch x86_64"
    export CXX="clang++ -arch x86_64"
    export OBJC="clang -arch x86_64"
    export CFLAGS="-O2"
    export CXXFLAGS="-O2"
    export CPPFLAGS="-I$MAW_DEPS_PREFIX/include"
    export LDFLAGS="-L$MAW_DEPS_PREFIX/lib"
    export MACOSX_DEPLOYMENT_TARGET="$MAW_X86_DEPLOYMENT_TARGET"
    # Only our x86_64 deps: Homebrew's arm64 .pc files would link the wrong arch.
    export PKG_CONFIG_LIBDIR="$MAW_DEPS_PREFIX/lib/pkgconfig"
    unset PKG_CONFIG_PATH
    PKG_CONFIG=$(command -v pkg-config) || maw_die "pkg-config missing (brew install pkgconf)"
    export PKG_CONFIG
}

# maw_check_arch <file> <arch>: fails unless the Mach-O file contains <arch>.
maw_check_arch() {
    local archs
    archs=$(lipo -archs "$1" 2>/dev/null) || maw_die "$1 is not a Mach-O file"
    case " $archs " in
        *" $2 "*) ;;
        *) maw_die "$1 has architectures '$archs', expected $2" ;;
    esac
}

# The x86_64 dylib for a dependency, by glob, e.g. maw_dep_dylib 'libfreetype.*.dylib'.
maw_dep_dylib() {
    local f
    for f in "$MAW_DEPS_PREFIX"/lib/$1; do
        [ -f "$f" ] && [ ! -L "$f" ] && { printf '%s\n' "$f"; return 0; }
    done
    for f in "$MAW_DEPS_PREFIX"/lib/$1; do
        [ -e "$f" ] && { printf '%s\n' "$f"; return 0; }
    done
    return 1
}

# Refuses to delete a directory that this project did not create.
maw_safe_rm_prefix_dir() {
    local dir=$1
    [ -e "$dir" ] || return 0
    case "$dir" in
        "$MAW_PREFIX"/*) ;;
        *) maw_die "refusing to delete $dir: outside $MAW_PREFIX" ;;
    esac
    [ -f "$MAW_MARKER" ] || maw_die "refusing to delete $dir: $MAW_PREFIX has no $(basename "$MAW_MARKER") marker"
    rm -rf "$dir"
}

maw_profile_file() {
    case "${SHELL:-/bin/zsh}" in
        */bash) printf '%s\n' "$HOME/.bash_profile" ;;
        */zsh) printf '%s\n' "$HOME/.zprofile" ;;
        *) printf '\n' ;;
    esac
}
