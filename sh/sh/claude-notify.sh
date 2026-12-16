#!/usr/bin/env bash
# Claude Code Stop/Notification hook — notifies when Claude needs attention.
# Shows response duration when Claude finishes.
# Shows "Waiting for input..." only for permission prompts.
# Paired with a UserPromptSubmit hook that writes a timestamp to /tmp/.claude-prompt-start.
# Receives JSON on stdin with hook_event_name and transcript_path.
#
# User-input pauses must not count toward the reported duration (the CLI's
# "Cooked for" resets when the user responds, not when Claude asks). Two cases:
#  - Permission prompts: no hook fires on approval, so a permission_prompt drops
#    a pause marker and the first PostToolUse afterwards (the approved tool ran
#    => user is back) restamps the start.
#  - Input tools (AskUserQuestion, ExitPlanMode): these block on the user and
#    don't emit a permission_prompt; their PostToolUse fires on answer, so we
#    restamp the start by tool name.

input=$(cat)
event=$(echo "$input" | jq -r '.hook_event_name // empty')
sid=$(echo "$input" | jq -r '.session_id // empty')

start_file="/tmp/.claude-prompt-start-${sid:-default}"
pause_file="/tmp/.claude-prompt-pause-${sid:-default}"
agent_tasks_file="/tmp/.claude-agent-tasks-${sid:-default}"

# Subagent/Task completions fire the same Stop hook, just with
# hook_event_name rewritten to SubagentStop — skip so only the top-level
# agent's finish beeps, not every subagent.
if [ "$event" = "SubagentStop" ]; then
  exit 0
fi

# Claude resumed after waiting on the user: restamp the start so the away time
# isn't counted. Triggers on a pending permission pause, or on an input tool
# (AskUserQuestion/ExitPlanMode) completing. Mid-turn tools with no pause pending
# don't match, so they don't reset the clock.
if [ "$event" = "PostToolUse" ]; then
  # A background shell that a subagent starts shows in background_tasks of the
  # Stop input like one of the main agent, with no owner. Record its id, so
  # that the Stop below waits for it (the subagent resumes when it ends) but
  # not for a dev server of the main agent.
  task=$(echo "$input" | jq -r 'select((.agent_id // "") != "") | .tool_response.backgroundTaskId? // empty')
  [ -n "$task" ] && echo "$task" >> "$agent_tasks_file"

  tool=$(echo "$input" | jq -r '.tool_name // empty')
  if [ -f "$pause_file" ] || [ "$tool" = "AskUserQuestion" ] || [ "$tool" = "ExitPlanMode" ]; then
    date +%s > "$start_file"
    rm -f "$pause_file"
  fi
  exit 0
fi

session=""
description=""
if [ -n "$TMUX" ]; then
  session=$(tmux display-message -p '#{session_name}')
  description=$(tmux display-message -p '#{@description}')
fi

# The bundle id of Claude desktop, for its icon on macOS, see notify.sh.
sender=com.anthropic.claudefordesktop

# The icon of Claude names the app, so the title names the session: the name
# of the tmux session, then its description (prefix-.) in parentheses.
title=$session
if [ -n "$description" ]; then
  title="${title:+$title }($description)"
fi
title=${title:-claude}

notification_type=$(echo "$input" | jq -r '.notification_type // empty')

# Ignore non-permission Notification events — Stop hook handles completion.
if [ "$event" = "Notification" ] && [ "$notification_type" != "permission_prompt" ]; then
  exit 0
fi

# Compute elapsed time from the last prompt/approval event.
now=$(date +%s)
message="Done"
if [ -f "$start_file" ]; then
  start=$(cat "$start_file")
  elapsed=$((now - start))
  mins=$((elapsed / 60))
  secs=$((elapsed % 60))
  if [ "$mins" -gt 0 ]; then
    message="${mins}m ${secs}s"
  else
    message="${secs}s"
  fi
fi

if [ "$notification_type" = "permission_prompt" ]; then
  # Drop a pause marker; the next PostToolUse (after the user approves) restamps
  # the start. Restamping here would wrongly count the user's away time.
  echo "$now" > "$pause_file"
  nohup ~/sh/notify.sh "$title" "Waiting for input... ($message)" "$sender" > /dev/null 2>&1 &
else
  # Stop event. Turns the user never started end here too — a background task
  # completing, a scheduled wake-up, a subagent report — and the SubagentStop
  # guard above does not catch them, because the top-level agent is what stops.
  # UserPromptSubmit writes the start file and the previous Stop removed it, so
  # a missing start file means no prompt is outstanding. Stay silent.
  #
  # Background agents still run: the turn that started them ended, the work did
  # not. Stay silent and keep the start file, so that the Stop after the last
  # report notifies with the full duration.
  if echo "$input" | jq -e --arg ids "$(cat "$agent_tasks_file" 2>/dev/null)" \
    '(.background_tasks // []) | any(.type == "subagent" or .type == "workflow" or (.id as $id | $ids | split("\n") | index($id)))' > /dev/null; then
    exit 0
  fi
  rm -f "$agent_tasks_file"
  [ -f "$start_file" ] || exit 0

  # Clean up the start and pause files.
  rm -f "$start_file" "$pause_file"
  nohup ~/sh/notify.sh "$title" "$message" "$sender" > /dev/null 2>&1 &
fi
