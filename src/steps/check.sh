# shellcheck shell=bash
# Step "check": end-to-end test of the installed launchers. Creates a
# throwaway WoW64 prefix in $MAW_BUILD_DIR/check-prefix (never the user's),
# boots it, and runs 64-bit and 32-bit cmd.exe under ocerz, each with a
# timeout: a broken Wine/AArchX pairing usually hangs rather than fails.
# `wine --version` (integrate's smoke test) never contacts wineserver, so it
# cannot catch those hangs.

# _maw_with_timeout <seconds> <command> [args...]: status 124 on timeout.
# Stock macOS has no timeout(1).
_maw_with_timeout() {
    local secs=$1; shift
    "$@" &
    local pid=$! watchdog rc
    ( sleep "$secs"; kill -TERM "$pid" 2>/dev/null ) &
    watchdog=$!
    if wait "$pid"; then rc=0; else rc=$?; fi
    if kill -0 "$watchdog" 2>/dev/null; then
        kill "$watchdog" 2>/dev/null
        wait "$watchdog" 2>/dev/null || true
    else
        rc=124
    fi
    return "$rc"
}

step_check() {
    [ -x "$MAW_WRAPPER_BIN/wine" ] || maw_die "launchers missing: run ./build.sh integrate"
    local wp="$MAW_BUILD_DIR/check-prefix" log="$MAW_LOG_DIR/check.log" rc out
    maw_log "End-to-end check in a throwaway prefix ($wp)"
    mkdir -p "$MAW_LOG_DIR"
    : >"$log"
    rm -rf "$wp"
    (
        export WINEPREFIX="$wp"
        export WINEDLLOVERRIDES="mscoree,mshtml="   # no Mono/Gecko install prompts
        export WINEDEBUG=-all
        fail() {
            "$MAW_WRAPPER_BIN/wineserver" -k >/dev/null 2>&1 || true
            maw_die "$1 (log: $log)"
        }

        maw_info "wineboot -u (first run translates a lot of code; up to a few minutes)"
        if _maw_with_timeout 600 "$MAW_WRAPPER_BIN/wineboot" -u >>"$log" 2>&1; then rc=0; else rc=$?; fi
        [ "$rc" = 0 ] || fail "wineboot -u failed or timed out (status $rc)"

        out=$(_maw_with_timeout 180 "$MAW_WRAPPER_BIN/wine" cmd /c ver 2>>"$log" | tr -d '\r') || fail "64-bit cmd failed or timed out"
        printf '%s\n' "$out" >>"$log"
        case "$out" in *"Microsoft Windows"*) maw_info "64-bit: $(printf '%s' "$out" | grep -m1 'Microsoft Windows')" ;;
            *) fail "64-bit cmd printed no version" ;; esac

        out=$(_maw_with_timeout 180 "$MAW_WRAPPER_BIN/wine" 'C:\windows\syswow64\cmd.exe' /c echo wow64-ok 2>>"$log" | tr -d '\r') ||
            fail "32-bit (WoW64) cmd failed or timed out"
        printf '%s\n' "$out" >>"$log"
        case "$out" in *wow64-ok*) maw_info "32-bit: WoW64 cmd.exe ran" ;;
            *) fail "32-bit cmd printed nothing" ;; esac

        "$MAW_WRAPPER_BIN/wineserver" -k >/dev/null 2>&1 || true
    ) || exit 1
    rm -rf "$wp"
}
