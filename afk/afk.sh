#!/bin/sh

# Runs scheduled tasks while you are away: the script prompt.sh of each task.
# A script can call sbox, which runs claude or codex in a container. README.md
# next to this script tells how to use it.
#
#     afk status         shows each task, and runs nothing
#     afk tick           starts each due task. The timer starts this every
#                        minute.
#     afk run <task>     runs one task now, and waits for it
#     afk stop <task>    stops the active run of a task
#
# The afk command of afk.nix starts this script. It sets PATH to the tools that
# the script needs. AFK_DIR gives a different root directory, for tests.

root=${AFK_DIR:-$HOME/afk}
now=$(date +%s)
brief_template=$(dirname "$0")/brief.md

# The time zone of the host, for the brief, for example Europe/Riga.
timezone=$(readlink -f /etc/localtime | sed 's|.*/zoneinfo/||')

. "$(dirname "$0")/lib.sh"

usage() {
    sed -n '7,11s/^# \{0,1\}//p' "$0" >&2
    exit 1
}

# Succeeds when a run of the task is active. Each run holds the lock of its
# task.
running() {
    [ -f "$1/.afk/lock" ] && ! flock -n "$1/.afk/lock" true
}

# Commits all changes of a task, except .afk, which changes at each tick. The
# commit is not signed and runs no hooks, because it is the tool and not you.
# The runner never amends, resets, rebases or pushes. Each run adds one commit
# for the edits of the user before it, for example an answer under
# "## Response", and one commit for the run.
commit() {
    git -C "$1" add -A -- . ':(exclude).afk' > /dev/null 2>&1
    git -C "$1" -c user.name=afk -c user.email=afk@localhost -c commit.gpgsign=false \
        commit -q --no-verify -m "$2" > /dev/null 2>&1
}

# Writes the brief of a run to .afk/brief.md: brief.md next to this script,
# with each {{name}} in it replaced by the value of name. A script gives it to
# sbox with --system. The arguments are the task directory and the files that
# the user changed since the last run.
write_brief() {
    _last=$(awk '$3 == "end" { line = $0 } END { print line }' "$1/.afk/log" 2> /dev/null)
    if [ -n "$_last" ]; then
        _last="The last run ended at $(echo "$_last" | awk '{ print $1 " " $2 }') with the result: $(echo "$_last" | cut -c 24-)."
    else
        _last="This is the first run of the task."
    fi
    _next=$(next_time "$(setting "$1" schedule "")" "$(date +%s)")
    _next=${_next:+$(clock "$_next")}
    _next="The next scheduled run is at ${_next:-an unknown time}. It can start later, when the usage limits allow it."
    # The runs that the task owes after this one, see catch-up in README.md.
    _owed=$(( $(owed "$1" | wc -l) - 1 ))
    [ "$_owed" -gt 0 ] && _next="The task missed runs, and $_owed more can follow directly after this run, when the usage limits allow it."
    # Each run reads all of notes.md, so it must not grow with each run. The
    # git history keeps the old text.
    _limit=1500
    _words=$(cat "$1/notes.md" 2> /dev/null | wc -w)
    _notes="notes.md has $_words words, and the limit is $_limit."
    [ "$_words" -gt "$_limit" ] && _notes="$_notes Make it shorter before other work, as rules 4 and 5 say."
    if [ -n "$2" ]; then
        _edits="Since the last run, the user changed these files: $2."
    else
        _edits="Since the last run, the user changed no files."
    fi
    # The values go to awk in the environment, because awk -v changes each
    # backslash in a value.
    task=$(basename "$1") \
        now=$(date '+%A %Y-%m-%d %H:%M') \
        timezone=$timezone \
        last=$_last \
        next=$_next \
        edits=$_edits \
        notes=$_notes \
        dir=$1 \
        limit=$_limit \
        awk '{
            line = $0
            out = ""
            while (match(line, /\{\{[a-z_]+\}\}/)) {
                out = out substr(line, 1, RSTART - 1) ENVIRON[substr(line, RSTART + 2, RLENGTH - 4)]
                line = substr(line, RSTART + RLENGTH)
            }
            print out line
        }' "$brief_template" > "$1/.afk/brief.md"
}

# Runs prompt.sh of a task with its timeout, and logs the result. The arguments
# are the task directory, the text for the run line of the log, and the epoch
# when the task became due, or nothing when it is not due. Each task has its
# own lock. Thus a task cannot start while its last run is active, but the
# other tasks can.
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
    # after it. Its changes get their own commit, so that the brief does not
    # tell them as edits of the user.
    _last=$(awk '$3 == "run" || $3 == "end" { last = $3; time = $1 " " $2 } END { print last " " time }' "$dir/.afk/log" 2> /dev/null)
    if [ "${_last%% *}" = run ]; then
        log "$dir" end interrupted
        [ -d "$dir/.git" ] && commit "$dir" "Run ${_last#* }: interrupted"
    fi

    start=$(date +%s)
    previous=$(cat "$dir/.afk/last-run" 2> /dev/null)
    # With catch-up, last-run is the time of the schedule that the run is for,
    # so that the later times stay owed. The runner writes it after the run, so
    # that a run that stops at a shutdown also stays owed.
    catch_up=$(catch_up "$dir")
    [ "$catch_up" -gt 0 ] || echo "$start" > "$dir/.afk/last-run"
    # Each task is a git repository, so that the history keeps each edit of the
    # user and each change of a run. The first run makes it. The exclude keeps
    # .afk out of git status and out of the commits of the user.
    if [ ! -d "$dir/.git" ]; then
        git -C "$dir" init -q > /dev/null 2>&1 &&
            mkdir -p "$dir/.git/info" && echo /.afk/ >> "$dir/.git/info/exclude"
    fi
    # The run can remove the answers in notes.md after it reads them, so the
    # history must have them first. The brief names the files of all commits
    # after the last commit of a run, so that the run finds the new answers.
    # A run that changes no files makes no commit, for example a skip or a run
    # with no agent. Thus its edits go to the brief of the next run again.
    edits=
    if [ -d "$dir/.git" ]; then
        commit "$dir" "Edits before run $(clock "$start")"
        base=$(git -C "$dir" log -1 --format=%H --grep='^Run [0-9]' 2> /dev/null)
        edits=$(git -C "$dir" -c core.quotePath=false log --name-only --format= ${base:+"$base.."} 2> /dev/null |
            sort -u | awk 'NF { printf "%s%s", sep, $0; sep = ", " }')
    fi
    write_brief "$dir" "$edits"
    lines=$(cat "$dir/.afk/log" 2> /dev/null | wc -l)
    log "$dir" run "$2"
    out=$dir/.afk/runs/$(date -d "@$start" +%Y-%m-%dT%H-%M-%S).log
    # The full path of prompt.sh, so that stop_command finds the run. The
    # script does not get the lock, because a process that it starts in the
    # background can live after the run, for example the alerter of notify.sh.
    (cd "$dir" && timeout --kill-after=10 "$(seconds "$(setting "$dir" timeout 10m)")" bash "$dir/prompt.sh") \
        < /dev/null > "$out" 2>&1 9>&-
    status=$?
    took=$(( $(date +%s) - start ))
    case $status in
        0) result=ok ;;
        75) result=skip ;;
        124) result=timeout ;;
        *) result="failed: exit $status" ;;
    esac
    if [ "$status" = 75 ]; then
        # The script could not do its work now, for example because the gate
        # of sbox is closed. The run does not count, and the task tries again
        # in 5 minutes. The log keeps a skip line in place of the run line,
        # with the last line of the output as the reason. A run of a minute or
        # more did a part of its work, for example before the watchdog of sbox
        # stopped it. Thus the log keeps its run line, and gets an end line.
        if [ -n "$previous" ]; then
            echo "$previous" > "$dir/.afk/last-run"
        else
            rm -f "$dir/.afk/last-run"
        fi
        echo $(( $(date +%s) + 300 )) > "$dir/.afk/next-try"
        reason=$(tail -n 1 "$out")
        if [ "$took" -lt 60 ]; then
            sed -i "$(( lines + 1 ))d" "$dir/.afk/log"
            log "$dir" skip "${reason:-exit 75}"
        else
            result="stopped: ${reason:-exit 75}"
            log "$dir" end "$result"
        fi
    else
        [ "$catch_up" -gt 0 ] && echo "${3:-$start}" > "$dir/.afk/last-run"
        if [ "$took" -lt 60 ]; then
            took="${took}s"
        else
            took="$(( (took + 30) / 60 )) min"
        fi
        result="$result, $took"
        log "$dir" end "$result"
    fi
    [ -d "$dir/.git" ] && commit "$dir" "Run $(clock "$start"): $result"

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
    return "$status"
}

# Prints the state of a task, its schedule, the result of its last run and its
# findings.
task_status() {
    dir=$1
    name=$(basename "$dir")
    next_try=$(cat "$dir/.afk/next-try" 2> /dev/null || echo 0)
    if ! enabled "$dir"; then
        echo "$name: disabled"
    elif running "$dir"; then
        echo "$name: running"
    elif since=$(due_since "$dir"); then
        if [ "$next_try" -gt "$now" ]; then
            echo "$name: due since $(clock "$since"), next try at $(clock "$next_try")"
        else
            echo "$name: due since $(clock "$since")"
        fi
    else
        echo "$name: not due"
    fi
    schedule=$(setting "$dir" schedule "")
    last=$(cat "$dir/.afk/last-run" 2> /dev/null)
    last_text=none
    [ -n "$last" ] && last_text=$(clock "$last")
    catch_up=$(catch_up "$dir")
    if [ "$catch_up" -gt 0 ]; then
        # last-run is a time of the schedule here, so the log has the time of
        # the run, and next is the first time that is not owed.
        last=$now
        last_text=$(awk '$3 == "run" { time = $1 " " $2 } END { print time }' "$dir/.afk/log" 2> /dev/null)
        last_text=${last_text:-none}
    fi
    next=$(next_time "$schedule" "${last:-$now}")
    next_text=none
    [ -n "$next" ] && next_text=$(clock "$next")
    [ -n "$schedule" ] && [ -z "$next" ] && next_text="none, because the schedule is not valid or has no more times"
    echo "    schedule ${schedule:-none}, last run $last_text, next $next_text"
    if [ "$catch_up" -gt 0 ]; then
        echo "    catch-up $catch_up, owed runs $(owed "$dir" | wc -l)"
    elif [ "$(setting "$dir" catch-up 0)" != 0 ]; then
        echo "    catch-up is off, because its value is not a number"
    fi
    end=$(awk '$3 == "end" { line = $0 } END { print line }' "$dir/.afk/log" 2> /dev/null)
    [ -n "$end" ] && echo "    last result: $(echo "$end" | cut -c 24-)"
    if [ -f "$dir/output/INDEX.md" ]; then
        echo "    findings: $(grep -c -w open "$dir/output/INDEX.md") open, $(grep -c -w updated "$dir/output/INDEX.md") updated"
    fi
}

status_command() {
    first=true
    for dir in "$root"/*/; do
        dir=${dir%/}
        [ -f "$dir/prompt.md" ] || continue
        $first || echo
        first=false
        if [ ! -f "$dir/prompt.sh" ]; then
            echo "$(basename "$dir"): no prompt.sh"
            continue
        fi
        task_status "$dir"
    done
}

# Starts each due task in the background, and does not wait for it. Thus a
# long run does not stop the ticks, and the other tasks run on time. The
# service of the timer lets the runs go on after the tick, see afk in home.nix.
tick_command() {
    [ -d "$root" ] || exit 0
    for dir in "$root"/*/; do
        dir=${dir%/}
        [ -f "$dir/prompt.md" ] && [ -f "$dir/prompt.sh" ] && enabled "$dir" || continue
        [ "$now" -lt "$(cat "$dir/.afk/next-try" 2> /dev/null || echo 0)" ] && continue
        # An active run with catch-up is still due until its end.
        [ "$(catch_up "$dir")" -gt 0 ] && running "$dir" && continue
        since=$(due_since "$dir") || continue
        run_task "$dir" "due since $(clock "$since")" "$since" &
    done
}

run_command() {
    dir=$root/$1
    if [ ! -f "$dir/prompt.md" ]; then
        echo "no task $1: $dir/prompt.md does not exist" >&2
        exit 1
    fi
    if [ ! -f "$dir/prompt.sh" ]; then
        echo "no script for task $1: $dir/prompt.sh does not exist" >&2
        exit 1
    fi
    run_task "$dir" "manual" "$(due_since "$dir")"
    status=$?
    cat "$out" 2> /dev/null
    exit "$status"
}

# The run is a process group, because timeout makes one: timeout, prompt.sh,
# and each sbox and docker of the script. A SIGTERM to the group stops all of
# them, and each sbox then stops its container. The result is then
# failed: exit 143.
stop_command() {
    dir=$root/$1
    if ! running "$dir"; then
        echo "no active run of task $1" >&2
        exit 1
    fi
    group=$(ps -A -o pgid= -o args= | awk -v script="$dir/prompt.sh" 'index($0, script) { print $1; exit }')
    if [ -z "$group" ]; then
        echo "no process of task $1" >&2
        exit 1
    fi
    kill -TERM -- "-$group"
}

case $1 in
    status) status_command ;;
    tick) tick_command ;;
    run) [ -n "$2" ] || usage; run_command "$2" ;;
    stop) [ -n "$2" ] || usage; stop_command "$2" ;;
    *) usage ;;
esac
