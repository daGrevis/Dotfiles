#!/bin/sh

# Runs scheduled tasks while you are away: your scripts, or claude or codex in
# a container. README.md next to this script tells how to use it.
#
#     afk status         shows each task, and runs nothing
#     afk tick           starts each due task. The timer starts this every
#                        minute.
#     afk run <task>     runs one task now, and waits for it
#     afk stop <task>    stops the active run of a task
#
# The afk command of afk.nix starts this script. It sets PATH to the tools that
# the script needs, and AFK_IMAGE to the image of the agent modes. AFK_DIR
# gives a different root directory, for tests.
#
# This file has the shell mode, which runs prompt.sh of a task. agent.sh has
# the agent modes, claude and codex.

root=${AFK_DIR:-$HOME/afk}
now=$(date +%s)

. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/agent.sh"

usage() {
    sed -n '6,10s/^# \{0,1\}//p' "$0" >&2
    exit 1
}

# Succeeds when a run of the task is active. Each run holds the lock of its
# task, also in the agent modes.
running() {
    [ -f "$1/.afk/lock" ] && ! flock -n "$1/.afk/lock" true
}

# Runs prompt.sh of a task with its timeout, and logs the result. The arguments
# are the task directory and the text for the run line of the log. Each task
# has its own lock. Thus a task cannot start while its last run is active, but
# the other tasks can.
run_task() {
    dir=$1
    mkdir -p "$dir/.afk/runs"
    exec 9> "$dir/.afk/lock"
    if ! flock -n 9; then
        log "$dir" skip "running: the last run is active"
        return 1
    fi
    # A run that stopped before its end line, for example at a shutdown. The
    # last run or end line, because a tick during the run can write a skip line
    # after it.
    if [ "$(awk '$3 == "run" || $3 == "end" { last = $3 } END { print last }' "$dir/.afk/log" 2> /dev/null)" = run ]; then
        log "$dir" end interrupted
    fi

    start=$(date +%s)
    echo "$start" > "$dir/.afk/last-run"
    log "$dir" run "$2"
    out=$dir/.afk/runs/$(date -d "@$start" +%Y-%m-%dT%H-%M-%S).log
    # The full path of prompt.sh, so that pkill -f finds the run. The script
    # does not get the lock, because a process that it starts in the
    # background can live after the run, for example the alerter of notify.sh.
    (cd "$dir" && timeout --kill-after=10 "$(seconds "$(setting "$dir" timeout 10m)")" bash "$dir/prompt.sh") \
        < /dev/null > "$out" 2>&1 9>&-
    status=$?
    case $status in
        0) result=ok ;;
        124) result=timeout ;;
        *) result="failed: exit $status" ;;
    esac
    took=$(( $(date +%s) - start ))
    if [ "$took" -lt 60 ]; then
        took="${took}s"
    else
        took="$(( (took + 30) / 60 )) min"
    fi
    log "$dir" end "$result, $took"

    # A task that runs each minute must not fill the disk. The runs keep only
    # the output that is not empty, of the last 100 runs, and the log keeps
    # at least the last 1000 lines.
    [ -s "$out" ] || rm -f "$out"
    ls "$dir/.afk/runs" | sort -r | tail -n +101 | while read -r file; do
        rm -f "$dir/.afk/runs/$file"
    done
    if [ "$(wc -l < "$dir/.afk/log")" -gt 2000 ]; then
        tail -n 1000 "$dir/.afk/log" > "$dir/.afk/log.tmp" && mv "$dir/.afk/log.tmp" "$dir/.afk/log"
    fi
    [ "$status" = 0 ]
}

# Prints the state of a task, its schedule and the result of its last run. The
# second argument goes after the state.
task_status() {
    dir=$1
    name=$(basename "$dir")
    if ! enabled "$dir"; then
        echo "$name: disabled$2"
    elif running "$dir"; then
        echo "$name: running$2"
    elif since=$(due_since "$dir"); then
        echo "$name: due since $(clock "$since")$2"
    else
        echo "$name: not due$2"
    fi
    schedule=$(setting "$dir" schedule "")
    last=$(cat "$dir/.afk/last-run" 2> /dev/null)
    next=$(next_time "$schedule" "${last:-$now}")
    last_text=none
    [ -n "$last" ] && last_text=$(clock "$last")
    next_text=none
    [ -n "$next" ] && next_text=$(clock "$next")
    [ -n "$schedule" ] && [ -z "$next" ] && next_text="none, because the schedule is not valid or has no more times"
    echo "    schedule ${schedule:-none}, last run $last_text, next $next_text"
    end=$(awk '$3 == "end" { line = $0 } END { print line }' "$dir/.afk/log" 2> /dev/null)
    [ -n "$end" ] && echo "    last result: $(echo "$end" | cut -c 24-)"
}

# Prints the shell tasks, then the usage of each agent mode with its tasks.
status_command() {
    first=true
    modes=
    for dir in "$root"/*/; do
        dir=${dir%/}
        [ -f "$dir/prompt.md" ] || continue
        mode=$(setting "$dir" mode shell)
        case $mode in
            shell) ;;
            claude | codex)
                modes="$modes $mode"
                continue
                ;;
            *)
                $first || echo
                first=false
                echo "$(basename "$dir"): unknown mode $mode"
                continue
                ;;
        esac
        $first || echo
        first=false
        if [ ! -f "$dir/prompt.sh" ]; then
            echo "$(basename "$dir"): no prompt.sh"
            continue
        fi
        task_status "$dir"
    done
    for mode in claude codex; do
        case "$modes " in *" $mode "*) ;; *) continue ;; esac
        $first || echo
        first=false
        agent_status "$mode"
    done
}

# Starts each due shell task in the background, and does not wait for it.
# Thus a long run does not stop the ticks, and the other tasks run on time. For
# each agent mode with tasks, starts agent_tick in the background, which runs
# at most one task. The service of the timer lets the runs go on after the
# tick, see afk in home.nix.
tick_command() {
    [ -d "$root" ] || exit 0
    modes=
    for dir in "$root"/*/; do
        dir=${dir%/}
        [ -f "$dir/prompt.md" ] || continue
        mode=$(setting "$dir" mode shell)
        if [ "$mode" != shell ]; then
            modes="$modes $mode"
            continue
        fi
        [ -f "$dir/prompt.sh" ] && enabled "$dir" || continue
        since=$(due_since "$dir") || continue
        run_task "$dir" "due since $(clock "$since")" &
    done
    for mode in claude codex; do
        case "$modes " in *" $mode "*) agent_tick "$mode" & ;; esac
    done
}

run_command() {
    dir=$root/$1
    if [ ! -f "$dir/prompt.md" ]; then
        echo "no task $1: $dir/prompt.md does not exist" >&2
        exit 1
    fi
    mode=$(setting "$dir" mode shell)
    case $mode in
        shell)
            if [ ! -f "$dir/prompt.sh" ]; then
                echo "no script for task $1: $dir/prompt.sh does not exist" >&2
                exit 1
            fi
            run_task "$dir" "manual"
            status=$?
            cat "$out" 2> /dev/null
            exit "$status"
            ;;
        claude | codex) agent_run "$dir" ;;
        *)
            echo "task $1 has the unknown mode $mode" >&2
            exit 1
            ;;
    esac
}

# A shell run stops at once, with the result failed: exit 143. An agent run
# stops in some seconds, see run_agent.
stop_command() {
    dir=$root/$1
    if ! running "$dir"; then
        echo "no active run of task $1" >&2
        exit 1
    fi
    if [ "$(setting "$dir" mode shell)" = shell ]; then
        pkill -f "$dir/prompt.sh"
    else
        touch "$dir/.afk/stop"
    fi
}

case $1 in
    status) status_command ;;
    tick) tick_command ;;
    run) [ -n "$2" ] || usage; run_command "$2" ;;
    stop) [ -n "$2" ] || usage; stop_command "$2" ;;
    *) usage ;;
esac
