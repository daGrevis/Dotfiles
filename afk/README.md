# afk

## Purpose

afk runs tasks on a schedule while you are away. A timer starts a runner each minute: a systemd timer on Linux, and a launchd agent on macOS. The runner finds the tasks that are due, and starts them.

Each task is a directory with a `prompt.md` and a script `prompt.sh` that you write. The script does the work. It can call `sbox`, which runs claude or codex in a container, as "Agent calls" tells. Thus a script can first check if there is work, and start an agent only when there is.

## Commands

### All systems

- Show each task, if it is due or active, the result of its last run and its open findings, with no run: `afk status`.
- Run one task now, also with `enabled: false`, and wait for its end: `afk run <task>`. It then shows the output.
- Stop the active run of a task: `afk stop <task>`. Each `sbox` of the run then stops its container, in some seconds.

The timer starts `afk tick` each minute, while the machine is on. A tick starts each due task in the background and does not wait for it. Thus a long run does not delay the other tasks. A task never has two runs at the same time. While a run is active, the ticks skip its task. The runs of different tasks can be parallel.

### Linux

- Start the timer now and at each login: `systemctl --user enable --now afk.timer`
- Stop the ticks: `systemctl --user stop afk.timer`
- Read the log of the runner itself: `journalctl --user -u afk`

User units start at login, and `loginctl enable-linger` makes them start at boot. A stop of `afk.service` does not stop the runs. Each run ends at its `timeout`, or at `afk stop`.

### macOS

The timer is the launchd agent `org.nix-community.home.afk`. home-manager starts it, and it runs while you are logged in and the Mac is awake.

- Stop the ticks, until the next login: `launchctl bootout gui/$(id -u)/org.nix-community.home.afk`
- Start the ticks again: `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/org.nix-community.home.afk.plist`
- Read the errors of the runner itself: `~/Library/Logs/afk.log`

The scripts get the `PATH` of the agent, with the programs of the Nix profile and of Homebrew.

## Tasks

### Files

All tasks are in `~/afk/` on this machine.

```
~/afk/
  config                     you: global defaults, same keys as the frontmatter
  <task>/
    prompt.md                you: settings, and a description of the task
    prompt.sh                you: the script of the task
    *.md                     you, optional: prompts for sbox
    CLAUDE.md                you, optional: more instructions for claude
    .claude/settings.json    you, optional: permissions of claude
    AGENTS.md                you, optional: more instructions for codex
    notes.md                 agent: memory for the next run, questions for you
    output/INDEX.md          agent: findings with status
    .git/                    runner: the history of your edits and of the runs
    .afk/brief.md            runner: the rules of the run, for sbox
    .afk/last-run            runner: time of the last run, or with catch-up, the
                             time of the schedule that the last run was for
    .afk/next-try            runner: time of the next try after an exit 75
    .afk/log                 runner: one line per decision
    .afk/runs/<time>.log     runner: output of each run
    .afk/lock                runner: the lock of the active run
    ...                      prompt.sh or the agent: scripts, data and results
```

A run starts `bash prompt.sh` in the task directory, with no input. An exit status of 0 gives the result `ok`, as "Log" shows, and 75 gives a skip, as "Retries" tells. The output goes to `.afk/runs/<time>.log`.

### Settings

`prompt.md` starts with the settings of the task in frontmatter. The runner does not read the text after the frontmatter. The text is for humans, or it is a prompt that `prompt.sh` gives to `sbox`, which removes the frontmatter.

```
---
schedule: hourly
timeout: 1m
---
# Uptime

Shows the uptime of this machine each hour.
```

`~/afk/config` can hold the same keys, one `key: value` per line, as global values for all tasks. The keys are:

- `schedule`: required. See "Schedule syntax".
- `enabled`: `false` stops the task. The default is `true`. An agent does not change it, but it can propose a stop in `notes.md`.
- `catch-up`: how many missed runs stay owed, as "Catch-up" tells. The default is `0`, which is off.
- `timeout`: the hard limit of one run, with all agent calls in it, for example `30s`, `20m` or `1h`. A number with no unit is minutes. The default is `10m`, so set a larger value for a task that calls an agent. `0` gives no limit. At the limit, the run gets `SIGTERM`, and 10 seconds later `SIGKILL`.

### Schedule syntax

The schedule uses the systemd `OnCalendar` syntax, for example `*:*` (each minute), `*:0/5` (each 5 minutes), `hourly`, `08..20/3:00` or `Mon..Fri 09:00`. `lib.sh` reads it with awk, so that macOS needs no systemd. On Linux, `systemd-analyze calendar --iterations=5 '<expression>'` shows the next 5 times.

`lib.sh` reads these parts of the syntax:

- The weekdays, the date as `Y-M-D` or `M-D`, and the time as `H:M` or `H:M:S`.
- Lists such as `1,15`, ranges such as `1..5`, and repetitions such as `0/15` or `8..20/3`.
- The shorthands `minutely`, `hourly`, `daily`, `weekly`, `monthly`, `quarterly`, `semiannually` and `yearly`.

It does not read `~` (the last days of a month), time zones or timestamps. It ignores the seconds, because the runner starts only once per minute. `afk status` tells when it cannot read a schedule.

A task with no last run runs at the next tick. If the machine is off or asleep through several times of the schedule, the task runs only once after it wakes. "Catch-up" tells how to change that.

### Catch-up

With `catch-up: 7`, a task owes one run for each time of the schedule that it missed, but at most the 7 newest. The runner starts the owed runs one after the other, the oldest first. Thus the schedule sets the amount of work, and not the hour of it. `afk status` shows the number of owed runs.

- Each time with no run counts as missed. For example, the machine was off or asleep, the gate of `sbox` was closed, or the task was disabled.
- A run stays owed when its script exits with 75, or when its result is `interrupted`.
- Each other end of a run counts as done, also a failure, a timeout or `afk stop`. Thus a broken script does not loop.
- `afk run` counts as one owed run.
- If the machine sleeps during a run, the run can hit its timeout at the wake, and then it counts as done.

Set it only for a task that gives `--gate` to `sbox`. With no gate, nothing limits the owed runs.

### Log

`.afk/log` has one line for each start and end of a run, and for each skip:

```
2026-12-01 15:00 run   due since 2026-12-01 15:00
2026-12-01 15:00 end   ok, 1s
2026-12-01 16:00 run   due since 2026-12-01 16:00
2026-12-01 16:01 skip  running: the last run is active
2026-12-01 16:10 end   timeout, 10 min
2026-12-01 17:00 run   manual
2026-12-01 17:00 end   failed: exit 3, 0s
2026-12-01 18:00 skip  claude: 5h limit: 42% free, needs 60%, reserve 50%
2026-12-01 19:00 run   due since 2026-12-01 18:00
2026-12-01 19:10 end   stopped: claude: watchdog: 5h 48% free, reserve 50%, 10 min
```

The result `interrupted` shows a run that stopped before its end line, for example at a shutdown. `afk stop` gives the result `failed: exit 143`. The result `stopped` shows an exit status of 75 after a minute or more, as "Retries" tells. A skip line with the same reason as the line before it stays out of the log. The reason is the text before the first colon.

The files of a task that runs each minute must not fill the disk. Thus `.afk/runs/` keeps only the output that is not empty, of the last 100 runs. The log keeps at least its last 1000 lines.

### Retries

A script exits with 75 when it cannot do its work now. For example, `sbox` exits with 75 when its gate is closed, when the agent hits its usage limit, or when the watchdog stops the agent. With `set -e`, the script then also exits with 75.

After an exit status of 75, the run does not count. The runner restores the time of the last run, and the task tries again 5 minutes later. The log gets a skip line in place of the run line, with the last line of the output as the reason. After a run of a minute or more, the log keeps the run line and gets an end line, because the run did a part of its work. Thus the script must keep its state until the work is done. For example, it marks a pull request as reviewed only after the review.

## Agents

### Agent calls

`prompt.sh` calls `sbox claude` or `sbox codex`, which runs the agent in a container and prints its answer. The header of `sh/sh/sbox.sh` tells its options, the isolation and the usage limits. Give `--gate` to each call that must leave a share of the usage limits for you. A script can call `sbox` more than one time, also in parallel.

The containers get none of your settings of claude and codex. Thus your hooks, `CLAUDE.md` and output style do not apply, and each prompt must say how the agent writes.

### Brief file

Before each run, the runner writes the rules of an unattended run to `.afk/brief.md`, from `brief.md` next to `afk.sh`. Give it with `--system .afk/brief.md` to the call that keeps the memory of the task. The brief tells the agent the time of the last run and of the next run, the files that you changed, and the rules for `notes.md` and the findings.

### Commits

Each task directory is a git repository. If it is not one, the runner runs `git init` in it at the start of a run, and adds `.afk/` to `.git/info/exclude`. The runner commits your edits before each run, and the changes of the run after it, all except `.afk/`. Thus the history shows which edits are yours and which are from a run. It also keeps each earlier version of `notes.md`, as "Notes" tells.

A run that changes no files makes no commit. The brief names each file that you changed after the last commit of a run. Thus your edits stay in the brief until a run changes files, for example after a skip, or after a run with no agent call. If you edit a file while a run is active, the commit of the run holds your edit.

### Findings

The agent writes each finding as one file in `output/`, for example `output/0007-<slug>.md`. Each file ends with a `## Response` heading for your answer. The next run distills the answer into `notes.md`, as "Notes" tells, and changes its method.

`output/INDEX.md` has one line per finding with its status: `open` (no answer), `answered` (the agent read the answer) or `updated` (the agent changed the finding after the answer).

### Notes

`notes.md` is the memory of a task. It holds only the current state, so that it does not grow with each run. The git history keeps each earlier version. The brief tells each run the word count, and the run keeps the file under 1500 words.

The file has these parts, in this order:

- `## What the user wants`: the rules that the agent distilled from all your answers. Each rule gives its source in short, for example `(0040, Q03)`.
- `## Method`: how the agent does the work now, and what it learned about its tools and sources.
- `## Last run`: what the last run did and found. Each run replaces it.
- `## Plan`: the next steps.
- `## Questions`: at most 5 questions and proposals for you, each with a name such as `Q07`.
- `## Response`: your answers. Answer a question by its name.

Your answers are the text under `## Response` in `notes.md` and in the findings, and each other channel that a task adds. The runner commits your edits before each run and tells the run which files you changed. The run distills each new answer into `## What the user wants`. It adds a rule, makes a rule more exact, or replaces a rule that the answer contradicts. It writes a vague answer as its best reading, with a question. Then it removes your answers from `notes.md`, but not from the findings.
