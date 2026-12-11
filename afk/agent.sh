# The agent modes of afk.sh, claude and codex: the agent does the work of a
# task in a container, while the usage limits of its subscription allow it.
# See "Agents" in README.md next to this script.
#
# afk.sh sources this file after lib.sh. Set mode to claude or codex before you
# call a function of this file. The afk command of afk.nix sets AFK_IMAGE to
# the image of afk-image.nix.

darwin=false
[ "$(uname)" = Darwin ] && darwin=true
usage_script=$(dirname "$0")/../sh/sh/claude-usage.sh
brief_template=$(dirname "$0")/brief.md
tab=$(printf '\t')
unlimited=false

# The time zone of the host, for the container, for example Europe/Riga.
timezone=$(readlink -f /etc/localtime | sed 's|.*/zoneinfo/||')

# {{{ Prompt

# Prints a prompt.md after its frontmatter.
body() {
    awk 'NR == 1 && $0 == "---" { skip = 1; next } skip && $0 == "---" { skip = 0; next } !skip { print }' "$1"
}

# }}}

# {{{ Git

# Commits all changes of a task. The commit is not signed and runs no hooks,
# because it is the tool and not you. The runner never amends, resets, rebases
# or pushes. Each run adds one commit for the edits of the user before it, for
# example an answer under "## Response", and one commit for the run.
commit() {
    git -C "$1" add -A > /dev/null 2>&1
    git -C "$1" -c user.name=afk -c user.email=afk@localhost -c commit.gpgsign=false \
        commit -q --no-verify -m "$2" > /dev/null 2>&1
}

# A VM shutdown can cut off a run before it writes its end line. Then the next
# tick of the mode writes it and commits what the run left behind. Call only
# with the lock of the mode.
recover() {
    for _dir in "$root"/*/; do
        _dir=${_dir%/}
        [ -f "$_dir/prompt.md" ] && [ -f "$_dir/.afk/log" ] && [ "$(setting "$_dir" mode shell)" = "$mode" ] || continue
        _last=$(tail -n 1 "$_dir/.afk/log")
        [ "$(echo "$_last" | awk '{ print $3 }')" = run ] || continue
        log "$_dir" end interrupted
        commit "$_dir" "Run $(echo "$_last" | awk '{ print $1 " " $2 }'): interrupted"
    done
}

# }}}

# {{{ Usage

# Prints the credentials of the agent, as JSON. On macOS, Claude Code keeps
# them in the Keychain, and not in a file.
read_credentials() {
    case $mode in
        claude)
            if $darwin; then
                security find-generic-password -s "Claude Code-credentials" -w 2> /dev/null
            else
                cat "$HOME/.claude/.credentials.json" 2> /dev/null
            fi
            ;;
        codex) cat "$HOME/.codex/auth.json" 2> /dev/null ;;
    esac
}

# Prints where read_credentials reads, for the messages.
credentials() {
    case $mode in
        claude)
            if $darwin; then
                echo "the Keychain item Claude Code-credentials"
            else
                echo "$HOME/.claude/.credentials.json"
            fi
            ;;
        codex) echo "$HOME/.codex/auth.json" ;;
    esac
}

# Prints the access token in the credentials.
access_token() {
    case $mode in
        claude) read_credentials | jq -r '.claudeAiOauth.accessToken // empty' 2> /dev/null ;;
        codex) read_credentials | jq -r '.tokens.access_token // empty' 2> /dev/null ;;
    esac
}

# Prints the seconds until the access token in the credentials expires. The
# access token of codex is a JWT, and its exp claim is the expiry.
token_left() {
    case $mode in
        claude)
            _expires=$(read_credentials | jq -r '.claudeAiOauth.expiresAt // 0' 2> /dev/null)
            _expires=$(( ${_expires:-0} / 1000 ))
            ;;
        codex)
            _expires=$(access_token | jq -R -r '
                split(".")[1] // "" | gsub("-"; "+") | gsub("_"; "/") |
                    . as $part | $part + ("===" | .[0:((4 - ($part | length) % 4) % 4)]) |
                    @base64d | fromjson | .exp // 0' 2> /dev/null)
            ;;
    esac
    echo $(( ${_expires:-0} - $(date +%s) ))
}

# Succeeds when the access token in the credentials expired, or expires in
# the next minute.
token_expired() {
    [ "$(token_left)" -le 60 ]
}

# Succeeds when the access token stays valid for a full run of a task, with 5
# minutes to spare, because the container cannot refresh it. A new access token
# of claude lives 8 hours, and of codex 10 days. Else prints the reason, for
# log.
token_lasts() {
    _left=$(token_left)
    _needs=$(( $(seconds "$(setting "$1" timeout 20m)") + 300 ))
    [ "$_left" -ge "$_needs" ] && return 0
    echo "token expiry: $(( _left / 60 )) min left, the run needs $(( _needs / 60 ))"
    return 1
}

# The agent refreshes the access token only when it runs, so after a long time
# with no run the token in the credentials is expired. A small run of the agent
# on the host makes it refresh. The run costs few tokens, but it can start a 5h
# window. codex refreshes at its start when its last refresh is 8 days old.
#
# The script does not refresh the token itself with the refresh token, because
# the agent also refreshes it. Each refresh can make the other refresh token
# invalid, and then the user must log in again.
#
# claude auth status does not refresh the token, because its JSON output reads
# only the local state. A token of claude setup-token does not help either: it
# has only the user:inference scope, and the usage endpoint needs user:profile.
#
# claude -p runs the hooks of the user, which write to tmux and send desktop
# notifications. --bare also skips them, but it refuses OAuth.
refresh_token() {
    token_expired || return 0
    (
        cd "$root" || exit
        case $mode in
            claude)
                env -u CLAUDE_CODE_EFFORT_LEVEL claude -p --model haiku --no-session-persistence \
                    --settings '{"disableAllHooks": true}' 'Reply with OK.'
                ;;
            codex)
                codex exec --ephemeral --skip-git-repo-check --sandbox read-only \
                    -c 'model_reasoning_effort="low"' 'Reply with OK.'
                ;;
        esac
    ) < /dev/null > /dev/null 2>&1
    if ! token_expired; then
        echo "a $mode run refreshed the token"
        return 0
    fi
    echo "the token in $(credentials) is expired, and a $mode run did not refresh it" >&2
    return 1
}

# Prints the usage of the subscription of the agent: unlimited, or 4 numbers.
# The numbers are the free shares of the 5h window and of the week and the
# elapsed share of the week, from 0 to 1, and the epoch when the 5h window
# resets. With no active window, a run starts one, so the reset is 5 hours from
# now. Prints nothing when the usage is unknown.
#
# An account with no 5h window and no week window, for example an Enterprise
# account that pays for its usage, has no limits.
usage_numbers() {
    case $mode in
        claude)
            "$usage_script" --raw | jq -r --argjson now "$(date +%s)" '
                def epoch: sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601;
                if .five_hour == null and .seven_day == null then "unlimited"
                elif .seven_day.utilization == null or .seven_day.resets_at == null then empty
                else (.five_hour.resets_at | if . == null then 0 else epoch end) as $reset |
                    "\(1 - (.five_hour.utilization // 0) / 100) \(1 - .seven_day.utilization / 100) \(1 - ((.seven_day.resets_at | epoch) - $now) / 604800) \(if $reset > $now then $reset else $now + 18000 end)"
                end' 2> /dev/null
            ;;
        codex)
            # The endpoint of the status line of codex. It gives the windows
            # with their lengths, and a window of less than a day is the 5h
            # window. A workspace with unlimited credits, for example a
            # Business plan, gives no rate_limit.
            _credentials=$(read_credentials)
            curl -sf --max-time 10 \
                -H "Authorization: Bearer $(printf '%s' "$_credentials" | jq -r '.tokens.access_token // empty')" \
                -H "ChatGPT-Account-Id: $(printf '%s' "$_credentials" | jq -r '.tokens.account_id // empty')" \
                -H "User-Agent: codex_cli_rs" \
                https://chatgpt.com/backend-api/wham/usage |
                jq -r --argjson now "$(date +%s)" '
                    if .rate_limit == null and .credits.unlimited == true then "unlimited"
                    elif (.rate_limit | type) != "object" then empty
                    else [.rate_limit.primary_window, .rate_limit.secondary_window | select(. != null)] |
                        (map(select(.limit_window_seconds < 86400)) | first) as $five |
                        (map(select(.limit_window_seconds >= 86400)) | first) as $week |
                        if length == 0 then "unlimited"
                        elif $week == null then empty
                        else "\(1 - ($five.used_percent // 0) / 100) \(1 - $week.used_percent / 100) \(1 - $week.reset_after_seconds / $week.limit_window_seconds) \(if $five then $now + $five.reset_after_seconds else $now + 18000 end)"
                        end
                    end' 2> /dev/null
            ;;
    esac
}

# Reads the usage into free_5h, free_week, week_elapsed and reset_5h, or sets
# unlimited, see usage_numbers. Fails when the usage is unknown. Then each task
# runs when it is due, and only the timeout stops a run.
read_usage() {
    unlimited=false
    _numbers=$(usage_numbers)
    [ -n "$_numbers" ] || return 1
    if [ "$_numbers" = unlimited ]; then
        unlimited=true
        return 0
    fi
    # shellcheck disable=SC2086
    set -- $_numbers
    free_5h=$1
    free_week=$2
    week_elapsed=$3
    reset_5h=$4
}

# Prints the reserve of a task: the highest value of its reserve curve from now
# until the 5h window resets. A curve with no valid entry gives 1, so that no
# task runs. Call after read_usage.
#
# The highest value until the reset, because the user can come at any time
# before the reset, and after the reset the user gets a full window.
#
# The default curve comes from the prompts in ~/.claude/history.jsonl from
# 2026-02-28 to 2026-10-30. The chance of a prompt in the next 5 hours was at
# most 5% from 01:00 to 04:00, 24% to 27% from 08:00 to 14:00, and 32% to 44%
# from 15:00 to 21:00. On weekends, it was 50% from 08:00 to 13:00.
reserve() {
    awk -v curve="$(setting "$1" reserve "01:00=0 09:00=0.5 15:00=0.8 23:00=0.5")" \
        -v now="$(date +%s)" -v reset="${reset_5h:-0}" '
        BEGIN {
            n = split(curve, entry, " ")
            for (i = 1; i <= n; i++) {
                if (entry[i] !~ /^[0-9][0-9]?:[0-9][0-9]=[0-9.]+$/) continue
                split(entry[i], part, /[:=]/)
                count++
                minute[count] = part[1] * 60 + part[2]
                value[count] = part[3] + 0
            }
            if (!count) { print 1; exit }
            # The value now is the value of the last entry at or before the time
            # of day, else of the last entry of the day before.
            today = strftime("%H", now) * 60 + strftime("%M", now)
            at = -1
            latest = -1
            for (i = 1; i <= count; i++) {
                if (minute[i] <= today && minute[i] > at) { at = minute[i]; result = value[i] }
                if (minute[i] > latest) { latest = minute[i]; last = value[i] }
            }
            if (at < 0) result = last
            # Each entry that starts after now and before the reset.
            for (i = 1; i <= count; i++) {
                start = now - now % 60 + (minute[i] - today + 1440) % 1440 * 60
                if (start > now && start < reset && value[i] > result) result = value[i]
            }
            print result
        }'
}

# Applies the gate to a task: the checks before a run. Prints the text for the
# log, and fails when the gate is closed. The text of a closed gate starts with
# the reason and a colon, for log.
#
# The gate does not check if the user works in the agent now. The reserve, the
# week floor and the watchdog protect the share of the user.
#
# The free part of a 5h window goes away when the window resets, but each run
# also uses the week. The pace keeps the used share of the week at or under a
# straight line from 0% at the start of the week to 100% at the reset. Thus the
# tasks spread their usage over the week, and a night cannot take the week.
gate() {
    token_lasts "$1" || return 1
    if $unlimited; then
        echo "no usage limits"
        return 0
    fi
    # The gate needs 10% more than the reserve, so that the watchdog does not
    # stop a new run at its first check.
    awk -v free_5h="$free_5h" -v free_week="$free_week" -v elapsed="$week_elapsed" \
        -v reserve="$(reserve "$1")" \
        -v pace="$(setting "$1" max_week_pace 1.0)" \
        -v min_week="$(setting "$1" min_free_week 0.3)" '
        function percent(share) { return sprintf("%.0f%%", share * 100) }
        BEGIN {
            used = 1 - free_week
            if (free_5h < reserve + 0.1) { print "5h limit: " percent(free_5h) " free, needs " percent(reserve + 0.1) ", reserve " percent(reserve); exit 1 }
            if (free_week < min_week) { print "week floor: " percent(free_week) " free, needs " percent(min_week); exit 1 }
            if (used > pace * elapsed) { print "week pace: " percent(used) " used, pace " percent(pace * elapsed); exit 1 }
            print "5h " percent(free_5h) " free, reserve " percent(reserve) ", week " percent(free_week) " free, week used " percent(used) " of pace " percent(pace * elapsed)
        }'
}

# Applies the checks during a run: the free share of the 5h window must stay
# at or above the reserve, which changes with the time, and the week must stay
# at or above its floor. Prints the reason, and succeeds when the watchdog must
# stop the run. With a reserve of 0, a run can reach the hard limit of the 5h
# window, and its result is then limit.
watchdog() {
    $unlimited && return 1
    awk -v free_5h="$free_5h" -v free_week="$free_week" \
        -v reserve="$(reserve "$1")" \
        -v min_week="$(setting "$1" min_free_week 0.3)" '
        function percent(share) { return sprintf("%.0f%%", share * 100) }
        BEGIN {
            if (free_5h < reserve) { print "watchdog: 5h " percent(free_5h) " free, reserve " percent(reserve); exit 0 }
            if (free_week < min_week) { print "watchdog: week " percent(free_week) " free"; exit 0 }
            exit 1
        }'
}

# }}}

# {{{ Run

# Holds the lock of the mode until the script ends, so that two runs of a mode
# never overlap. Fails when another run of the mode holds it. The runs of
# claude and codex can overlap, because each one uses its own subscription.
lock() {
    mkdir -p "$root/.afk"
    exec 8> "$root/.afk/$mode.lock"
    flock -n 8
}

# Loads the image into Docker, and prints the output of docker load.
#
# On macOS, AFK_IMAGE is the derivation of the stream script, because the
# script is a Linux program. A Nix container in Docker builds the script from
# the derivation. Thus the Mac needs no Linux builder. The container gets the
# closure of the derivation, and it gets the outputs from the binary cache, or
# builds them. The volume afk-build-<tag> keeps its Nix store between the
# builds. After each build, the garbage collection keeps only the outputs that
# the last derivation needs.
#
# The tag of the Nix image is in the name of the volume, because Docker fills
# a volume from the image only when the volume is empty. The tools of the
# image, for example /bin/sh, link into its Nix store, so a new tag needs a
# new volume. The build removes the volumes of the older tags.
#
# A second container runs the script and sends the stream to the Docker API, so
# that the stream stays in the VM of Docker Desktop. A stream out of the VM and
# back in stopped the network of the VM. Only this container gets the Docker
# socket, and not the build.
docker_load() {
    case $AFK_IMAGE in
        *.drv) ;;
        *)
            "$AFK_IMAGE" | docker load
            return
            ;;
    esac
    _nix_image=nixos/nix:2.36.0
    _build_volume=afk-build-${_nix_image##*:}
    # shellcheck disable=SC2046
    nix-store --export $(nix-store --query --requisites "$AFK_IMAGE") |
        docker run --rm --interactive --volume "$_build_volume:/nix" "$_nix_image" sh -c '
            nix-store --import > /dev/null &&
                ln -sfn "$1" /nix/var/nix/gcroots/afk.drv &&
                nix-store --realise --add-root /nix/var/nix/gcroots/afk "$1" > /dev/null &&
                { nix-collect-garbage --option keep-outputs true > /dev/null 2>&1 || true; }' sh "$AFK_IMAGE" ||
        return 1
    docker volume ls -q --filter name=afk-build | grep -v -x "$_build_volume" |
        xargs -r docker volume rm > /dev/null 2>&1
    docker run --rm --volume "$_build_volume:/nix:ro" --volume /var/run/docker.sock:/var/run/docker.sock "$_nix_image" sh -c '
        /nix/var/nix/gcroots/afk |
            curl -sS --unix-socket /var/run/docker.sock -X POST -H "Content-Type: application/x-tar" -T - http://localhost/images/load' |
        jq -r '(.error // .message) as $error | if $error then ("\($error)\n" | stderr | empty) else .stream // empty end'
}

# Loads the image into Docker when Docker does not have this build of it, then
# removes the older builds and their Nix volumes. Sets tag and volume. The load
# takes approximately 1 minute, at the first run after a rebuild. On macOS, the
# build in docker_load takes some minutes more.
#
# The tag is the hash of the store path of the image, or on macOS of its
# derivation, so that each build has its own tag. Each build also has its own
# Nix volume, because Docker fills a volume from the image only when the volume
# is empty.
load_image() {
    tag=$(basename "$AFK_IMAGE" | cut -d - -f 1)
    volume=afk-nix-$tag
    docker image inspect "afk:$tag" > /dev/null 2>&1 && return 0
    echo "loading the image afk:$tag"
    _loaded=$(docker_load | sed -n 's/^Loaded image: //p')
    [ -n "$_loaded" ] && docker tag "$_loaded" "afk:$tag" || return 1
    docker images afk --format '{{.Tag}}' | grep -v -x -e "$tag" -e latest |
        sed 's/^/afk:/' | xargs -r docker rmi > /dev/null 2>&1
    docker volume ls -q --filter name=afk-nix- | grep -v -x "$volume" |
        xargs -r docker volume rm > /dev/null 2>&1
    return 0
}

# Prints the brief for a run of a task, for the system prompt of the agent:
# brief.md next to this script, with each {{name}} in it replaced by the value
# of name.
brief() {
    _last=$(awk '$3 == "end" { line = $0 } END { print line }' "$1/.afk/log" 2> /dev/null)
    if [ -n "$_last" ]; then
        _last="The last run ended at $(echo "$_last" | awk '{ print $1 " " $2 }') with the result: $(echo "$_last" | cut -c 24-)."
    else
        _last="This is the first run of the task."
    fi
    _next=$(next_time "$(setting "$1" schedule "")" "$(date +%s)")
    _next=${_next:+$(clock "$_next")}
    if $unlimited; then
        _usage="The account has no 5h or week limits."
    elif [ -n "$free_5h" ]; then
        _usage=$(awk -v a="$free_5h" -v b="$free_week" 'BEGIN { printf "At the start, %.0f%% of the 5h window and %.0f%% of the week are free.", a * 100, b * 100 }')
    else
        _usage="The usage at the start is not known."
    fi
    _reserve=$(awk -v a="$(reserve "$1")" 'BEGIN { printf "%.0f%%", a * 100 }')
    _min_week=$(awk -v a="$(setting "$1" min_free_week 0.3)" 'BEGIN { printf "%.0f%%", a * 100 }')
    _mounts=$(setting "$1" mounts "")
    # Each run reads all of notes.md, so it must not grow with each run. The
    # git history keeps the old text.
    _limit=1500
    _words=$(cat "$1/notes.md" 2> /dev/null | wc -w)
    _notes="notes.md has $_words words, and the limit is $_limit."
    [ "$_words" -gt "$_limit" ] && _notes="$_notes Make it shorter before other work, as rules 4 and 5 say."
    if [ -n "$edits" ]; then
        _edits="Since the last run, the user changed these files: $edits."
    else
        _edits="Since the last run, the user changed no files."
    fi
    # The values go to awk in the environment, because awk -v changes each
    # backslash in a value.
    task=$(basename "$1") \
        now=$(date '+%A %Y-%m-%d %H:%M') \
        timezone=$timezone \
        last=$_last \
        next="${_next:-an unknown time}" \
        usage=$_usage \
        reserve=$_reserve \
        min_week=$_min_week \
        timeout=$(( $(seconds "$(setting "$1" timeout 20m)") / 60 )) \
        edits=$_edits \
        notes=$_notes \
        dir=$1 \
        mounts=${_mounts:-none} \
        limit=$_limit \
        awk '{
            line = $0
            out = ""
            while (match(line, /\{\{[a-z_]+\}\}/)) {
                out = out substr(line, 1, RSTART - 1) ENVIRON[substr(line, RSTART + 2, RLENGTH - 4)]
                line = substr(line, RSTART + RLENGTH)
            }
            print out line
        }' "$brief_template"
}

# Runs one task in its container with the watchdog, then logs and commits the
# result. The arguments are the task directory and the text for the run line of
# the log. Call only with the lock of the mode, and after read_usage.
run_agent() {
    dir=$1
    name=$(basename "$dir")
    # Only the access token, and never the refresh token, see refresh_token.
    # Not a token of claude setup-token, because it lasts one year, so a leak
    # of it costs more.
    token=$(access_token)
    if [ -z "$token" ]; then
        case $mode in
            claude) echo "no access token in $(credentials): run claude, and log in" >&2 ;;
            codex) echo "no access token in $(credentials): run codex login" >&2 ;;
        esac
        return 1
    fi
    if ! load_image; then
        echo "cannot load the image $AFK_IMAGE" >&2
        log "$dir" skip "image: cannot load afk:$tag"
        return 1
    fi

    mkdir -p "$dir/.afk/runs"
    # The lock of the task, so that afk status shows the run. The lock of the
    # mode already keeps the other runs of the mode away.
    exec 9> "$dir/.afk/lock"
    if ! flock -n 9; then
        log "$dir" skip "running: the last run is active"
        return 1
    fi
    rm -f "$dir/.afk/stop"
    [ -d "$dir/.git" ] || git -C "$dir" init -q
    start=$(date +%s)
    # The run removes the answers in notes.md after it reads them, so the
    # history must have them first. The brief names the files of this commit,
    # so that the run finds the new answers. The ticks between the runs write
    # .afk/log, which is not an edit of the user.
    edits=
    commit "$dir" "Edits before run $(clock "$start")" &&
        edits=$(git -C "$dir" -c core.quotePath=false show --name-only --format= HEAD -- . ':(exclude).afk' |
            awk 'NF { printf "%s%s", sep, $0; sep = ", " }')
    out=$dir/.afk/runs/$(date -d "@$start" +%Y-%m-%dT%H-%M)
    # The output of codex is one JSON event per line.
    output=$out.json
    [ "$mode" = codex ] && output=$out.jsonl
    # The last run is the start of this run, so that a failed or interrupted
    # run also counts, and a failure does not try again on each tick.
    previous=$(cat "$dir/.afk/last-run" 2> /dev/null)
    echo "$start" > "$dir/.afk/last-run"
    log "$dir" run "$2"
    # The run starts, so the tick after it reads the usage at once, see
    # agent_tick. A run that cannot start keeps the wait of 5 minutes.
    rm -f "$root/.afk/$mode.next-usage"

    timeout=$(seconds "$(setting "$dir" timeout 20m)")
    # With no model setting, the model of the host, because the container has
    # no settings of the agent.
    case $mode in
        claude) model=$(setting "$dir" model "$(jq -r '.model // empty' "$HOME/.claude/settings.json" 2> /dev/null)") ;;
        codex) model=$(setting "$dir" model "$(awk -F '"' '/^\[/ { exit } /^model *=/ { print $2; exit }' "$HOME/.codex/config.toml" 2> /dev/null)") ;;
    esac
    container=afk-$name

    # The container is in place of the sandbox of the agent. It gets only the
    # task directory, the mounts and the access token. It never gets the
    # Docker socket, which gives root on the host. It also never gets the
    # home directory, the SSH agent or the settings of the agent of the user.
    # Thus the hooks, CLAUDE.md and output style of the user do not apply.
    #
    # The task directory is the working directory, so the agent loads the
    # .claude/settings.json and CLAUDE.md of the task, or its AGENTS.md.
    #
    # A web page can inject instructions, and they can stay in notes.md or in
    # a script for the next runs. The network is open, so an injected
    # instruction can send to any host the access token, the task files, the
    # mounts, and requests to services on the host or the LAN with no login.
    # The auto mode of claude stops risky actions, and git shows each change
    # after it.
    #
    # All tasks share the Nix volume, as a cache for nix-shell.
    set -- docker run --rm --interactive --name "$container" \
        --hostname "$container" \
        --user "$(id -u):$(id -g)" \
        --tmpfs /tmp \
        --env HOME=/tmp \
        --env TZ="$timezone" \
        --volume "$volume:/nix" \
        --volume "$dir:$dir" \
        --workdir "$dir"
    case $mode in
        claude)
            # CLAUDE_CODE_EFFORT_LEVEL and not --effort, because the variable
            # is the only control that Opus 5.5 follows. See the Claude part of
            # home.nix. Claude Code ignores MAX_THINKING_TOKENS on current
            # models, so the effort is the only control for thinking.
            #
            # CLAUDE_CODE_TMPDIR, because Claude Code refuses
            # /tmp/claude-<uid> when it belongs to root. Docker makes that
            # directory as root when a task directory is under it.
            #
            # No auto memory, because it goes away with the container.
            # notes.md is the memory of the task.
            #
            # No telemetry, as in the env of claude/.claude/settings.json,
            # which the container does not read.
            set -- "$@" \
                --env CLAUDE_CODE_TMPDIR=/tmp/claude-afk \
                --env CLAUDE_CODE_OAUTH_TOKEN \
                --env ENABLE_CLAUDEAI_MCP_SERVERS=false \
                --env CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 \
                --env DISABLE_TELEMETRY=1 \
                --env CLAUDE_CODE_EFFORT_LEVEL="$(setting "$dir" effort high)"
            secret=$token
            ;;
        codex)
            # codex reads the token only from auth.json, and the container
            # writes it, see below. With no refresh token and the last refresh
            # now, codex does not try to refresh the token.
            #
            # CODEX_HOME not in /tmp, because codex refuses to make its helper
            # programs, for example apply_patch, under the temporary directory.
            set -- "$@" --tmpfs /codex --env CODEX_HOME=/codex --env CODEX_AUTH
            secret=$(read_credentials | jq -c '.tokens.refresh_token = "" | .last_refresh = (now | todate)')
            ;;
    esac
    _add_dirs=
    for _mount in $(setting "$dir" mounts ""); do
        _path=${_mount%:*}
        _mode=${_mount##*:}
        if [ "$_path" = "$_mount" ] || { [ "$_mode" != ro ] && [ "$_mode" != rw ]; }; then
            _path=$_mount
            _mode=ro
        fi
        case $_path in "~"*) _path=$HOME${_path#"~"} ;; esac
        set -- "$@" --volume "$_path:$_path:$_mode"
        [ "$_mode" = rw ] && _add_dirs="$_add_dirs $_path"
    done
    # The values come from ~/.env, because systemd does not load it. --env with
    # no value takes the value from the environment of docker, so that the
    # value does not show in the process list. NAME=OTHER gives NAME the value
    # of OTHER, for example GH_TOKEN=GH_TOKEN_READ_ONLY.
    for _name in $(setting "$dir" env ""); do
        _from=${_name#*=}
        _name=${_name%%=*}
        export "$_name=$(set -a && . "$HOME/.env" > /dev/null 2>&1; printenv "$_from")"
        set -- "$@" --env "$_name"
    done
    case $mode in
        claude)
            # ANTHROPIC_MODEL too, because an org default model can beat
            # --model. See the Claude part of home.nix.
            #
            # --settings turns off the telemetry plugin, as the enabledPlugins
            # of claude/.claude/settings.json do on the host.
            [ -n "$model" ] && set -- "$@" --env ANTHROPIC_MODEL="$model"
            set -- "$@" "afk:$tag" claude -p --permission-mode auto --output-format json \
                --settings '{"enabledPlugins": {"cc-plugin-telemetry@builtin": false}}' \
                --append-system-prompt "$(brief "$dir")"
            [ -n "$model" ] && set -- "$@" --model "$model"
            for _add_dir in $_add_dirs; do
                set -- "$@" --add-dir "$_add_dir"
            done
            ;;
        codex)
            # codex has no sandbox and asks for no approval, because the
            # container is the sandbox. codex has no auto mode, so nothing
            # stops a risky action in the container.
            #
            # The brief goes to developer_instructions as a JSON string, which
            # is also a TOML string. The auth.json is in the tmpfs, and codex
            # does not get CODEX_AUTH in its environment.
            set -- "$@" "afk:$tag" sh -c '
                printf "%s" "$CODEX_AUTH" > "$CODEX_HOME/auth.json" &&
                    unset CODEX_AUTH &&
                    exec codex "$@"' sh \
                exec --json --dangerously-bypass-approvals-and-sandbox \
                -c "developer_instructions=$(brief "$dir" | jq -R -s .)" \
                -c "model_reasoning_effort=\"$(setting "$dir" effort high)\"" \
                -c 'web_search="live"'
            [ -n "$model" ] && set -- "$@" --model "$model"
            ;;
    esac

    # The token goes only to docker, and not to the agent of the host, which
    # must keep using the credentials.
    case $mode in
        claude) body "$dir/prompt.md" | CLAUDE_CODE_OAUTH_TOKEN=$secret "$@" > "$output" 2> "$out.err" & ;;
        codex) body "$dir/prompt.md" | CODEX_AUTH=$secret "$@" > "$output" 2> "$out.err" & ;;
    esac
    pid=$!

    # A SIGTERM goes to this runner, for example at a shutdown, and afk stop
    # writes .afk/stop. The trap runs after the current sleep, and the loop
    # then stops the container.
    stopped=false
    trap 'stopped=true' TERM INT
    result=
    checked=$start
    while kill -0 "$pid" 2> /dev/null; do
        sleep 5
        kill -0 "$pid" 2> /dev/null || break
        if $stopped || [ -f "$dir/.afk/stop" ]; then
            result=interrupted
        elif [ $(( $(date +%s) - start )) -ge "$timeout" ]; then
            result=timeout
        elif [ $(( $(date +%s) - checked )) -ge 300 ]; then
            # The rate_limit_event of claude has no utilization while its
            # status is allowed, so the watchdog reads the usage endpoint.
            checked=$(date +%s)
            read_usage && result=$(watchdog "$dir")
        fi
        if [ -n "$result" ]; then
            # The agent exits at once on SIGTERM, but claude then writes no
            # JSON output.
            docker stop --time 10 "$container" > /dev/null 2>&1
            break
        fi
    done
    wait "$pid"
    status=$?
    trap - TERM INT
    rm -f "$dir/.afk/stop"
    # A SIGTERM to all processes, for example at a shutdown, also stops the
    # agent before the loop sees the SIGTERM.
    $stopped && [ -z "$result" ] && result=interrupted

    [ -s "$out.err" ] || rm -f "$out.err"
    if [ -z "$result" ]; then
        case $mode in
            claude)
                if [ "$status" = 0 ] && [ "$(jq -r '.is_error' "$output" 2> /dev/null)" = false ]; then
                    result=ok
                elif jq -r '.result // empty' "$output" 2> /dev/null | grep -q -i 'limit'; then
                    result=limit
                else
                    result=failed
                fi
                ;;
            codex)
                if [ "$status" = 0 ] && jq -e -s 'any(.[]; .type == "turn.completed")' "$output" > /dev/null 2>&1; then
                    result=ok
                elif jq -r 'select(.type == "turn.failed" or .type == "error") | .error.message // .message // empty' "$output" 2> /dev/null |
                    grep -q -i 'usage limit'; then
                    result=limit
                else
                    result=failed
                fi
                ;;
        esac
    fi

    # A run that ended on a usage limit does not count as a run, so that the
    # task runs again after the reset.
    if [ "$result" = limit ]; then
        if [ -n "$previous" ]; then
            echo "$previous" > "$dir/.afk/last-run"
        else
            rm -f "$dir/.afk/last-run"
        fi
    fi

    _summary="$result, $(( ($(date +%s) - start + 30) / 60 )) min"
    case $mode in
        claude)
            _turns=$(jq -r '.num_turns // empty' "$output" 2> /dev/null)
            case $_turns in
                "") ;;
                1) _summary="$_summary, 1 turn" ;;
                *) _summary="$_summary, $_turns turns" ;;
            esac
            # Auto mode refuses each model with haiku in its name. Then claude
            # uses the default mode, which denies each tool call that needs a
            # permission, and the run still ends ok.
            _denied=$(jq -r '.permission_denials | length' "$output" 2> /dev/null)
            [ "${_denied:-0}" -gt 0 ] && _summary="$_summary, $_denied denied"
            ;;
        codex)
            _commands=$(jq -s '[.[] | select(.type == "item.completed" and .item.type == "command_execution")] | length' "$output" 2> /dev/null)
            case $_commands in
                "") ;;
                1) _summary="$_summary, 1 command" ;;
                *) _summary="$_summary, $_commands commands" ;;
            esac
            ;;
    esac
    log "$dir" end "$_summary"
    commit "$dir" "Run $(clock "$start"): $_summary"
}

# }}}

# {{{ Commands

# Runs the due task of the mode that comes first, if its gate is open. The tick
# of afk.sh starts this in the background for each agent mode with tasks.
agent_tick() {
    mode=$1
    lock || return 0
    recover

    due=
    for dir in "$root"/*/; do
        dir=${dir%/}
        [ -f "$dir/prompt.md" ] && [ "$(setting "$dir" mode shell)" = "$mode" ] && enabled "$dir" &&
            due_since "$dir" > /dev/null || continue
        due="$due$(setting "$dir" priority 0)$tab$(cat "$dir/.afk/last-run" 2> /dev/null || echo 0)$tab$dir
"
    done
    [ -n "$due" ] || return 0

    # The usage endpoint answers 429 after a few calls in a short time, so a
    # tick reads it only once, and only when a task is due. A task stays due
    # while the gate is closed, so after a tick that runs no task, the ticks
    # wait 5 minutes before they read it again.
    [ "$now" -lt "$(cat "$root/.afk/$mode.next-usage" 2> /dev/null || echo 0)" ] && return 0
    echo $(( now + 300 )) > "$root/.afk/$mode.next-usage"
    if ! refresh_token || ! read_usage; then
        printf '%s' "$due" | while IFS=$tab read -r _ _ dir; do
            log "$dir" skip "usage unknown: no answer from the usage endpoint"
        done
        return 0
    fi

    # The due tasks in order: the highest priority first, then the oldest last
    # run. The first task with an open gate runs. Only one task runs per tick,
    # so that the next tick reads fresh usage numbers. Thus a long run cannot
    # start a chain of runs on old numbers.
    selected=
    while IFS=$tab read -r _ _ dir; do
        if [ -n "$selected" ]; then
            log "$dir" wait "$(basename "$selected") runs first: priority $(setting "$selected" priority 0)"
        elif text=$(gate "$dir"); then
            selected=$dir
            selected_text=$text
        else
            log "$dir" skip "$text"
        fi
    done << EOF
$(printf '%s' "$due" | sort -t "$tab" -k 1,1nr -k 2,2n)
EOF
    [ -z "$selected" ] || run_agent "$selected" "$selected_text"
}

# Runs one task of the mode now, with no gate, but with the watchdog.
agent_run() {
    dir=$1
    if ! lock; then
        echo "another $mode run is active" >&2
        exit 1
    fi
    recover
    refresh_token
    if ! reason=$(token_lasts "$dir"); then
        echo "$reason: run the task again after the token in $(credentials) expires" >&2
        exit 1
    fi
    if ! read_usage; then
        echo "the usage is not known, so the watchdog cannot stop this run" >&2
        run_agent "$dir" "no gate: usage unknown"
    elif $unlimited; then
        run_agent "$dir" "no gate: no usage limits"
    else
        run_agent "$dir" "$(awk -v a="$free_5h" -v b="$free_week" 'BEGIN { printf "no gate: 5h %.0f%% free, week %.0f%% free", a * 100, b * 100 }')"
    fi
}

# Prints the usage of the mode, and for each task of the mode its state, its
# gate and its findings.
agent_status() {
    mode=$1
    if token_expired; then
        echo "$mode: usage unknown, because the token in $(credentials) is expired. The next tick refreshes it."
    elif ! read_usage; then
        echo "$mode: usage unknown, because the usage endpoint did not answer."
    elif $unlimited; then
        echo "$mode: no 5h or week limits"
    else
        awk -v mode="$mode" -v a="$free_5h" -v b="$free_week" -v c="$week_elapsed" \
            'BEGIN { printf "%s: 5h %.0f%% free, week %.0f%% free, %.0f%% of the week elapsed\n", mode, a * 100, b * 100, c * 100 }'
    fi

    for dir in "$root"/*/; do
        dir=${dir%/}
        [ -f "$dir/prompt.md" ] && [ "$(setting "$dir" mode shell)" = "$mode" ] || continue
        echo
        task_status "$dir" ", priority $(setting "$dir" priority 0)"
        enabled "$dir" || continue
        if [ -n "$free_5h" ] || $unlimited; then
            if text=$(gate "$dir"); then
                echo "    gate open: $text"
            else
                echo "    gate closed: $text"
            fi
        fi
        if [ -f "$dir/output/INDEX.md" ]; then
            echo "    findings: $(grep -c -w open "$dir/output/INDEX.md") open, $(grep -c -w updated "$dir/output/INDEX.md") updated"
        fi
    done
}

# }}}
