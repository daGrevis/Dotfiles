# afk

## Purpose

afk runs tasks on a schedule while you are away. A timer starts a runner each minute: a systemd timer on Linux, and a launchd agent on macOS. The runner finds the tasks that are due, and starts them.

Each task is a directory with a `prompt.md` that you write. Its `mode` tells what does the work:

- `shell`, the default: your script `prompt.sh`.
- `claude`: Claude Code, with your Claude subscription.
- `codex`: Codex, with your ChatGPT subscription.

`claude` and `codex` are the agent modes. The agent runs in a container, and only while the usage limits of its subscription leave a share for you. It keeps its scripts, data, notes and findings in the task directory. Thus each run can continue and improve the work of the run before it.

## Commands

### All systems

- Show each task, if it is due or active, and the result of its last run, with no run: `afk status`. For the agent modes, it also shows the usage, if the usage limits let each task run, and the number of open findings.
- Run one task now, also with `enabled: false`, and wait for its end: `afk run <task>`. In the shell mode, it then shows the output. In the agent modes, the usage limits do not stop the start, but they can stop the run.
- Stop the active run of a task: `afk stop <task>`. In the agent modes, the runner then stops the container and commits the work of the run, in some seconds.

The timer starts `afk tick` each minute, while the machine is on. A tick starts each due shell task in the background and does not wait for it. Thus a long run does not delay the other tasks. A task never has two runs at the same time. While a run is active, the ticks skip its task.

In each agent mode, one task runs at a time, and a tick starts at most one task. A claude task and a codex task can run at the same time, because each one uses its own subscription.

### Linux

- Start the timer now and at each login: `systemctl --user enable --now afk.timer`
- Stop the ticks: `systemctl --user stop afk.timer`
- Read the log of the runner itself: `journalctl --user -u afk`

User units start at login, and `loginctl enable-linger` makes them start at boot. A stop of `afk.service` does not stop the runs. Each run ends at its `timeout`, or at `afk stop`.

The agent modes need Docker, and your user must be able to use it with no `sudo`.

### macOS

The timer is the launchd agent `org.nix-community.home.afk`. home-manager starts it, and it runs while you are logged in and the Mac is awake.

- Stop the ticks, until the next login: `launchctl bootout gui/$(id -u)/org.nix-community.home.afk`
- Start the ticks again: `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/org.nix-community.home.afk.plist`
- Read the errors of the runner itself: `~/Library/Logs/afk.log`

The scripts get the `PATH` of the agent, with the programs of the Nix profile and of Homebrew.

The agent modes need Docker Desktop. The image is a Linux program, so the Mac cannot build it. After a change of the image, the next agent run builds it in a `nixos/nix` container, in some minutes. The Docker volume `afk-build-<tag>` keeps the Nix store of that container, where `<tag>` is the tag of the `nixos/nix` image.

## Tasks

### Files

All tasks are in `~/afk/` on this machine. In the agent modes, each task directory is a git repository. Before each run, the runner commits your own edits. After each run, it commits all changes of the run.

```
~/afk/
  config                     you: global defaults, same keys as the frontmatter
  .afk/                      runner: the state of the agent modes
  <task>/
    prompt.md                you: settings, and the prompt or a description
    prompt.sh                you, shell mode: the script of the task
    CLAUDE.md                you, optional: more instructions for claude
    .claude/settings.json    you, optional: permissions of claude
    AGENTS.md                you, optional: more instructions for codex
    notes.md                 agent: memory for the next run, questions for you
    output/INDEX.md          agent: findings with status
    .afk/last-run            runner: time of the last run
    .afk/log                 runner: one line per decision
    .afk/runs/<time>.*       runner: output of each run
    .afk/lock                runner: the lock of the active run
    ...                      prompt.sh or the agent: scripts, data and results
```

A shell run starts `bash prompt.sh` in the task directory, with no input. An exit status of 0 gives the result `ok`, as "Log" shows. The output goes to `.afk/runs/<time>.log`.

An agent run sends the text of `prompt.md` after the frontmatter as the prompt. The output of claude goes to `.afk/runs/<time>.json`, and the output of codex to `.afk/runs/<time>.jsonl`, one event per line. The errors of the agent go to `.afk/runs/<time>.err`, if there are any.

### Settings

`prompt.md` starts with the settings of the task in frontmatter. In the shell mode, the runner does not read the text after the frontmatter, and the text is for humans.

```
---
schedule: hourly
timeout: 1m
---
# Uptime

Shows the uptime of this machine each hour.
```

```
---
mode: codex
schedule: 08..20/3:00
priority: 10
---
Your instructions for codex ...
```

`~/afk/config` can hold the same keys, one `key: value` per line, as global values for all tasks. A global `model` applies to the tasks of the two agent modes, so set the model in each task.

The keys of all modes are:

- `schedule`: required. See "Schedule syntax". In the agent modes, the schedule gives only how often a task can run, and "Usage limits" give when.
- `enabled`: `false` stops the task. The default is `true`. An agent does not change it, but it can propose a stop in `notes.md`.
- `mode`: `shell`, `claude` or `codex`. The default is `shell`.
- `timeout`: the hard limit of one run, for example `30s`, `20m` or `1h`. A number with no unit is minutes. The default is `10m` in the shell mode and `20m` in the agent modes. In the shell mode, `0` gives no limit. At the limit, the script gets `SIGTERM`, and 10 seconds later `SIGKILL`. In the agent modes, the runner stops the container. A claude task with a timeout of more than 7 hours 55 minutes never runs, because the access token of claude lives at most 8 hours.

The keys of the agent modes are:

- `priority`: an integer. When more than one task of a mode is due, the task with the highest number runs. The default is 0.
- `model`: for example `sonnet` or `claude-opus-5-5` for claude, and `gpt-6.2-sol` for codex. Do not use Haiku, because auto mode refuses it and the run then gets no tools. The default is `model` from your `~/.claude/settings.json` or `~/.codex/config.toml`.
- `effort`: for example `low`, `medium` or `high`. The default is `high`.
- `reserve`: the share of the 5h window that the tasks leave for you. It is a list of `HH:MM=value` entries with spaces between them. Each value from 0 to 1 applies from its time until the next entry. The default is `01:00=0 09:00=0.5 15:00=0.8 23:00=0.5`.
- `max_week_pace`: the used share of the week can be at most this value multiplied by the elapsed share of the week. The default is 1.0. Thus the tasks spread their usage over the week, and they stop in a week when you work much.
- `min_free_week`: the share of the week that the tasks always leave for you. The default is 0.3.
- `env`: names of variables from `~/.env` on the host, with spaces between them, for example `GMAIL_ADDRESS GMAIL_APP_PASSWORD`. The container gets each one with its value. `NAME=OTHER` gives the container `NAME` with the value of `OTHER`, for example `GH_TOKEN=GH_TOKEN_READ_ONLY`. "Isolation" tells the risk.
- `mounts`: host directories or files for the container of the task, with spaces between them. Each one ends with `:ro` (read-only, the default) or `:rw`, for example `~/Code/project:ro`. The container gets each one at the same path, and it cannot see other host files. On macOS, Docker Desktop can mount only the directories in its file sharing settings, for example `/Users`. The prompt must say what the agent can do with each one. Do not mount secrets, because "Isolation" tells the risk.

### Schedule syntax

The schedule uses the systemd `OnCalendar` syntax, for example `*:*` (each minute), `*:0/5` (each 5 minutes), `hourly`, `08..20/3:00` or `Mon..Fri 09:00`. `lib.sh` reads it with awk, so that macOS needs no systemd. On Linux, `systemd-analyze calendar --iterations=5 '<expression>'` shows the next 5 times.

`lib.sh` reads these parts of the syntax:

- The weekdays, the date as `Y-M-D` or `M-D`, and the time as `H:M` or `H:M:S`.
- Lists such as `1,15`, ranges such as `1..5`, and repetitions such as `0/15` or `8..20/3`.
- The shorthands `minutely`, `hourly`, `daily`, `weekly`, `monthly`, `quarterly`, `semiannually` and `yearly`.

It does not read `~` (the last days of a month), time zones or timestamps. It ignores the seconds, because the runner starts only once per minute. `afk status` tells when it cannot read a schedule.

A task with no last run runs at the next tick. If the machine is off or asleep through several times of the schedule, the task runs only once after it wakes.

### Log

`.afk/log` has one line for each start and end of a run, and for each skip. A shell task:

```
2026-12-01 15:00 run   due since 2026-12-01 15:00
2026-12-01 15:00 end   ok, 1s
2026-12-01 16:00 run   due since 2026-12-01 16:00
2026-12-01 16:01 skip  running: the last run is active
2026-12-01 16:10 end   timeout, 10 min
2026-12-01 17:00 run   manual
2026-12-01 17:00 end   failed: exit 3, 0s
```

In the agent modes, the log also has each decision of the runner while the task is due, with the reason and the 5h and week numbers:

```
2026-10-29 14:00 skip  5h limit: 42% free, needs 60%, reserve 50%
2026-10-29 14:00 wait  other-task runs first: priority 20
2026-10-29 14:15 run   5h 61% free, reserve 50%, week 55% free, week used 45% of pace 47%
2026-10-29 14:24 end   watchdog: 5h 48% free, reserve 50%, 9 min
2026-10-30 03:15 run   5h 100% free, reserve 0%, week 52% free, week used 48% of pace 49%
2026-10-30 03:33 end   ok, 18 min, 23 turns
```

The result `interrupted` shows a run that stopped before its end line, for example at a shutdown, or an agent run that `afk stop` stopped. `afk stop` gives a shell run the result `failed: exit 143`. A skip or wait line with the same reason as the line before it stays out of the log.

The files of a shell task that runs each minute must not fill the disk. Thus `.afk/runs/` of a shell task keeps only the output that is not empty, of the last 100 runs. The log keeps at least its last 1000 lines.

## Agents

### Isolation

Each agent run is a Docker container of the image of `afk-image.nix`, with claude and codex. The container gets only these parts of the host:

- The task directory, at the same path, as the working directory.
- The `mounts` and the `env` of the task.
- The access token of the subscription, but never the refresh token.

It does not get your home directory, your SSH agent, the Docker socket, or your settings of claude and codex. Thus your hooks, `CLAUDE.md` and output style do not apply. The runs get none of your writing rules, so each task prompt must say how the agent writes its findings.

claude runs in auto mode, which stops risky actions. codex runs with no sandbox and no approvals, because the container is the sandbox. Thus nothing stops a risky action of codex in the container. Git shows each change after the run.

The network is open. A web page that the task reads can tell the agent to send the access token, the task files, the mounts and the `env` values to any host. Such an instruction can also stay in `notes.md` or in a script for the next runs.

The agent gets its tools only through `nix-shell`. A Docker volume keeps the Nix store of the image for all tasks, as a cache.

The runner gives the agent the rules of a run in a brief, `brief.md` next to `afk.sh`. claude gets the brief with `--append-system-prompt`, and codex as `developer_instructions`. claude also loads the `CLAUDE.md` and `.claude/settings.json` of the task, and codex loads its `AGENTS.md`.

### Usage limits

A run of an agent mode starts only when all of these are true:

- The free share of the 5h window is at least the `reserve` plus 0.1.
- The free share of the week is at least `min_free_week`.
- The used share of the week is at most `max_week_pace` multiplied by the elapsed share of the week.
- The access token stays valid for the `timeout` plus 5 minutes, because the container cannot refresh it.

The `reserve` of a task is its highest value from now until the 5h window resets. When more than one task of a mode is due, the order is the highest `priority` first, then the oldest last run. The first task with an open gate runs.

During a run, the watchdog reads the usage each 5 minutes. It stops the run when the free share of the 5h window goes below the `reserve`, or the free share of the week below `min_free_week`. With a `reserve` of 0, a run can reach the hard limit of the 5h window. Its result is then `limit`, and it does not count as a run, so that the task runs again after the reset.

A tick reads the usage endpoint only when a task of the mode is due. The endpoint answers 429 after a few calls in a short time. Thus after a tick that runs no task, the ticks of the mode wait 5 minutes before they read the usage again.

An account with no 5h and no week limits, for example an Enterprise account of claude that pays for its usage, or a Business workspace of codex with unlimited credits, has no gate. Each task then runs when it is due, and `reserve`, `max_week_pace` and `min_free_week` do not apply. Only `timeout` stops a run.

The agent refreshes its access token only when it runs. Thus, when the token in the credentials is expired, a tick starts a short run of the agent on the host, which refreshes it. The run costs few tokens, but it can start a 5h window. The access token of claude lives 8 hours, and the access token of codex 10 days. The credentials of claude are in the Keychain on macOS and in `~/.claude/.credentials.json` on Linux. The credentials of codex are in `~/.codex/auth.json`. If the refresh token is also expired, run `codex login` or `claude` and log in again.

### Findings

The agent writes each finding as one file in `output/`, for example `output/0007-<slug>.md`. Each file ends with a `## Response` heading for your answer. The next run distills the answer into `notes.md`, as "Notes" tells, and changes its method.

`output/INDEX.md` has one line per finding with its status: `open` (no answer), `answered` (the agent read the answer) or `updated` (the agent changed the finding after the answer).

### Notes

`notes.md` is the memory of a task. It holds only the current state, so that it does not grow with each run. The git history keeps each earlier version. The runner tells each run the word count, and the run keeps the file under 1500 words.

The file has these parts, in this order:

- `## What the user wants`: the rules that the agent distilled from all your answers. Each rule gives its source in short, for example `(0040, Q03)`.
- `## Method`: how the agent does the work now, and what it learned about its tools and sources.
- `## Last run`: what the last run did and found. Each run replaces it.
- `## Plan`: the next steps.
- `## Questions`: at most 5 questions and proposals for you, each with a name such as `Q07`.
- `## Response`: your answers. Answer a question by its name.

Your answers are the text under `## Response` in `notes.md` and in the findings, and each other channel that a task adds. The runner commits your edits before each run and tells the run which files you changed. The run distills each new answer into `## What the user wants`. It adds a rule, makes a rule more exact, or replaces a rule that the answer contradicts. It writes a vague answer as its best reading, with a question. Then it removes your answers from `notes.md`, but not from the findings.
