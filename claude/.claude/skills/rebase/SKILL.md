---
name: rebase
description: Find the base branch of the current branch, fetch it from origin, and rebase onto it. Solve the conflicts without the user, and ask only when the correct result is not clear. Never push. Runs only when the user types /rebase.
---

# Rebase

## Permission

The request for this skill is the explicit permission to fetch, rebase, and commit the
conflict resolutions. It overrides a general rule to never commit, for this one rebase.

## Steps

1. Run `git status`. If `HEAD` is detached, or a merge, rebase or cherry-pick is in
   progress, tell the user and stop.
2. Find the base branch. Use the first of these that gives an answer:
   - The branch that the user names.
   - The base of the open PR: `gh pr view --json baseRefName,state`.
   - The default branch: `git ls-remote --symref origin HEAD`. If
     `git log --oneline --decorate origin/<default>..HEAD` shows a different origin branch
     below `HEAD`, the branch can be stacked. Ask which of the two is the base.
3. Run `git rev-parse HEAD` and keep the hash as `<old>`.
4. Run `git fetch origin <base>`. If it fails, show the output and stop.
5. Run `git -c merge.conflictStyle=zdiff3 rebase --autostash origin/<base>`.
6. Solve each conflict. See "Conflicts".
7. If there were conflicts, run `git range-diff origin/<base> <old> HEAD` to make sure that
   no change is lost. Run tests or a type check only if you are not sure that a resolution
   works, and only for the code that it touches.
8. Report the base, `<old>`, how you solved each conflict in one line, and each commit that
   the rebase dropped.

## Conflicts

1. Find why each side made its change: `git show REBASE_HEAD` for the commit of the user,
   and `git log -p <old>..origin/<base> -- <path>` for the base.
2. Edit the file so that it keeps the intent of both sides. Change nothing else.
3. Run `git diff --check`, then `git add <path>` for each solved file.
4. Run `GIT_EDITOR=true git -c merge.conflictStyle=zdiff3 rebase --continue`.

Know these cases:

- The sides are swapped in a rebase: `--ours` is the base, `--theirs` is the commit of the
  user. Take one full side only if the other has nothing to keep.
- For a lock file or a generated file, take the version of the base and generate it again.
- If the base already has the full change of the commit, run `git rebase --skip`.
- `rerere` can fill in an old resolution with no markers. Read it before you stage it.

Ask the user only if the two sides contradict each other, or if the resolution must drop a
change that one side made on purpose. Give what each side wants and the option that you
recommend. Leave the rebase in progress, and continue it after the answer.

## Rules

- Never push, and never create or switch a branch.
- Never run `git rebase --abort` without an answer from the user.
- If the autostash does not apply at the end, tell the user that the changes are in
  `git stash list`, and stop.
- If a hook or the signature fails, show the output and stop. Never use `--no-verify` or
  `--no-gpg-sign`.
