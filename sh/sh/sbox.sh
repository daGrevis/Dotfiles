#!/bin/sh

# Runs claude or codex in a Docker container, and prints its final answer. The
# container sees only the current directory and the mounts that you give. An
# afk task calls sbox in its prompt.sh, see afk/README.md. You can also call it
# from a shell, for example for one question.
#
#     sbox claude|codex [option...] [file...]
#
# The prompt is each file, in order, with a blank line between them. - is
# stdin. With no file, the prompt is stdin. sbox removes a frontmatter block at
# the start of each file, so a prompt.md of afk can be one of the files.
#
#     --model <name>            for example sonnet or gpt-6.2-sol. The default
#                               is model from ~/.claude/settings.json or
#                               ~/.codex/config.toml.
#     --effort <level>          for example low, medium or high. The default is
#                               medium.
#     --timeout <duration>      the limit of the run, for example 30s, 20m or 1h.
#                               A number with no unit is minutes. The default is
#                               20m.
#     --mount <path>[:ro|:rw]   a host directory or file for the container, at
#                               the same path. The default is ro. Repeat it for
#                               more.
#     --env <NAME>[=<OTHER>]    a variable from ~/.env for the container.
#                               NAME=OTHER gives NAME the value of OTHER. Repeat
#                               it for more.
#     --system <file>           appends the file to the system prompt.
#     --gate                    applies the gate and the watchdog, see "Gate".
#     --reserve <curve>         the share of the 5h window for you, see "Gate".
#     --max-week-pace <number>  see "Gate". The default is 1.0.
#     --min-free-week <number>  see "Gate". The default is 0.3.
#     --usage                   prints the usage and the gate, and runs nothing.
#
# The final answer goes to stdout, and the messages of sbox go to stderr, each
# one with the name of the agent first. The exit status is 0 when the run ended
# ok. It is 75 when the agent did not start, or when the usage limit or the
# watchdog stopped it, so that a later try can work. Each other status is a
# failure.
#
# Gate
#
# With --gate, the run starts only when all of these are true:
#
# - The free share of the 5h window is at least the reserve plus 0.1.
# - The free share of the week is at least --min-free-week.
# - The used share of the week is at most --max-week-pace multiplied by the
#   elapsed share of the week.
#
# The reserve curve is a list of HH:MM=value entries, with spaces between them.
# Each value from 0 to 1 applies from its time until the next entry. The
# default is "01:00=0 09:00=0.5 15:00=0.8 23:00=0.5". The reserve of a run is
# the highest value from now until the 5h window resets.
#
# During the run, the watchdog reads the usage each 5 minutes. It stops the run
# when the free share of the 5h window goes below the reserve, or the free share
# of the week below --min-free-week. An account with no 5h and no week limits,
# for example an Enterprise account of claude, has no gate and no watchdog.
#
# Runs can be parallel, also with --gate. All runs share one copy of the usage
# for 5 minutes, because the usage endpoint answers 429 after a few calls in a
# short time. Thus parallel runs can pass the gate on the same numbers, and use
# more of the 5h window before the watchdog stops them.
#
# Requirements
#
# On Linux, sbox needs Docker, and your user must be able to use it with no
# sudo. On macOS, it needs Docker Desktop, which can mount only the directories
# in its file sharing settings, for example /Users. The image is a Linux
# program, so the Mac cannot build it. After a change of the image, the next run
# builds it in a nixos/nix container, in some minutes.
#
# The sbox command of sbox.nix starts this script. It sets PATH to the tools
# that the script needs, and SBOX_IMAGE to the image of sbox-image.nix.

darwin=false
[ "$(uname)" = Darwin ] && darwin=true
usage_script=$(dirname "$0")/claude-usage.sh
cache=${XDG_CACHE_HOME:-$HOME/.cache}/sbox
newline='
'
unlimited=false

# The time zone of the host, for the container, for example Europe/Riga.
timezone=$(readlink -f /etc/localtime | sed 's|.*/zoneinfo/||')

usage() {
    sed -n '8,33s/^# \{0,1\}//p' "$0" >&2
    exit 2
}

# Prints a message on stderr, with the name of the agent first.
say() {
    echo "$mode: $*" >&2
}

# Prints the seconds of a duration such as 20m, 1h or 90s. A plain number is
# minutes.
seconds() {
    case $1 in
        *h) echo $(( ${1%h} * 3600 )) ;;
        *m) echo $(( ${1%m} * 60 )) ;;
        *s) echo "${1%s}" ;;
        *) echo $(( $1 * 60 )) ;;
    esac
}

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

# Succeeds when the access token stays valid for the full run, with 5 minutes
# to spare, because the container cannot refresh it. A new access token of
# claude lives 8 hours, and of codex 10 days. Else prints the reason.
token_lasts() {
    _left=$(token_left)
    _needs=$(( timeout + 300 ))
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
# invalid, and then the user must log in again. Thus a lock keeps the parallel
# runs of sbox from a refresh at the same time.
#
# claude auth status does not refresh the token, because its JSON output reads
# only the local state. A token of claude setup-token does not help either: it
# has only the user:inference scope, and the usage endpoint needs user:profile.
#
# claude -p runs the hooks of the user, which write to tmux and send desktop
# notifications. --bare also skips them, but it refuses OAuth.
refresh_token() {
    token_expired || return 0
    mkdir -p "$cache"
    (
        flock -w 120 7 || exit 1
        token_expired || exit 0
        cd "$cache" || exit 1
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
    ) 7> "$cache/$mode.refresh.lock" < /dev/null > /dev/null 2>&1
    token_expired || return 0
    echo "token expired: the token in $(credentials) is expired, and a $mode run did not refresh it"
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
# unlimited, see usage_numbers. Fails when the usage is unknown.
#
# The usage endpoint answers 429 after a few calls in a short time. Thus all
# runs share one copy of the numbers in the cache for 5 minutes, also when the
# numbers are unknown. A lock keeps two runs from a read at the same time.
read_usage() {
    unlimited=false
    mkdir -p "$cache"
    _numbers=$(
        (
            flock -w 30 7 || exit 1
            _file=$cache/$mode.usage
            _time=$(head -n 1 "$_file" 2> /dev/null)
            if [ -n "$_time" ] && [ $(( $(date +%s) - _time )) -lt 300 ]; then
                sed -n 2p "$_file"
            else
                _fresh=$(usage_numbers)
                printf '%s\n%s\n' "$(date +%s)" "$_fresh" > "$_file"
                printf '%s\n' "$_fresh"
            fi
        ) 7> "$cache/$mode.usage.lock"
    )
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

# Prints the reserve: the highest value of the reserve curve from now until the
# 5h window resets. A curve with no valid entry gives 1, so that no run starts.
# Call after read_usage.
#
# The highest value until the reset, because the user can come at any time
# before the reset, and after the reset the user gets a full window.
reserve() {
    awk -v curve="$reserve_curve" -v now="$(date +%s)" -v reset="${reset_5h:-0}" '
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

# Applies the gate: the checks before a run. Prints the text for the messages,
# and fails when the gate is closed. The text of a closed gate starts with the
# reason and a colon. Call after read_usage.
#
# The gate does not check if the user works in the agent now. The reserve, the
# week floor and the watchdog protect the share of the user.
#
# The free part of a 5h window goes away when the window resets, but each run
# also uses the week. The pace keeps the used share of the week at or under a
# straight line from 0% at the start of the week to 100% at the reset. Thus the
# runs spread their usage over the week, and a night cannot take the week.
gate() {
    if $unlimited; then
        echo "no usage limits"
        return 0
    fi
    # The gate needs 10% more than the reserve, so that the watchdog does not
    # stop a new run at its first check.
    awk -v free_5h="$free_5h" -v free_week="$free_week" -v elapsed="$week_elapsed" \
        -v reserve="$(reserve)" -v pace="$max_week_pace" -v min_week="$min_free_week" '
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
    awk -v free_5h="$free_5h" -v free_week="$free_week" -v reserve="$(reserve)" -v min_week="$min_free_week" '
        function percent(share) { return sprintf("%.0f%%", share * 100) }
        BEGIN {
            if (free_5h < reserve) { print "watchdog: 5h " percent(free_5h) " free, reserve " percent(reserve); exit 0 }
            if (free_week < min_week) { print "watchdog: week " percent(free_week) " free"; exit 0 }
            exit 1
        }'
}

# }}}

# {{{ Image

# Loads the image into Docker, and prints the output of docker load.
#
# On macOS, SBOX_IMAGE is the derivation of the stream script, because the
# script is a Linux program. A Nix container in Docker builds the script from
# the derivation. Thus the Mac needs no Linux builder. The container gets the
# closure of the derivation, and it gets the outputs from the binary cache, or
# builds them. The volume sbox-build-<tag> keeps its Nix store between the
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
    case $SBOX_IMAGE in
        *.drv) ;;
        *)
            "$SBOX_IMAGE" | docker load
            return
            ;;
    esac
    _nix_image=nixos/nix:2.36.0
    _build_volume=sbox-build-${_nix_image##*:}
    # shellcheck disable=SC2046
    nix-store --export $(nix-store --query --requisites "$SBOX_IMAGE") |
        docker run --rm --interactive --volume "$_build_volume:/nix" "$_nix_image" sh -c '
            nix-store --import > /dev/null &&
                ln -sfn "$1" /nix/var/nix/gcroots/sbox.drv &&
                nix-store --realise --add-root /nix/var/nix/gcroots/sbox "$1" > /dev/null &&
                { nix-collect-garbage --option keep-outputs true > /dev/null 2>&1 || true; }' sh "$SBOX_IMAGE" ||
        return 1
    docker volume ls -q --filter name=sbox-build | grep -v -x "$_build_volume" |
        xargs -r docker volume rm > /dev/null 2>&1
    docker run --rm --volume "$_build_volume:/nix:ro" --volume /var/run/docker.sock:/var/run/docker.sock "$_nix_image" sh -c '
        /nix/var/nix/gcroots/sbox |
            curl -sS --unix-socket /var/run/docker.sock -X POST -H "Content-Type: application/x-tar" -T - http://localhost/images/load' |
        jq -r '(.error // .message) as $error | if $error then ("\($error)\n" | stderr | empty) else .stream // empty end'
}

# Loads the image into Docker when Docker does not have this build of it, then
# removes the older builds and their Nix volumes. Sets tag and volume. The load
# takes approximately 1 minute, at the first run after a rebuild. On macOS, the
# build in docker_load takes some minutes more. A lock keeps the parallel runs
# from a load at the same time.
#
# The tag is the hash of the store path of the image, or on macOS of its
# derivation, so that each build has its own tag. Each build also has its own
# Nix volume, because Docker fills a volume from the image only when the volume
# is empty. Docker fills it at the first mount, and two runs that start at the
# same time both try that, and one of them fails. Thus the first mount is here,
# with the lock.
load_image() {
    tag=$(basename "$SBOX_IMAGE" | cut -d - -f 1)
    volume=sbox-nix-$tag
    docker image inspect "sbox:$tag" > /dev/null 2>&1 &&
        docker volume inspect "$volume" > /dev/null 2>&1 && return 0
    mkdir -p "$cache"
    (
        flock 6
        if ! docker image inspect "sbox:$tag" > /dev/null 2>&1; then
            say "loading the image sbox:$tag"
            _loaded=$(docker_load | sed -n 's/^Loaded image: //p')
            [ -n "$_loaded" ] && docker tag "$_loaded" "sbox:$tag" || exit 1
            docker images sbox --format '{{.Tag}}' | grep -v -x -e "$tag" -e latest |
                sed 's/^/sbox:/' | xargs -r docker rmi > /dev/null 2>&1
            docker volume ls -q --filter name=sbox-nix- | grep -v -x "$volume" |
                xargs -r docker volume rm > /dev/null 2>&1
        fi
        docker volume inspect "$volume" > /dev/null 2>&1 ||
            docker run --rm --volume "$volume:/nix" "sbox:$tag" true
    ) 6> "$cache/image.lock"
}

# }}}

# {{{ Run

# Runs the agent in its container with the watchdog, prints the answer, and
# exits.
run() {
    # Only the access token, and never the refresh token, see refresh_token.
    # Not a token of claude setup-token, because it lasts one year, so a leak
    # of it costs more.
    token=$(access_token)

    # With no --model, the model of the host, because the container has no
    # settings of the agent.
    if [ -z "$model" ]; then
        case $mode in
            claude) model=$(jq -r '.model // empty' "$HOME/.claude/settings.json" 2> /dev/null) ;;
            codex) model=$(awk -F '"' '/^\[/ { exit } /^model *=/ { print $2; exit }' "$HOME/.codex/config.toml" 2> /dev/null) ;;
        esac
    fi

    # The current directory is the working directory. In your home directory
    # or above it, an empty directory is the working directory, so that the
    # container does not get all your files.
    work=$PWD
    case $HOME/ in
        "${work%/}"/*)
            work=$tmp/work
            mkdir "$work"
            ;;
    esac
    # Unique, because runs can be parallel.
    container=sbox-$$

    # The container is in place of the sandbox of the agent. It gets only the
    # working directory, the mounts and the access token. It never gets the
    # Docker socket, which gives root on the host. It also never gets the
    # home directory, the SSH agent or the settings of the agent of the user.
    # Thus the hooks, CLAUDE.md and output style of the user do not apply.
    #
    # The agent loads the .claude/settings.json and CLAUDE.md of the working
    # directory, or its AGENTS.md.
    #
    # A web page can inject instructions, and they can stay in a file of the
    # working directory for the next runs. The network is open, so an
    # injected instruction can send to any host the access token, the files,
    # the mounts, and requests to services on the host or the LAN with no
    # login. The auto mode of claude stops risky actions.
    #
    # All runs share the Nix volume, as a cache for nix-shell.
    set -- docker run --rm --interactive --name "$container" \
        --hostname sbox \
        --user "$(id -u):$(id -g)" \
        --tmpfs /tmp \
        --env HOME=/tmp \
        --env TZ="$timezone" \
        --volume "$volume:/nix" \
        --volume "$work:$work" \
        --workdir "$work"
    case $mode in
        claude)
            # CLAUDE_CODE_EFFORT_LEVEL and not --effort, because the variable
            # is the only control that Opus 5.5 follows. Claude Code ignores
            # MAX_THINKING_TOKENS on current models, so the effort is the only
            # control for thinking.
            #
            # CLAUDE_CODE_TMPDIR, because Claude Code refuses
            # /tmp/claude-<uid> when it belongs to root. Docker makes that
            # directory as root when a mount is under it.
            #
            # No auto memory, because it goes away with the container.
            #
            # No telemetry, as in the env of claude/.claude/settings.json,
            # which the container does not read.
            set -- "$@" \
                --env CLAUDE_CODE_TMPDIR=/tmp/claude-sbox \
                --env CLAUDE_CODE_OAUTH_TOKEN \
                --env ENABLE_CLAUDEAI_MCP_SERVERS=false \
                --env CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 \
                --env DISABLE_TELEMETRY=1 \
                --env CLAUDE_CODE_EFFORT_LEVEL="$effort"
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
    while IFS= read -r _mount; do
        # Docker refuses a second mount of the working directory.
        [ -n "$_mount" ] && [ "${_mount%:*}" != "$work" ] || continue
        set -- "$@" --volume "${_mount%:*}:$_mount"
        case $_mount in *:rw) _add_dirs="$_add_dirs$newline${_mount%:rw}" ;; esac
    done << EOF
$mounts
EOF
    # The values come from ~/.env, because systemd does not load it. --env with
    # no value takes the value from the environment of docker, so that the
    # value does not show in the process list.
    while IFS= read -r _name; do
        [ -n "$_name" ] || continue
        _from=${_name#*=}
        _name=${_name%%=*}
        export "$_name=$(set -a && . "$HOME/.env" > /dev/null 2>&1; printenv "$_from")"
        set -- "$@" --env "$_name"
    done << EOF
$envs
EOF
    case $mode in
        claude)
            # ANTHROPIC_MODEL too, because an org default model can beat
            # --model. See the Claude part of home.nix.
            #
            # --settings turns off the telemetry plugin, as the enabledPlugins
            # of claude/.claude/settings.json do on the host.
            #
            # Auto mode refuses each model with haiku in its name. Then claude
            # uses the default mode, which denies each tool call that needs a
            # permission, and the run still ends ok.
            [ -n "$model" ] && set -- "$@" --env ANTHROPIC_MODEL="$model"
            set -- "$@" "sbox:$tag" claude -p --permission-mode auto --output-format json \
                --settings '{"enabledPlugins": {"cc-plugin-telemetry@builtin": false}}'
            [ -n "$system" ] && set -- "$@" --append-system-prompt "$(cat "$system")"
            [ -n "$model" ] && set -- "$@" --model "$model"
            while IFS= read -r _add_dir; do
                [ -n "$_add_dir" ] && set -- "$@" --add-dir "$_add_dir"
            done << EOF
$_add_dirs
EOF
            ;;
        codex)
            # codex has no sandbox and asks for no approval, because the
            # container is the sandbox. codex has no auto mode, so nothing
            # stops a risky action in the container.
            #
            # The system prompt goes to developer_instructions as a JSON
            # string, which is also a TOML string. The auth.json is in the
            # tmpfs, and codex does not get CODEX_AUTH in its environment.
            set -- "$@" "sbox:$tag" sh -c '
                printf "%s" "$CODEX_AUTH" > "$CODEX_HOME/auth.json" &&
                    unset CODEX_AUTH &&
                    exec codex "$@"' sh \
                exec --json --dangerously-bypass-approvals-and-sandbox \
                -c "model_reasoning_effort=\"$effort\"" \
                -c 'web_search="live"'
            [ -n "$system" ] && set -- "$@" -c "developer_instructions=$(jq -R -s . < "$system")"
            [ -n "$model" ] && set -- "$@" --model "$model"
            ;;
    esac

    # The token goes only to docker, and not to the agent of the host, which
    # must keep using the credentials. The errors of docker and of the agent
    # go to stderr.
    output=$tmp/output
    start=$(date +%s)
    case $mode in
        claude) CLAUDE_CODE_OAUTH_TOKEN=$secret "$@" < "$prompt" > "$output" & ;;
        codex) CODEX_AUTH=$secret "$@" < "$prompt" > "$output" & ;;
    esac
    pid=$!

    # A SIGTERM or SIGINT goes to this script, for example from afk stop, from
    # the timeout of afk, or from Ctrl-C. The wait for the sleep ends at once,
    # and the loop then stops the container. A short sleep, so that the answer
    # of a short run comes soon.
    stopped=false
    trap 'stopped=true' TERM INT
    result=
    checked=$start
    while kill -0 "$pid" 2> /dev/null; do
        sleep 1 &
        wait $!
        # A stop also when docker already ended, because the container can
        # still run.
        if $stopped; then
            result=interrupted
        elif ! kill -0 "$pid" 2> /dev/null; then
            break
        elif [ $(( $(date +%s) - start )) -ge "$timeout" ]; then
            result=timeout
        elif $gate && [ $(( $(date +%s) - checked )) -ge 300 ]; then
            # The rate_limit_event of claude has no utilization while its
            # status is allowed, so the watchdog reads the usage endpoint.
            checked=$(date +%s)
            read_usage && result=$(watchdog)
        fi
        if [ -n "$result" ]; then
            # The agent exits at once on SIGTERM, but claude then writes no
            # JSON output. 5 seconds, because afk kills the run 10 seconds
            # after its SIGTERM.
            docker stop --time 5 "$container" > /dev/null 2>&1
            break
        fi
    done
    wait "$pid"
    status=$?
    trap 'exit 143' TERM INT
    # A SIGTERM to all processes, for example at a shutdown, also stops the
    # agent before the loop sees the SIGTERM.
    $stopped && [ -z "$result" ] && result=interrupted

    case $mode in
        claude) answer=$(jq -r '.result // empty' "$output" 2> /dev/null) ;;
        codex) answer=$(jq -r -s '[.[] | select(.type == "item.completed" and .item.type == "agent_message") | .item.text] | last // empty' "$output" 2> /dev/null) ;;
    esac
    if [ -z "$result" ]; then
        case $mode in
            claude)
                if [ "$status" = 0 ] && [ "$(jq -r '.is_error' "$output" 2> /dev/null)" = false ]; then
                    result=ok
                elif printf '%s' "$answer" | grep -q -i 'limit'; then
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

    _took=$(( $(date +%s) - start ))
    if [ "$_took" -lt 60 ]; then
        _summary="$result, ${_took}s"
    else
        _summary="$result, $(( (_took + 30) / 60 )) min"
    fi
    case $mode in
        claude)
            _turns=$(jq -r '.num_turns // empty' "$output" 2> /dev/null)
            case $_turns in
                "") ;;
                1) _summary="$_summary, 1 turn" ;;
                *) _summary="$_summary, $_turns turns" ;;
            esac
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

    if [ "$result" = ok ]; then
        say "$_summary"
        printf '%s\n' "$answer"
        exit 0
    fi
    [ -n "$answer" ] && printf '%s\n' "$answer" >&2
    say "$_summary"
    # A run that hit the usage limit, or that the watchdog stopped, can work
    # after the reset.
    case $result in limit | watchdog:*) exit 75 ;; esac
    exit 1
}

# }}}

# {{{ Arguments

mode=$1
case $mode in
    claude | codex) shift ;;
    *) usage ;;
esac

model=
effort=medium
timeout=$(seconds 20m)
system=
gate=false
show_usage=false
reserve_curve="01:00=0 09:00=0.5 15:00=0.8 23:00=0.5"
max_week_pace=1.0
min_free_week=0.3
mounts=
envs=
files=false

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 143' TERM INT
prompt=$tmp/prompt
: > "$prompt"

# Appends a file to the prompt, without its frontmatter. - is stdin.
add_file() {
    if [ "$1" != - ] && [ ! -r "$1" ]; then
        say "cannot read $1"
        exit 2
    fi
    [ -s "$prompt" ] && echo >> "$prompt"
    cat -- "$1" | awk 'NR == 1 && $0 == "---" { skip = 1; next } skip && $0 == "---" { skip = 0; next } !skip { print }' >> "$prompt"
    files=true
}

# Adds a mount as path:mode, with an absolute path, at the same path in the
# container.
add_mount() {
    _path=${1%:*}
    _mode=${1##*:}
    if [ "$_path" = "$1" ] || { [ "$_mode" != ro ] && [ "$_mode" != rw ]; }; then
        _path=$1
        _mode=ro
    fi
    case $_path in "~"*) _path=$HOME${_path#"~"} ;; esac
    # cd and pwd, and not realpath, so that a link keeps its path.
    if [ -d "$_path" ]; then
        _path=$(cd "$_path" && pwd)
    elif [ -e "$_path" ]; then
        _path=$(cd "$(dirname "$_path")" && pwd)/$(basename "$_path")
    else
        say "cannot mount $_path: it does not exist"
        exit 2
    fi
    mounts="$mounts$_path:$_mode$newline"
}

while [ $# -gt 0 ]; do
    case $1 in
        --gate) gate=true ;;
        --usage) show_usage=true ;;
        --help | -h) usage ;;
        --)
            shift
            for file; do
                add_file "$file"
            done
            break
            ;;
        --model | --effort | --timeout | --mount | --env | --system | --reserve | --max-week-pace | --min-free-week)
            [ $# -ge 2 ] || usage
            case $1 in
                --model) model=$2 ;;
                --effort) effort=$2 ;;
                --timeout) timeout=$(seconds "$2") ;;
                --mount) add_mount "$2" ;;
                --env) envs="$envs$2$newline" ;;
                --system)
                    if [ ! -r "$2" ]; then
                        say "cannot read $2"
                        exit 2
                    fi
                    system=$2
                    ;;
                --reserve) reserve_curve=$2 ;;
                --max-week-pace) max_week_pace=$2 ;;
                --min-free-week) min_free_week=$2 ;;
            esac
            shift
            ;;
        -?*)
            say "unknown option $1"
            usage
            ;;
        *) add_file "$1" ;;
    esac
    shift
done

# }}}

# {{{ Main

if [ -z "$(access_token)" ]; then
    case $mode in
        claude) say "no access token in $(credentials): run claude, and log in" ;;
        codex) say "no access token in $(credentials): run codex login" ;;
    esac
    exit 75
fi
if ! reason=$(refresh_token); then
    say "$reason"
    exit 75
fi

if $show_usage; then
    if ! read_usage; then
        echo "$mode: usage unknown, because the usage endpoint did not answer"
        exit 75
    fi
    if ! $unlimited; then
        awk -v mode="$mode" -v a="$free_5h" -v b="$free_week" -v c="$week_elapsed" \
            'BEGIN { printf "%s: 5h %.0f%% free, week %.0f%% free, %.0f%% of the week elapsed\n", mode, a * 100, b * 100, c * 100 }'
    fi
    if text=$(gate); then
        echo "$mode: gate open: $text"
        exit 0
    fi
    echo "$mode: gate closed: $text"
    exit 75
fi

if ! $files; then
    if [ -t 0 ]; then
        say "no prompt: give a file, or the prompt on stdin"
        exit 2
    fi
    add_file -
fi
if ! grep -q '[^[:space:]]' "$prompt"; then
    say "the prompt is empty"
    exit 2
fi

if ! reason=$(token_lasts); then
    say "$reason"
    exit 75
fi
if $gate; then
    if ! read_usage; then
        say "usage unknown: no answer from the usage endpoint"
        exit 75
    fi
    if ! text=$(gate); then
        say "$text"
        exit 75
    fi
    say "run, $text"
fi
# The agent did not start, and a later try can work when Docker runs.
if ! docker info > /dev/null 2>&1; then
    say "Docker does not answer"
    exit 75
fi
if ! load_image; then
    say "cannot load the image $SBOX_IMAGE"
    exit 1
fi
run

# }}}
