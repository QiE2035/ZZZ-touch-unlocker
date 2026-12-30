#!/usr/bin/env bash
# prefix-session.sh — deep module for one Proton/Wine prefix session.
#
# Responsible for: the /proc view of clients in one prefix, finding the game
# image inside it, cleaning the prefix, and printing status fields.
# Not responsible for: runtime/path resolution, launching the game, injecting
# the hook, or writing the mode file.
# Update when: the prefix process model (WINEPREFIX matching, wineserver
# completion, client discovery) changes.
#
# Interface:
#   session_clients WINEPREFIX
#   session_find_game WINEPREFIX TARGET_NAME
#   session_clean WINEPREFIX WINESERVER [DRY_RUN]
#   session_status WINEPREFIX TARGET_NAME
# Helpers shared with the launcher:
#   session_prefix_pids_by_comm WINEPREFIX NAME
#   session_player_log WINEPREFIX
#
# Environment: SESSION_QUIET=1 suppresses informational lines.

session_say() { [ "${SESSION_QUIET:-0}" = 1 ] || printf '%s\n' "$*"; }

session_join() { tr '\n' ' ' | sed 's/ *$//'; }

_session_pid_state() {
    local stat
    [ -r "/proc/$1/stat" ] || return 0
    read -r stat <"/proc/$1/stat" 2>/dev/null || return 0
    stat=${stat##*) }
    printf '%s' "${stat%% *}"
}

_session_pids_by_maps() {
    local needle=$1 file pid
    for file in /proc/[0-9]*/maps; do
        [ -r "$file" ] || continue
        grep -qF "$needle" "$file" 2>/dev/null || continue
        pid=${file#/proc/}
        printf '%s\n' "${pid%/maps}"
    done
}

_session_pids_by_comm() {
    local name=$1 file pid
    for file in /proc/[0-9]*/comm; do
        [ -r "$file" ] || continue
        [ "$(head -c 64 "$file" 2>/dev/null | tr -d '\n')" = "$name" ] || continue
        pid=${file#/proc/}
        printf '%s\n' "${pid%/comm}"
    done
}

session_clients() {
    local winprefix=$1 dir pid
    for dir in /proc/[0-9]*; do
        pid=${dir#/proc/}
        [ "$pid" = "$$" ] && continue
        [ "$pid" = "${BASHPID:-$$}" ] && continue
        # Only processes owned by us can be clients of our own prefix.
        [ -O "$dir" ] || continue
        [ -r "$dir/environ" ] || continue
        # Proton's CompatData sets WINEPREFIX to "<compat>/pfx/" (trailing
        # slash), while callers normally pass the same path without it.
        # Accept both spellings so clients are not missed.
        # Redirection lives inside the subshell so unreadable entries stay silent.
        ( tr '\0' '\n' <"$dir/environ" ) 2>/dev/null \
            | grep -qxF -e "WINEPREFIX=${winprefix%/}" -e "WINEPREFIX=${winprefix%/}/" || continue
        # Zombies still own /proc/<pid>/environ but no longer hold the server open.
        [ "$(_session_pid_state "$pid")" = "Z" ] && continue
        printf '%s\n' "$pid"
    done
}

session_find_game() {
    local winprefix=$1 target_name=$2 pid
    for pid in $(session_clients "$winprefix"); do
        grep -qF "$target_name" "/proc/$pid/maps" 2>/dev/null && printf '%s\n' "$pid"
    done
}

session_prefix_pids_by_comm() {
    local winprefix=$1 name=$2 pid comm
    for pid in $(session_clients "$winprefix"); do
        comm=$(head -c 64 "/proc/$pid/comm" 2>/dev/null | tr -d '\n')
        [ "$comm" = "$name" ] && printf '%s\n' "$pid"
    done
}

session_player_log() {
    local winprefix=$1 file
    file=$(compgen -G "$winprefix/drive_c/users/*/AppData/LocalLow/miHoYo/*/Player.log" 2>/dev/null | head -1)
    [ -n "$file" ] && printf '%s\n' "$file"
}

_session_wait_gone() {
    local winprefix=$1 timeout=$2 i
    for i in $(seq 1 "$timeout"); do
        [ -z "$(session_clients "$winprefix")" ] && return 0
        sleep 0.1
    done
    return 1
}

session_clean() {
    local winprefix=$1 wineserver=$2 dry=${3:-0}
    local pids remaining
    pids=$(session_clients "$winprefix" | session_join)
    if [ "$dry" = 1 ]; then
        session_say "would kill prefix clients: ${pids:-none}"
        session_say "would run: WINEPREFIX=$winprefix $wineserver -k"
        return 0
    fi
    # A prefix that was never initialized has nothing to clean and must not be
    # created just by asking wineserver to terminate.
    if [ ! -d "$winprefix" ] && [ -z "$pids" ]; then
        session_say "prefix clean"
        return 0
    fi
    if [ -n "$pids" ]; then
        session_say "killing prefix clients: $pids"
        kill $pids 2>/dev/null || true
        sleep 0.5
    fi
    if [ -x "$wineserver" ]; then
        session_say "wineserver -k"
        WINEPREFIX="$winprefix" "$wineserver" -k 2>/dev/null || true
    fi
    _session_wait_gone "$winprefix" 30 || {
        # Driver hosts (winedevice.exe) ignore SIGTERM and can outlive -k.
        remaining=$(session_clients "$winprefix" | session_join)
        session_say "escalating to SIGKILL: $remaining"
        kill -9 $remaining 2>/dev/null || true
        _session_wait_gone "$winprefix" 30 || true
    }
    remaining=$(session_clients "$winprefix" | session_join)
    if [ -n "$remaining" ]; then
        printf 'error: prefix still has clients: %s\n' "$remaining" >&2
        return 4
    fi
    session_say "prefix clean"
}

session_status() {
    local winprefix=$1 target_name=$2
    local game clients outside dev plog pid
    game=$(session_find_game "$winprefix" "$target_name" | session_join)
    printf '  running game pids: %s\n' "${game:-none}"

    clients=$(session_clients "$winprefix" | session_join)
    outside=""
    for pid in $(_session_pids_by_maps "$target_name"); do
        case " $clients " in *" $pid "*) continue ;; esac
        outside="$outside $pid"
    done
    outside=${outside# }
    [ -n "$outside" ] && printf '  same name elsewhere: %s (not a client of this prefix; left alone)\n' "$outside"

    printf '  prefix clients   : %s%s\n' "${clients:-none}" \
        "$([ -z "$clients" ] && echo ' (clean: game can start)')"
    dev=$(session_prefix_pids_by_comm "$winprefix" winedevice.exe | session_join)
    printf '  winedevice       : %s\n' "${dev:-none}"
    plog=$(session_player_log "$winprefix" 2>/dev/null || true)
    [ -n "$plog" ] && printf '  player.log       : %s\n' "$plog"
    return 0
}
