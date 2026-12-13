#!/bin/sh

# Puts claude-usage output into the @claude_usage_5h and @claude_usage_7d tmux
# options, which .tmux.conf renders in the status bar, and redraws it. Meant
# for Claude's SessionStart hook: the numbers are stale until claude opens.
# After that update-claude-status-tmux.sh keeps them current, from what Claude
# reads off every response.
#
# One option per limit, so that a narrow status bar can drop the 7d limit and
# keep the 5h one. claude-usage.sh puts two spaces before "7d", which is where
# the line is cut.
#
# The limits belong to the account, so the options are global. The model,
# effort and context window belong to one conversation and are reported per
# pane by update-claude-status-tmux.sh.
#
# Unsets the options when the account has no such limits, so that the status
# bar leaves out those parts instead of drawing empty ones. A failed request
# (exit 2, usually a rate limited endpoint) leaves the last numbers up, because
# they are still roughly right and blinking out on every 429 is worse.

# Returns 1 when the request did not go through and the status bar has nothing
# to show, which is the one case that is worth another try.
#
# set-option redraws the status bar. See @part_name in .tmux.conf for why this
# does not run refresh-client.
update() {
    usage=$("$HOME/sh/claude-usage.sh" --tmux)
    status=$?
    case $status in
        0)
            tmux set-option -g @claude_usage_5h "${usage%%  7d *}" 2> /dev/null
            tmux set-option -g @claude_usage_7d "7d ${usage#*  7d }" 2> /dev/null
            ;;
        1)
            tmux set-option -gu @claude_usage_5h 2> /dev/null
            tmux set-option -gu @claude_usage_7d 2> /dev/null
            ;;
    esac
    [ "$status" = 2 ] && [ -z "$(tmux show-options -gqv @claude_usage_5h 2> /dev/null)" ] && return 1
    return 0
}

# A session that opens right after other claudes can find the endpoint rate
# limited. With no numbers from before, the status bar shows no limits at all
# until the first response, so this asks again a few times. The retries run in
# the background, because a hook must not hold up the session it starts.
if ! update; then
    (
        tries=0
        while [ "$tries" -lt 5 ]; do
            sleep 5
            update && break
            tries=$((tries + 1))
        done
    ) > /dev/null 2>&1 &
fi

# Never fail the hook itself.
exit 0
