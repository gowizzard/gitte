<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/gitte-white.svg">
    <img src="docs/images/gitte-black.svg" width="128" alt="Gitte">
  </picture>
</p>

<h1 align="center">Gitte</h1>

<p align="center"><strong>The Git client for the terminal, built for developers and AI agents.</strong></p>

Gitte shows your repository as a colored commit graph, puts the uncommitted changes at the top, and commits, pushes and pulls with one key each. You do not need to know Git to use it. Every action works with the keyboard, the mouse or a finger, and every action is also a command with JSON output, so that a coding agent works with the same tool as you do.

```bash
brew install gowizzard/tap/gitte
```

## Why Gitte

- **Made for people who do not live in Git.** Few keys, plain words in the footer, one main view. No raw Git output and no editor that opens on you.
- **Made for agents.** `gitte status --json`, `gitte commit`, `gitte push` and the rest give an agent structured results and errors that say what to do next. `gitte show` lets the agent put its changes in front of you.
- **One tool for both.** You see in the graph what the agent just committed, and the agent can point you at a commit in your open Gitte.
- **Works on a phone.** Every view is usable down to about 27 columns and by tap, for example in [Rex](https://www.superlogical.com/rex/docs/what-is-rex) on the iPhone.
- **Hard to break things.** Push never overwrites the remote, destructive actions ask in full words, and a stuck merge can always be aborted.
- **Nothing to set up.** One binary, no configuration, and `git` is the only program it needs.

## Installation

```bash
brew install gowizzard/tap/gitte
```

> [!NOTE]
> Gitte is available through [Homebrew](https://brew.sh) for macOS and Linux, on ARM64 and x86_64 each. There are no other package managers such as Apt yet.

To build it yourself you need Zig 0.17.1 and Git:

```bash
zig build -Doptimize=ReleaseSafe
rm -f ~/.local/bin/gitte && cp zig-out/bin/gitte ~/.local/bin/gitte
```

> [!WARNING]
> Delete the old file first and then copy. If you only overwrite it, macOS kills the program at startup with signal 9.

## Usage

```bash
gitte [PATH]
```

Without `PATH`, `gitte` uses the repository of the current directory. At startup the row with the uncommitted changes is selected, with the affected files listed next to it.

Follow the colored lines from a commit to its parents. Labels with slightly rounded ends mark branches and tags. A checkmark identifies the current branch. In Rex and other terminals with Kitty graphics, Gitte draws the lines and the label ends itself, so the lines keep one thickness and run into the commit markers. In text-only terminals, Gitte uses an extra row for the lines when space allows. Search results stay separate because the filter can hide commits between them.

### Viewing

| Key | Action |
|---|---|
| `↑` `↓` or `j` `k` | Move the selection |
| `g` `G`, `PgUp` `PgDn` | Jump to the start or end, or move by page |
| `Enter` | Open the diff of the selected entry |
| `→` `←` | Move to the file list and back. Press `Enter` on a file to open its diff |
| `Tab` | Expand and collapse the list of worktrees and branches, also by clicking the branch name in the header; `Enter` there jumps to the commit and closes the list |
| `r` | Reload |
| `q` | Quit |

### Committing, pushing, pulling

| Key | Action |
|---|---|
| `c` | Commit all uncommitted changes |
| `p` | Push the current branch |
| `u` | Pull |
| `e` | Amend the last commit, as long as it has not been pushed |
| `z` | Stash the uncommitted changes, or on a stash: restore it |
| `r` | Fetch from the remote and reload |

The footer shows only the one of `commit`, `push` and `pull` that is due right now. The others are under `more`, and their keys work all the time.

- **Commit:** `c` opens a bar at the bottom for the message; `gitte` does not start an editor. With nothing deselected, the commit contains all uncommitted changes, including new files. Hooks and signing work as in the shell.
- **Selecting files:** In the file list of the uncommitted changes, every file has a checkmark. Clicking the checkmark or pressing the space bar excludes the file from the commit (`○`) or includes it again (`✓`). Deselected files are left untouched. After the commit, everything is selected again.
- **Selecting lines:** In the diff of the uncommitted changes, every block of changed lines starts with the same checkmark. Tap that row or press the space bar to leave the block out of the next commit; the file then shows `◐` in the list. The lines stay in your folder. If you edit them afterwards, Gitte asks you to look again instead of guessing.
- **Push:** creates the branch on the remote on the first push and never overwrites anything there.
- **Pull:** If your branch can be fast-forwarded without a merge, that happens immediately. If both sides have new commits, `gitte` asks whether to merge.
- **Conflicts:** If the merge stops, the header shows it in red and the affected files are marked with `!`. For a file where you simply want one side, select it and choose `keep my lines` or `keep their lines` under `more`: only the places both sides changed are decided, everything else the merge brought stays. Otherwise you or an agent resolve them in the files; `gitte` detects that the conflict markers are gone. Then `c` completes the merge. `a` aborts it and restores the state before the pull.

### Branches

| Key | Action |
|---|---|
| `s` | Switch to the branch of the selected commit or list entry |
| `m` | Merge this branch into the current one |
| `x` | Delete this branch locally |
| `n` | Create a new branch at the selected commit and switch to it |

With mouse or finger: The footer shows the actions available for the selected row and is clickable. In a narrow pane these are buttons on the card. `+ New branch` is at the top of the branch list. A branch that exists only on the remote is created locally when you switch to it. Uncommitted changes come along as long as the switch would not overwrite them.

> [!NOTE]
> Deleting only works if the branch's commits also exist elsewhere, and the branch on the remote is kept. You cannot lose work by deleting a branch.

### More

The footer only shows what you need all the time. Everything else is behind `more`, or `.` on the keyboard: a short list that fits the selected row and shows the key for each entry, so the keys below are shortcuts and nothing you have to learn.

| Key | Action |
|---|---|
| `.` | Open the list of further actions for the selected row |
| `/` | Search the commits while you type: message, author, branch name or the start of a commit id. `Esc` or the `✕` in the header shows all commits again |
| `y` | Copy the commit id, the branch name, the file path or the folder of a worktree |
| `v` | Undo the selected commit with a new commit that takes its changes back |
| `w` | Open a branch in a new worktree, a second folder next to the repository |
| `x` | On a worktree in the branch list: remove its folder |
| `i` | Copy the selected commit of another branch onto yours, as a new commit |
| `t` | Give the selected commit a tag such as `v1.2.0`, or push the tag it has |
| `b` | Move your branch back to the selected earlier commit |
| `1` `2` | On a file in conflict: keep my lines, keep their lines |

Only in the list, without a key: `delete the tag`, `find lost commits` (lists commits that no branch or tag contains any more and brings one back as a branch) and, on a file, `history of this file`.

The list names things in full, for example `merge feature/search into main`, and leaves out what does not apply: `pull from the remote` only appears when the remote is ahead.

- **Undo:** Nothing is removed from the history, so this also works for commits that are pushed. If later commits changed the same lines, Gitte says so and changes nothing. A merge commit cannot be undone this way.
- **Copying a commit:** If it does not fit onto your branch without conflicts, Gitte says so and changes nothing.
- **Going back:** Your uncommitted changes stay, and Gitte refuses if they would be lost. It is only offered while the commits after that one are not pushed; for pushed commits use undo. What you leave behind is not deleted: `find lost commits` on the newest commit of the branch lists it.
- **History of a file** is a search for `file:` and the path, so `Esc` or the `✕` in the header shows all commits again. You can also type it into the search yourself.
- **Who changed a line:** tap a line in a diff. The bar for your comment also names the author, the day and the commit that changed the line last.
- **Worktrees:** The folder is created next to the repository and named after it and the branch, for example `shop-fix-login`. A name that is not a branch yet becomes a new branch. Removing a worktree keeps its branch and is refused while the folder has uncommitted changes.
- **Copy** uses the terminal's clipboard (OSC 52). In a terminal without it nothing is copied.

### Pipeline and merge request

For a repository on GitLab or GitHub the header shows, next to the branch, whether the pipeline of your newest pushed commit passed (`✓`), failed (`✕`) or still runs (`↻`), and the number of the open merge or pull request. `Y`, a click on the number or the entry under `more` copies its link.

A pushed branch without a request gets the entry `open a merge request` or `open a pull request` under `more` (`o`). Gitte asks for the title, with the subject of your newest commit filled in, and creates the request into the main branch of the remote.

Gitte asks the service directly and needs neither `glab` nor `gh`. It signs in with the login Git has stored for the host, or with `GITHUB_TOKEN` or `GITLAB_TOKEN`. When neither works, the header simply shows nothing, and `gitte remote` tells you why.

> [!NOTE]
> A host other than github.com counts as GitLab. For GitHub Enterprise set `git config gitte.forge github`, and `git config gitte.forge none` turns the status off. For a GitLab other than gitlab.com, `GITLAB_TOKEN` is only used when `GITLAB_HOST` names that host, and then it is used for that host alone.

### Mouse, touch and small terminals

Click to select, the mouse wheel scrolls, the hints in the footer are buttons, and clicking a file opens its diff.

Below 110 columns the card shows a preview of the files. Tap the file count, which ends in `all ›` when files are hidden, or press `→` for the whole list. `more` → `view all files` opens it as well. Scroll over the files to move through them. Tap a checkmark to change the selection, or a filename to see its diff. To discard the changes to the selected file press `x` or pick `discard this file` under `more`; Gitte asks before it does. Press `←` or `Esc` to return to the graph.

Below 84 columns the footer switches to tappable words. Tap `graph` to leave the file list. A second tap on the selected graph entry opens its diff. Below 60 columns each commit takes two lines. Actions that do not fit on the card are available under `more`.

### Showing changes

```bash
gitte show [REVISION] [PATH...] [-C PATH]
```

| Call | Shows |
|---|---|
| `gitte show` | the uncommitted changes, including new files |
| `gitte show HEAD~1` | a commit |
| `gitte show main..feature` | the difference between two states |
| `gitte show src/cart.ts` | only the uncommitted changes to this file |
| `gitte show HEAD~1 cart.ts docs` | only what a commit changed in this file and this folder |

A path is a file or a folder relative to the root of the repository, or just the end of a path such as the file name.

When you ask your agent to show you a diff, it prints it right in the conversation, from `gitte diff` with the same paths. `gitte show` is for when you want the diff view itself, for example to comment on lines.

> [!TIP]
> In a Rex pane the command opens the changes in a floating pane in the same window and returns immediately, so an agent can show you what it changed. Another call replaces the previous floating pane.

In the diff, click or tap a line to leave a comment on it, or press `c` for the first line on screen. The comment stays under its line; the same again edits it, and saving it empty removes it. Your agent reads the comments with `gitte review`, and `y` copies them all if you would rather paste them.

For an unknown revision the command exits with code 1 without opening anything. Outside Rex it shows the changes in the same terminal, and prints the patch as text when the output is redirected.

## Agents

Everything the interface can do is also a command without the interface, so an agent can work with Gitte directly without opening a pane.

### Skill

So that an agent reaches for Gitte instead of raw `git`, Gitte brings its own skill and installs it:

```bash
gitte skill install
```

| Call | Installs for |
|---|---|
| `gitte skill install` | all agents below |
| `gitte skill install claude` | Claude Code, in `~/.claude/skills` |
| `gitte skill install codex` | Codex, in `~/.agents/skills` |
| `gitte skill install gemini` | Gemini CLI, in `~/.agents/skills` |
| `gitte skill install opencode` | OpenCode, in `~/.agents/skills` |
| `gitte skill install copilot` | GitHub Copilot, in `~/.agents/skills` |

> [!TIP]
> With `--project` the skill goes into the current directory instead (`.claude/skills` and `.agents/skills`), so that you can commit it and everyone on the project gets it.

`gitte skill` prints the skill without installing it.

For an agent without skills, add this to the `AGENTS.md` of your project:

```markdown
Use `gitte` for Git work: `gitte status --json`, `gitte diff --json`, `gitte commit -m "..." --json`, `gitte push --json`. Run `gitte --help` for all commands. Show me changes with `gitte show`.
```

### Commands

| Command | Effect |
|---|---|
| `gitte status` | Branch, distance to the remote and uncommitted changes |
| `gitte log [-n N] [--search TEXT] [--file PATH]` | The latest commits of all branches, 20 without `-n`; with `--search` only those with `TEXT` in the message, author or a branch name, with `--file` only those that changed that file |
| `gitte blame FILE [-L FIRST[,LAST]] [--at REVISION]` | For every line the commit that changed it last |
| `gitte lost` | Commits that no branch or tag contains any more |
| `gitte branches` | Worktrees, branches and branches that exist only on the remote |
| `gitte diff [REVISION] [PATH...]` | Changes as a patch, with `--json` as a list of files; with `PATH` only these files or folders |
| `gitte remote` | Pipeline of the newest pushed commit and the open merge or pull request of the branch |
| `gitte request [--title TEXT] [--draft]` | Open a merge or pull request for the pushed branch, or print the one that is already open |
| `gitte review`, `gitte review clear [ID...]` | The comments you left on lines of a diff, and removing them (all, or only those with the given ids) once they are dealt with |
| `gitte commit -m MESSAGE [PATH...]` | Commit all uncommitted changes, with `PATH` only these files |
| `gitte push` | Push the current branch |
| `gitte pull [--merge]` | Pull, with `--merge` even when both sides have new commits |
| `gitte switch BRANCH` | Switch to a branch, with `-c` create a new one |
| `gitte merge BRANCH` | Merge a branch into the current one |
| `gitte delete BRANCH` | Delete a local branch |
| `gitte stash`, `gitte stash list`, `gitte stash apply [INDEX\|HASH]`, `gitte stash drop INDEX\|HASH` | Stash changes, list the stashes, restore one, delete one |
| `gitte discard PATH...` | Discard the changes to these files |
| `gitte abort` | Abort a merge that stopped on conflicts |
| `gitte revert REVISION` | Undo a commit with a new commit |
| `gitte pick REVISION` | Copy a commit of another branch onto the current one |
| `gitte reset REVISION` | Move the branch back to an earlier commit of its own history; uncommitted changes stay |
| `gitte tag`, `gitte tag NAME [REVISION] [-m TEXT]`, `gitte tag push NAME`, `gitte tag delete NAME` | List the tags, create one, push one, delete one locally |
| `gitte resolve FILE... --mine\|--theirs` | Settle the conflicts of files for one side; refused during a rebase, where the sides are swapped |
| `gitte worktree add BRANCH [PATH]`, `gitte worktree remove PATH\|BRANCH` | Open a branch in a second folder, or remove that folder |
| `gitte fetch` | Fetch from the remote without changing anything |
| `gitte reload` | Every open `gitte` for this repository reloads |
| `gitte select REVISION` | Every open `gitte` selects this commit |

Every command accepts `-C PATH`, `--json` and `--help`. Without `--json` the output is meant for people. If a command fails, it exits with code 1: without `--json` the reason goes to stderr, with `--json` to stdout.

```bash
gitte status --json
gitte commit -m "fix: round totals to cents" --json
```

```json
{
  "ok": false,
  "error": "pull first, the remote is ahead"
}
```

> [!CAUTION]
> `gitte discard` cannot be undone: a changed or deleted file goes back to the last commit, a new file is deleted.

An open `gitte` reloads on its own after `gitte commit`, `gitte push` and `gitte pull`. With `gitte select` an agent can show you in the graph which commit it means.

The way back works too: the agent shows you its changes with `gitte show`, you comment on the lines you want changed, and it picks the comments up with `gitte review --json`.

## Limitations

- Left out on purpose: rebase with reordering, bisect and submodules. Lines are chosen for a commit in blocks, not one by one, and a conflict is settled for a whole file or by hand.
- A commit that is copied or undone must fit without conflicts; Gitte does not stop halfway.
- The history of a file does not follow renames.
- The search covers messages, authors, branch names and commit ids, not the contents of files.
- Review comments stay on your machine. They are not posted to GitLab or GitHub.
- Gitte does not watch the working directory. After changes made outside of it, `r` reloads.
- Gitte loads the latest 3000 commits across all branches. A branch whose tip is older can be selected in the branch list but not jumped to.
- The colors follow the background color the terminal reports. If it reports none, Gitte assumes a dark theme.

## Contributing

Bug reports, ideas and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to build and test Gitte and what a pull request needs, and the [Code of Conduct](CODE_OF_CONDUCT.md) applies to everyone taking part.

## Help & questions

If something does not work or you have a question, open an [issue](https://github.com/gowizzard/gitte/issues).

## License

Gitte is released under the [MIT license](LICENSE).
