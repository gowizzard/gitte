---
name: gitte
description: Use the gitte CLI for everyday Git work in a repository - status, log, diff, commit, push, pull, fetch, switch, merge, stash, discard - and to show changes to the person. Use whenever gitte is installed and the task is to inspect, commit, push or pull changes, switch or merge branches, or show someone a diff.
---

# Gitte

`gitte` is a Git client for the terminal. Every action of its interface is also a command without an interface, with JSON output and plain error messages. Prefer it over raw `git` for the actions below. Check once with `gitte --version`; if it is missing, use `git`.

## When to use it

- You need to know the state of a repository: what changed, which branch, how far from the remote, whether a merge is stuck.
- You commit, push, pull or fetch, switch or create a branch, merge, or set changes aside.
- The person asks to see a diff or what changed: print it in your reply from `gitte diff`, see "Show the person".
- The person wants to go through your changes and comment on lines: `gitte show`.
- You want to point the person at a commit in their open gitte: `gitte select`.

Use `git` instead for history rewriting, tags, blame, cherry-picks, remotes and configuration, and whenever `gitte` is not installed.

## Rules

- Pass `--json` to every command except `gitte show` and read the result from stdout. A failed command prints `{"ok": false, "error": "..."}` and exits with status 1. The error says what to do next, so act on it instead of retrying.
- Never start the interface (`gitte` without a command) yourself. It is for the person.
- Use `-C PATH` to work in another repository instead of changing directory.
- Paths are relative to the root of the repository, as `gitte status` prints them.
- `gitte discard` cannot be undone, `gitte delete` removes a branch, `gitte reset` moves a branch back and `gitte tag push` publishes a tag. Run them only when the person asked for it.
- Run `gitte COMMAND --help` when you need the exact options. Do not guess flags.

## Read

| Command | Result |
|---|---|
| `gitte status --json` | Branch, head, distance to the remote, stashes, merge state, conflicts and changes |
| `gitte log -n 20 --json` | The newest commits of all branches |
| `gitte log --search "TEXT" --json` | Commits with TEXT in the message, the author or a branch name, or whose id starts with TEXT |
| `gitte log --file PATH --json` | Commits that changed this file |
| `gitte blame FILE -L FIRST,LAST --json` | For each of these lines the commit, author and day that changed it last; `--at REVISION` for an older version |
| `gitte tag --json` | The tags, newest first |
| `gitte lost --json` | Commits that no branch or tag contains any more, for example after a `gitte reset` |
| `gitte branches --json` | Worktrees, local branches and branches that exist only on the remote |
| `gitte diff --json` | Changed files with added and deleted lines; without `--json` the patch |
| `gitte diff REVISION` | The patch of a commit or a range such as `main..feature` |
| `gitte remote --json` | Pipeline of the newest pushed commit (`passed`, `failed`, `running`, `canceled` or null) and the open merge or pull request with its `url` |
| `gitte review --json` | The comments the person left on lines of a diff |
| `gitte request --json` | Open a merge request on GitLab or a pull request on GitHub for the pushed branch; `--title`, `--text`, `--target BRANCH`, `--draft`. Prints the open one with `"created": false` when the branch already has it |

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
| `gitte stash list --json` | Every stash with its index, hash and name |
| `gitte stash apply [INDEX\|HASH] --json` | Bring a stash back and remove it; name it by the hash from the list when there is more than one |
| `gitte abort --json` | Abort a merge that stopped at conflicts |
| `gitte revert REVISION --json` | Undo a commit with a new commit; fails and changes nothing when later commits touched the same lines |
| `gitte pick REVISION --json` | Copy a commit of another branch onto the current one; fails and changes nothing when it does not fit without conflicts |
| `gitte reset REVISION --json` | Move the branch back to an earlier commit of its own history; uncommitted changes stay, refused when a commit after it is already pushed |
| `gitte tag NAME [REVISION] [-m "TEXT"] --json` | Create a tag, on the current commit without `REVISION` |
| `gitte tag push NAME --json`, `gitte tag delete NAME --json` | Publish a tag, or delete it locally |
| `gitte worktree add BRANCH [PATH] --json` | Open a branch in a second folder next to the repository; the result has its `path` |
| `gitte worktree remove PATH\|BRANCH --json` | Remove that folder, the branch stays; refused while it has uncommitted changes |

To take back a commit that is already pushed, use `gitte revert`; `gitte reset` is only for commits that are not pushed. A commit left behind by a reset shows up in `gitte lost --json`, and `gitte switch -c NAME HASH --json` brings it back as a branch. Use a worktree when you need a second branch checked out without disturbing the files the person is working on, and work in it with `-C PATH`.

There is no staging step: name the files in `gitte commit` when only some of them belong in the commit. The person can leave blocks of lines out of the next commit in the interface. A `gitte commit` without paths respects that: the result has `left_out` with the number of blocks that stayed uncommitted, so do not report those lines as committed. With paths the named files are committed whole. Hooks and signing apply as in the shell, and no editor is started.

## Conflicts

When a pull or merge stops, `gitte status --json` has `"merging": true` and lists the files under `conflicts`. Resolve the markers in those files, check that `conflicts` is empty, then finish with `gitte commit -m "MESSAGE" --json`. When one side should win in a file as a whole, `gitte resolve FILE... --mine --json` or `--theirs` does it: only the conflicting places are decided, what the merge combined on its own stays. Choose a side only when the person said which one, or when it is certain that the other side's lines are not needed. Use `gitte abort --json` to go back to the state before.

## Show the person

There are two ways, and the reply is the default.

**In your reply.** When the person asks to see a diff, the changes to a file, or what a commit changed, they want it in the conversation, not in another window. The output of a command is not shown to them, so put it into your answer yourself:

1. Run `gitte diff [REVISION] [PATH...]` without `--json`. `PATH` limits it to files or folders, and the file name alone is enough (`gitte diff cart.ts`, `gitte diff HEAD~1 src/tax`). It fails with status 1 when nothing matches.
2. Write the result as one fenced `diff` code block per file, with the file path above it. Leave out the lines that start with `diff --git` and `index`.
3. If it is long, run `gitte diff --json` first: it lists the files with their added and deleted lines. Above roughly 150 changed lines, show that list and the files the person most likely means, and offer the rest.

**In a pane.** `gitte show [REVISION] [PATH...]` opens the same changes in gitte's own diff view, inside Rex as a floating pane, and returns at once. Use it only when the person asks for the pane or the diff view, or wants to comment on lines, see "Review comments". Do not open it as a way to answer "show me the diff".

- `gitte select REVISION` makes every open gitte for this repository select that commit, so the person sees which one you mean.
- An open gitte reloads by itself after `gitte commit`, `gitte push` and `gitte pull`. After changes made another way, run `gitte reload`.

## Review comments

The person can comment on single lines in the diff that `gitte show` opens. This is how they tell you what to change.

1. When the person wants to review your changes line by line, open them with `gitte show` and say that they can comment on lines.
2. When they are done, read `gitte review --json`. Every comment has `file`, `line`, `side` (`new` for a line of the new version, `old` for a removed line), `code` with the text of that line, `text` with what the person wrote, `revision` (empty for the uncommitted changes) and an `id`.
3. Make the changes, then run `gitte review clear ID... --json` with the ids of the comments you handled, so that they do not come up again. Always pass the ids: without them every comment is removed, also one the person wrote or changed after you read the list.

Also read `gitte review --json` when the person says they left comments or notes in gitte.

## After a push

`gitte remote --json` tells you whether the pipeline for the pushed commit passed. A pipeline needs a moment to start, so `"pipeline": null` right after a push means "not there yet"; ask again instead of reporting that there is none. If the command fails, the service or the login is not available: say so once and go on, do not fall back to `gh` or `glab` unless the person uses them.

Open a merge or pull request with `gitte request` only when the person asks for one. Push first; the title defaults to the subject of the newest commit, so pass `--title` when the branch holds more than one commit. Give the person the `url` from the result.

## Typical flow

```sh
gitte status --json
gitte diff --json
gitte commit -m "fix: round totals to cents" --json
gitte push --json
```
