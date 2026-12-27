<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/gitte-white.svg">
    <img src="docs/images/gitte-black.svg" width="128" alt="Gitte">
  </picture>
</p>

<h1 align="center">Gitte</h1>

<p align="center">A simple Git client for the terminal.</p>

`gitte` is a Git client for the terminal that is meant to be usable without prior Git knowledge. It shows the commit graph with colored lines, lists the uncommitted changes at the top, and can commit, push and pull. Every action works with the keyboard, the mouse or a finger, including in very small terminals such as [Rex](https://www.superlogical.com/rex/docs/what-is-rex) on the iPhone. `gitte` needs no program other than `git`.

## Installation

`gitte` is currently only available through [Homebrew](https://brew.sh), for macOS and Linux, on ARM64 and x86_64 each. There are no other package managers such as Apt yet.

```sh
brew install gowizzard/tap/gitte
```

At runtime `gitte` needs no program other than `git`.

### Building from source

You need Zig 0.17.1 and Git.

```sh
zig build -Doptimize=ReleaseSafe
rm -f ~/.local/bin/gitte && cp zig-out/bin/gitte ~/.local/bin/gitte
```

Delete the old file first and then copy. If you only overwrite it, macOS kills the program at startup with signal 9.

## Usage

```sh
gitte [PATH]
```

Without `PATH`, `gitte` uses the repository of the current directory. At startup the row with the uncommitted changes is selected, with the affected files listed next to it.

### Viewing

| Key | Action |
|---|---|
| `↑` `↓` or `j` `k` | Move the selection |
| `g` `G`, `PgUp` `PgDn` | Jump to the start or end, or move by page |
| `Enter` | Open the diff of the selected entry |
| `→` `←` | Switch to the file list on the right and back; `Enter` there opens the diff of the selected file |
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

- **Commit:** `c` opens a bar at the bottom for the message; `gitte` does not start an editor. With nothing deselected, the commit contains all uncommitted changes, including new files. Hooks and signing work as in the shell.
- **Selecting files:** In the file list of the uncommitted changes, every file has a checkmark. Clicking the checkmark or pressing the space bar excludes the file from the commit (`○`) or includes it again (`✓`). Deselected files are left untouched. After the commit, everything is selected again.
- **Push:** creates the branch on the remote on the first push and never overwrites anything there.
- **Pull:** If your branch can be fast-forwarded without a merge, that happens immediately. If both sides have new commits, `gitte` asks whether to merge.
- **Conflicts:** If the merge stops, the header shows it in red and the affected files are marked with `!`. You or an agent resolve them in the files; `gitte` detects that the conflict markers are gone. Then `c` completes the merge. `a` aborts it and restores the state before the pull.

### Branches

| Key | Action |
|---|---|
| `s` | Switch to the branch of the selected commit or list entry |
| `m` | Merge this branch into the current one |
| `x` | Delete this branch locally |
| `n` | Create a new branch at the selected commit and switch to it |

With mouse or finger: The footer shows the actions available for the selected row and is clickable. In a narrow pane these are buttons on the card. `+ New branch` is at the top of the branch list. Deleting only works if the branch's commits also exist elsewhere; the branch on the remote is kept. A branch that exists only on the remote is created locally when you switch to it. Uncommitted changes come along as long as the switch would not overwrite them.

### Mouse, touch and small terminals

Click to select, the mouse wheel scrolls, the hints in the footer are buttons, and clicking a file opens its diff.

Below 84 columns `gitte` switches to a narrow view. It shows the graph with a card for the selected entry below it, in two lines per commit below 60 columns, and the footer consists of tappable words such as `diff`, `commit`, `pull` and `branches`. A second tap on the selected entry also opens the diff. This works down to about 27 columns.

### Showing changes

```sh
gitte show [REVISION] [-C PATH]
```

| Call | Shows |
|---|---|
| `gitte show` | the uncommitted changes, including new files |
| `gitte show HEAD~1` | a commit |
| `gitte show main..feature` | the difference between two states |

In a Rex pane the command opens the changes in a floating pane in the same window and returns immediately, so an agent can show you what it changed. Another call replaces the previous floating pane. For an unknown revision the command exits with code 1 without opening anything. Outside Rex it shows the changes in the same terminal, and prints the patch as text when the output is redirected.

### Commands for agents and scripts

Everything the interface can do is also available as a command without the interface, so an agent can work with `gitte` directly without opening a pane.

| Command | Effect |
|---|---|
| `gitte status` | Branch, distance to the remote and uncommitted changes |
| `gitte log [-n N]` | The latest commits of all branches, 20 without `-n` |
| `gitte branches` | Worktrees, branches and branches that exist only on the remote |
| `gitte diff [REVISION]` | Changes as a patch, with `--json` as a list of files |
| `gitte commit -m MESSAGE [PATH...]` | Commit all uncommitted changes, with `PATH` only these files |
| `gitte push` | Push the current branch |
| `gitte pull [--merge]` | Pull, with `--merge` even when both sides have new commits |
| `gitte switch BRANCH` | Switch to a branch, with `-c` create a new one |
| `gitte merge BRANCH` | Merge a branch into the current one |
| `gitte delete BRANCH` | Delete a local branch |
| `gitte stash`, `gitte stash apply [INDEX]`, `gitte stash drop INDEX` | Stash changes, restore them, delete a stash |
| `gitte discard PATH...` | Discard the changes to these files |
| `gitte abort` | Abort a merge that stopped on conflicts |
| `gitte fetch` | Fetch from the remote without changing anything |
| `gitte reload` | Every open `gitte` for this repository reloads |
| `gitte select REVISION` | Every open `gitte` selects this commit |

Every command accepts `-C PATH`, `--json` and `--help`. Without `--json` the output is meant for people. If a command fails, it exits with code 1: without `--json` the reason goes to stderr, with `--json` to stdout.

```sh
gitte status --json
gitte commit -m "fix: round totals to cents" --json
```

```json
{
  "ok": false,
  "error": "pull first, the remote is ahead"
}
```

An open `gitte` reloads on its own after `gitte commit`, `gitte push` and `gitte pull`. With `gitte select` an agent can show you in the graph which commit it means.

### Skill for agents

So that an agent reaches for `gitte` instead of raw `git`, the repository ships a skill in `skills/gitte/SKILL.md`. For Claude Code, install it once for all projects:

```sh
mkdir -p ~/.claude/skills/gitte
curl -fsSL https://raw.githubusercontent.com/gowizzard/gitte/main/skills/gitte/SKILL.md -o ~/.claude/skills/gitte/SKILL.md
```

For other agents, copy the file to wherever they read skills from, or reference it in the `AGENTS.md` of your project.

## Development

```sh
zig build
zig build test
zig build run -- /path/to/repository
```

The program is then at `zig-out/bin/gitte`. Rules and structure are in `AGENTS.md` and under `docs/`.

### Demo data

```sh
scripts/demo.sh
zig-out/bin/gitte /tmp/gitte-demo/shop
```

The script creates a small shop with invented authors under `/tmp/gitte-demo`. It takes a different target as an argument. Running it again deletes the directory and rebuilds everything, so the initial state is restored after every test. It does not touch a directory it did not create itself.

| Directory | Contents |
|---|---|
| `shop` | Main repository on `main`, two commits ahead of `origin`, with seven changed files (staged, edited, deleted), one new file and a stash |
| `shop-tax-fix` | Worktree on `fix/tax-rounding` with one uncommitted change |
| `shop-search` | Worktree on `feature/search`, one commit ahead of `origin`, with one edited file |
| `shop-wishlist` | Worktree on `feature/wishlist` with two edited files and one new file |
| `shop-release` | Worktree on `release/0.2`, without changes |
| `shop-v0.1` | Worktree with no branch, on the tag `v0.1.0` |
| `origin.git` | Local remote, so that push, pull and fetch work without a network |

The history has 45 commits on nine branches with merges and three tags. Many commits change existing lines instead of only creating files. There is also a commit with twelve files, a binary file, a renamed file, a very long subject line and umlauts. `feature/coupons` is one commit ahead of and one behind `origin`, `feature/price-labels` produces a conflict in `src/money.ts` when merged into `main`, and `chore/ci` and `spike/offline-cache` exist only locally, `origin/renovate/eslint-9` only on the remote. The timestamps are relative to the time of the call, so the age of the commits stays the same.

For long histories, `--commits 500` appends that many older commits with occasional merges:

```sh
scripts/demo.sh --commits 500
```

## Limitations

- The commit always takes everything. Selecting individual files, switching or creating branches, stash and undo are not available yet.
- `gitte` does not refresh on its own. After changes from outside, `r` reloads.
- `gitte` loads the latest 3000 commits across all branches. A branch whose tip is older can be selected in the branch list but not jumped to.
- The colors follow the background color the terminal reports. If it reports none, `gitte` assumes a dark theme.

## More information

Here are some links to more information:

- [Rex documentation](https://www.superlogical.com/rex/docs/what-is-rex)
- [libvaxis](https://github.com/rockorager/libvaxis)

## Help & questions

If you have questions about `gitte`, you can reach Jonas Kwiedor on Slack at any time.
