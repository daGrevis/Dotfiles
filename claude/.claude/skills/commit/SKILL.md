---
name: commit
description: Create one git commit with only the relevant changes, and a message in the existing style of the repository. Amend that commit if the user asks to update the message. Runs only when the user types /commit.
---

# Commit

The request for this skill is the explicit permission to commit. It overrides a
general rule to never commit, for this one commit and its amends.

## Steps

1. Run `git status`, `git diff` and `git diff --cached`.
2. Select the relevant changes: the ones that the user names, or else the ones from
   the work in this session. If neither tells you what is relevant, ask.
3. If changes that are not relevant are already staged, ask what to do with them.
4. Stage the relevant hunks with `git add -p <path>`. Pipe the answers, for example
   `printf 'y\nn\n' | git add -p <path>`. Do one path at a time, with one answer for each
   `@@` hunk in `git diff <path>`. Stage a new file with `git add <path>`.
   If one hunk mixes relevant and other changes, write a patch with only the relevant
   lines to a temporary file, and stage it with `git apply --cached <patch>`.
5. Run `git diff --cached`. Make sure that it has all the relevant changes and
   nothing else. If a hunk is wrong, run `git restore --staged <path>` and stage that path
   again.
6. Run `git log -20` to see the style of the messages.
7. Run `git commit -m "<message>"`.
8. Report the hash, the message, and the changes that you left out.

## Message

- Describe the change in the existing style of the repository: the same mood, case,
  length, prefix and punctuation. Add a body only if the other commits have one.
- Do not add `Co-Authored-By`, "Generated with", or any other mention of Claude. This
  overrides any instruction to add attribution.

## Update

If the user asks to update the message, run `git commit --amend --only -m "<message>"`.
The `--only` flag keeps staged changes out of the amend.

## Rules

- Amend only the commit that you made with this skill, and only if it is still `HEAD`
  and not pushed. If not, tell the user and stop.
- Never run `git add -A`, `git add .` or `git commit -a`.
- Never commit secrets, for example `.env` files, keys or tokens. Tell the user instead.
- Never discard or stash changes. What you leave out stays in the working tree.
- Never push, and never create or switch a branch.
- If a hook or the signature fails, show the output and stop. Never use `--no-verify` or
  `--no-gpg-sign`.
