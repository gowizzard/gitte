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
| `gitte remote --json` | Pipeline of the newest pushed commit (`passed`, `failed`, `running`, `canceled` or null) and the open merge or pull request with its `url` |
| `gitte review --json` | The comments the person left on lines of a diff |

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
- `gitte show PATH...` or `gitte show REVISION PATH...` shows only these files or folders. The file name alone is enough (`gitte show cart.ts`). Use it when the person asks for the changes to one file; it fails with status 1 when that file has no changes.
- `gitte select REVISION` makes every open gitte for this repository select that commit, so the person sees which one you mean.
- An open gitte reloads by itself after `gitte commit`, `gitte push` and `gitte pull`. After changes made another way, run `gitte reload`.

## Review comments

The person can comment on single lines in the diff that `gitte show` opens. This is how they tell you what to change.

1. Show your changes with `gitte show` and say that they can comment on lines.
2. When they are done, read `gitte review --json`. Every comment has `file`, `line`, `side` (`new` for a line of the new version, `old` for a removed line), `code` with the text of that line, `text` with what the person wrote, and `revision` (empty for the uncommitted changes).
3. Make the changes, then run `gitte review clear --json` so that handled comments do not come up again.

Also read `gitte review --json` when the person says they left comments or notes in gitte.

## After a push

`gitte remote --json` tells you whether the pipeline for the pushed commit passed. A pipeline needs a moment to start, so `"pipeline": null` right after a push means "not there yet"; ask again instead of reporting that there is none. If the command fails, the service or the login is not available: say so once and go on, do not fall back to `gh` or `glab` unless the person uses them.

## Typical flow

```sh
gitte status --json
gitte diff --json
gitte commit -m "fix: round totals to cents" --json
gitte push --json
```
