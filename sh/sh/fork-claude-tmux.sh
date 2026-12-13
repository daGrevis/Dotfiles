#!/bin/sh

# Opens a new window right after the window of the given pane, with a fork of
# the Claude session that runs in that pane. Meant for M-t in .tmux.conf, which
# runs this instead of new-window when the pane runs claude.
#
# The fork has all of the session up to now under a new session id, and the
# original goes on unchanged, so one context can take two questions that do
# not see each other. Opening the fork sends no prompt. Its first prompt starts
# with the same messages as the next prompt of the original, so both read them
# from the prompt cache while it is warm.
#
# update-claude-status-tmux.sh keeps the session id in @claude_session_id.
#
# The command is typed into the shell of the window instead of being the
# command of the window, so that the shell stays when claude quits, like in any
# other window. The space before it keeps it out of the history, see
# HIST_IGNORE_SPACE in .zshrc. claude keeps its sessions per directory, so the
# window opens in the directory that claude runs in.

pane=$1

session_id=$(tmux show-options -pqv -t "$pane" @claude_session_id)
# The id is typed into a shell, so it must be nothing but a UUID.
case $session_id in
    '' | *[!0-9a-f-]*) exit 1 ;;
esac

# new-window takes a window and not a pane, and says "can't specify pane here".
window=$(tmux display-message -p -t "$pane" '#{window_id}')
cwd=$(tmux display-message -p -t "$pane" '#{pane_current_path}')

# claude writes the transcript of a session with its first prompt, and before
# that --resume says "No conversation found with session ID". There is nothing
# to fork then, so M-t opens a plain window, like in a pane without claude.
if ! ls "$HOME"/.claude/projects/*/"$session_id.jsonl" > /dev/null 2>&1; then
    tmux new-window -a -t "$window" -c "$cwd"
    exit 0
fi

new_pane=$(tmux new-window -a -t "$window" -c "$cwd" -P -F '#{pane_id}') || exit 1
cmd=" claude --resume $session_id --fork-session"
# claude.sh starts claude in a temporary directory in claude-home when it
# starts in ~, so the shell goes back to ~ when the fork quits.
case $cwd in
    */claude-home-"$(id -u)"/*) cmd="$cmd; cd ~" ;;
esac
tmux send-keys -t "$new_pane" "$cmd" Enter
