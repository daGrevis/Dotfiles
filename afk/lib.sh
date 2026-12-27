# The functions of afk.sh for the settings of a task, the schedule and the
# log. Source this file after you set root, the directory of the
# tasks, and now, the epoch of the start.

# {{{ Settings

# Prints the frontmatter of a prompt.md, without the --- lines.
frontmatter() {
    awk 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit } { print }' "$1"
}

# Prints a setting of a task: the value in the frontmatter, else the value in
# $root/config, else the default.
setting() {
    _value=$(frontmatter "$1/prompt.md" | sed -n "s/^$2:[[:space:]]*//p" | head -n 1)
    if [ -z "$_value" ] && [ -f "$root/config" ]; then
        _value=$(sed -n "s/^$2:[[:space:]]*//p" "$root/config" | head -n 1)
    fi
    printf '%s\n' "${_value:-$3}" | sed 's/[[:space:]]*$//'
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

enabled() {
    [ "$(setting "$1" enabled true)" != false ]
}

# Prints the catch-up setting of a task: how many missed runs stay owed. 0 is
# off, also when the value is not a number.
catch_up() {
    _value=$(setting "$1" catch-up 0)
    case $_value in
        *[!0-9]*) echo 0 ;;
        *) echo "$_value" ;;
    esac
}

# }}}

# {{{ Time

# Prints an epoch as a local time, for the log and the brief.
clock() {
    date -d "@$1" '+%Y-%m-%d %H:%M'
}

# Prints the epoch of the first minute of a schedule after an epoch. Prints
# nothing when the expression is not valid or has no time in the next 8 years.
# With a third argument, prints each minute of the schedule until that epoch,
# one per line.
#
# The schedule uses the systemd OnCalendar syntax, but this awk reads it, so
# that macOS needs no systemd. It reads the weekdays, the date and the time,
# with lists, ranges and repetitions, and the shorthands such as hourly. It
# does not read ~, time zones or a timestamp. It ignores the seconds, because
# the timers start the runners only once per minute.
#
# The search jumps over each day and each hour that does not match, so it
# needs at most some thousand steps.
next_time() {
    awk -v expr="$1" -v after="$2" -v until="$3" '
        # Succeeds when a value is in a list such as 1,5..9,0/15.
        function in_list(list, value, low,    n, item, i, at, step, first, last) {
            n = split(list, item, ",")
            for (i = 1; i <= n; i++) {
                step = 0
                if ((at = index(item[i], "/")) > 0) {
                    step = substr(item[i], at + 1) + 0
                    item[i] = substr(item[i], 1, at - 1)
                }
                if (item[i] == "*") {
                    first = low
                    last = 1e9
                } else if ((at = index(item[i], "..")) > 0) {
                    first = substr(item[i], 1, at - 1) + 0
                    last = substr(item[i], at + 2) + 0
                } else {
                    first = item[i] + 0
                    last = step ? 1e9 : first
                }
                if (value >= first && value <= last && (!step || (value - first) % step == 0))
                    return 1
            }
            return 0
        }
        # Succeeds when each item of a list is valid, and each value is from
        # low to high.
        function valid(list, low, high,    n, item, i, part) {
            n = split(list, item, ",")
            for (i = 1; i <= n; i++) {
                if (item[i] !~ /^(\*|[0-9]+(\.\.[0-9]+)?)(\/[1-9][0-9]*)?$/) return 0
                if (item[i] ~ /^\*/) continue
                split(item[i], part, /\.\.|\//)
                if (part[1] < low || part[1] > high) return 0
                if (item[i] ~ /\.\./ && (part[2] < part[1] || part[2] > high)) return 0
            }
            return 1
        }
        BEGIN {
            short["minutely"] = "*-*-* *:*:00"
            short["hourly"] = "*-*-* *:00:00"
            short["daily"] = "*-*-* 00:00:00"
            short["weekly"] = "mon *-*-* 00:00:00"
            short["monthly"] = "*-*-01 00:00:00"
            short["quarterly"] = "*-01,04,07,10-01 00:00:00"
            short["semiannually"] = "*-01,07-01 00:00:00"
            short["yearly"] = "*-01-01 00:00:00"
            short["annually"] = "*-01-01 00:00:00"
            expr = tolower(expr)
            gsub(/^[ \t]+|[ \t]+$/, "", expr)
            if (expr in short) expr = short[expr]

            weekdays = "*"
            date = "*-*-*"
            time = "00:00:00"
            n = split(expr, token, " ")
            if (!n) exit
            for (i = 1; i <= n; i++) {
                if (i == 1 && token[i] ~ /^[a-z]/) weekdays = token[i]
                else if (token[i] ~ /:/) time = token[i]
                else if (token[i] ~ /-/) date = token[i]
                else exit
            }

            # The weekday names to numbers, from mon=1 to sun=7.
            split("mon tue wed thu fri sat sun", name, " ")
            for (i = 1; i <= 7; i++)
                gsub(name[i] "[a-z]*", i, weekdays)
            if (!valid(weekdays, 1, 7)) exit

            parts = split(date, field, "-")
            if (parts == 2) { field[3] = field[2]; field[2] = field[1]; field[1] = "*" }
            else if (parts != 3) exit
            years = field[1]
            months = field[2]
            days = field[3]
            parts = split(time, field, ":")
            if (parts != 2 && parts != 3) exit
            hours = field[1]
            minutes = field[2]
            if (!valid(years, 1970, 9999) || !valid(months, 1, 12) || !valid(days, 1, 31) ||
                !valid(hours, 0, 23) || !valid(minutes, 0, 59))
                exit
            if (parts == 3 && !valid(field[3], 0, 59)) exit

            t = after - after % 60 + 60
            limit = until ? until : t + 8 * 366 * 86400
            while (t <= limit) {
                split(strftime("%Y %m %d %H %M %u", t), local, " ")
                if (!in_list(years, local[1] + 0, 1970) || !in_list(months, local[2] + 0, 1) ||
                    !in_list(days, local[3] + 0, 1) || !in_list(weekdays, local[6] + 0, 1)) {
                    # mktime, because a day with a change of the clock does not
                    # have 24 hours.
                    t = mktime(local[1] " " local[2] " " (local[3] + 1) " 00 00 00")
                } else if (!in_list(hours, local[4] + 0, 0)) {
                    t += 3600 - local[5] * 60
                } else if (!in_list(minutes, local[5] + 0, 0)) {
                    t += 60
                } else {
                    print t
                    if (!until) exit
                    t += 60
                }
            }
        }'
}

# Prints the epochs of the runs that a task with catch-up owes, the oldest
# first: each time of the schedule after the last run, but at most as many as
# catch-up tells. Prints nothing when catch-up is off.
owed() {
    _last=$(cat "$1/.afk/last-run" 2> /dev/null)
    [ -n "$_last" ] || return
    next_time "$(setting "$1" schedule "")" "$_last" "$now" | tail -n "$(catch_up "$1")"
}

# Prints the epoch when a task became due, and fails when it is not due. A
# task with no last run is due now, if its schedule is valid. If a task cannot
# run through several times of the schedule, it runs only once when it can.
# With catch-up, it is due for the oldest run that it owes.
due_since() {
    _schedule=$(setting "$1" schedule "")
    [ -n "$_schedule" ] || return 1
    _last=$(cat "$1/.afk/last-run" 2> /dev/null)
    if [ -z "$_last" ]; then
        [ -n "$(next_time "$_schedule" "$now")" ] || return 1
        echo "$now"
        return 0
    fi
    if [ "$(catch_up "$1")" -gt 0 ]; then
        _next=$(owed "$1" | head -n 1)
    else
        _next=$(next_time "$_schedule" "$_last")
    fi
    [ -n "$_next" ] && [ "$_next" -le "$now" ] && echo "$_next"
}

# }}}

# {{{ Log

# Writes a line to the log of a task and to the journal.
#
# A skip or wait line with the same reason as the last line of the log stays
# out of the log, so that a task that waits for hours does not fill it. The
# reason is the text before the first colon.
log() {
    mkdir -p "$1/.afk"
    _line=$(printf '%s %-5s %s' "$(clock "$(date +%s)")" "$2" "$3")
    echo "$(basename "$1"): $2 $3"
    case $2 in
        skip | wait)
            _key="$2 ${3%%:*}"
            _last_key=$(tail -n 1 "$1/.afk/log" 2> /dev/null | awk '{ word = $3; $1 = $2 = $3 = ""; sub(/^ +/, ""); split($0, part, ":"); print word " " part[1] }')
            [ "$_key" = "$_last_key" ] && return
            ;;
    esac
    printf '%s\n' "$_line" >> "$1/.afk/log"
}

# }}}
