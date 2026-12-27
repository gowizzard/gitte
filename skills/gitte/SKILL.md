---
name: gitte
description: Use the gitte CLI for everyday Git work in a repository - status, log, diff, commit, push, pull, fetch, switch, merge, stash, discard - and to show changes to the person. Use whenever gitte is installed and the task is to inspect, commit, push or pull changes, switch or merge branches, or show someone a diff.
---

# Gitte

`gitte` is a Git client for the terminal. Every action of its interface is also a command without an interface, with JSON output and plain error messages. Prefer it over raw `git` for the actions below. Check once with `gitte --version`; if it is missing, use `git`.

## When to use it

- You need to know the state of a repository: what changed, which branch, how far from the remote, whether a merge is stuck.
- You commit, push, pull or fetch, switch or create a branch, merge, or set changes aside.
- You finished a change and the person should look at it: `gitte show`.
- You want to point the person at a commit in their open gitte: `gitte select`.

Use `git` instead for history rewriting, tags, blame, cherry-picks, remotes and configuration, and whenever `gitte` is not installed.

## Rules

- Pass `--json` to every command except `gitte show` and read the result from stdout. A failed command prints `{"ok": false, "error": "..."}` and exits with status 1. The error says what to do next, so act on it instead of retrying.
- Never start the interface (`gitte` without a command) yourself. It is for the person.
- Use `-C PATH` to work in another repository instead of changing directory.
- Paths are relative to the root of the repository, as `gitte status` prints them.
- `gitte discard` cannot be undone and `gitte delete` removes a branch. Run them only when the person asked for it.
- Run `gitte COMMAND --help` when you need the exact options. Do not guess flags.

## Read

| Command | Result |
|---|---|
| `gitte status --json` | Branch, head, distance to the remote, stashes, merge state, conflicts and changes |
| `gitte log -n 20 --json` | The newest commits of all branches |
| `gitte log --search "TEXT" --json` | Commits with TEXT in the message, the author or a branch name, or whose id starts with TEXT |
| `gitte branches --json` | Worktrees, local branches and branches that exist only on the remote |
| `gitte diff --json` | Changed files with added and deleted lines; without `--json` the patch |
| `gitte diff REVISION` | The patch of a commit or a range such as `main..feature` |

Start with `gitte status --json`. It answers most questions in one call.

## Write

| Command | Effect |
|---|---|
| `gitte commit -m "MESSAGE" --json` | Commit all uncommitted changes, including new files |
| `gitte commit -m "MESSAGE" PATH... --json` | Commit only these files |
| `gitte commit --amend [-m "MESSAGE"] --json` | Add to the last commit, only while it is not pushed |
| `gitte push --json` | Push the current branch, sets the upstream when there is none |
| `gitte pull --json` | Pull the current branch; `--merge` when both sides have new commits |
| `gitte fetch --json` | Ask the remotes for new commits without changing anything |
| `gitte switch BRANCH --json` | Switch to a branch, also one that exists only on the remote |
| `gitte switch -c BRANCH [START] --json` | Create a branch and switch to it |
| `gitte merge BRANCH --json` | Merge a branch into the current one |
| `gitte stash [-m NAME] --json` | Set all changes aside, including new files |
| `gitte stash apply [INDEX] --json` | Bring a stash back and remove it |
| `gitte abort --json` | Abort a merge that stopped at conflicts |
| `gitte revert REVISION --json` | Undo a commit with a new commit; fails and changes nothing when later commits touched the same lines |
| `gitte worktree add BRANCH [PATH] --json` | Open a branch in a second folder next to the repository; the result has its `path` |
| `gitte worktree remove PATH\|BRANCH --json` | Remove that folder, the branch stays; refused while it has uncommitted changes |

To take back a commit that is already pushed, use `gitte revert`. Use a worktree when you need a second branch checked out without disturbing the files the person is working on, and work in it with `-C PATH`.

There is no staging step: name the files in `gitte commit` when only some of them belong in the commit. Hooks and signing apply as in the shell, and no editor is started.

## Conflicts

When a pull or merge stops, `gitte status --json` has `"merging": true` and lists the files under `conflicts`. Resolve the markers in those files, check that `conflicts` is empty, then finish with `gitte commit -m "MESSAGE" --json`. Use `gitte abort --json` to go back to the state before.

## Show the person

- `gitte show` shows the uncommitted changes, `gitte show REVISION` a commit or range. Inside Rex it opens a floating pane and returns at once. Use it when the person should look at what you changed.
- `gitte select REVISION` makes every open gitte for this repository select that commit, so the person sees which one you mean.
- An open gitte reloads by itself after `gitte commit`, `gitte push` and `gitte pull`. After changes made another way, run `gitte reload`.

## Typical flow

```sh
gitte status --json
gitte diff --json
gitte commit -m "fix: round totals to cents" --json
gitte push --json
```
