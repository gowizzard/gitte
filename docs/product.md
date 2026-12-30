# Product

Requirements from Jonas Kwiedor, 2026-12-26. When goals conflict, the one listed higher wins.

## Principles

1. **Simplicity first.** Anyone should be able to use `gitte`, even without prior Git knowledge. Few keys, clear words in the footer, one main view, no raw Git output. The visual model is GitKraken. A feature that makes the tool harder to use does not go in, or it goes behind the action palette.
2. **No third-party tools.** At runtime `gitte` needs only `git`. No `glab`, `gh`, `less`, `delta` or any other program. GitLab and GitHub are reached through their HTTP API.
3. **Use Rex, but do not require it.** When Rex is running, `gitte` opens splits and floating panes and reports its status. Without Rex everything works in the same terminal.
4. **Very small terminals.** Every view must be usable on the iPhone and in very small panes, also by tap. Tested down to 27 columns by 20 rows; the lower limit in the code is 16 by 5.
5. **Agents.** Agents can show the person their changes, and `gitte` is meant to become controllable from outside.
6. **GitLab and GitHub.** What the remotes know about a branch should be visible.

## Gaps in other tools

As of 2026-12-26, from the READMEs and documentation of lazygit, gitui, tig, mdiff, tuicr, turboreview, opentree, pando, agent-manager, gitpane, keifu and lazyworktree. Not tried out hands-on.

| Gap | In gitte |
|---|---|
| Graph and agent review never in the same tool | present: comments on diff lines, read by the agent with `gitte review` |
| Agent tools can hardly do Git (rebase, stash, push) | present as commands with `--json`, without rebase |
| No Git client shows the worktree status | present |
| Hardly any way back to the agent, mostly just the clipboard | present: `gitte review --json`, and the clipboard as a second way |
| lazygit, gitui and tig cannot be controlled from outside | commands with `--json`, plus `reload` and `select` for a running gitte |
| No GitLab merge request or pipeline status in any Git client | present for the current branch, GitLab and GitHub |
| No agent tool addresses small terminals | present |
| Agent dashboards require tmux | Rex is optional |

## Comparison in small terminals

Tried on 2026-12-26 with the demo data from `scripts/demo.sh` in Rex panes at 171, 44 and 26 columns: `gitte` and lazygit 0.68.0. The other statements come from READMEs and issue trackers.

- **lazygit** keeps its five boxes next to each other with the diff at 44 and 26 columns. The boxes are then 7 to 13 characters wide, branch and file names are cut off, and the diff shows raw Git lines. Its portrait layout only starts at 46 rows. It has about 340 key bindings, and upper and lower case separate harmless from destructive actions.
- **gitui** has no graph. **tig** and **serie** are meant for reading; serie draws the graph as an image.
- **keifu** comes closest to the goal: graph, tappable hints in the status line, labels combined as `main ↔ origin +1`. The smallest width shown is 54 columns, and it loads at most 500 commits.
- **GitKraken** shows the uncommitted changes as the top row of the graph and a stash as a single node.
- No tool mentions or tests a width below 54 columns, and none can undo changes to the working directory.
- Compared again on 2026-12-30 by features, from documentation and not hands-on: lazygit, gitui, Fork and GitKraken stage single hunks or lines and offer both sides of a conflict; all of them copy commits and create tags; tig, Fork and GitKraken show the history and the last author of a file; lazygit has the reflog and interactive rebase.

What follows for `gitte`:

- The uncommitted changes are the top row of the graph and selected at startup. Whoever opens `gitte` sees first what has changed.
- A stash is a single entry labelled `stash`, not the two commits Git creates for it.
- Below 60 columns a commit takes two rows: subject on top, labels and age below. On one row the labels were no longer readable (`featu…`, `origi…`).
- Destructive actions need a confirmation in full words and must never be just one key press away. This applies as soon as writing actions exist.

## Keeping it light

Decision with Jonas Kwiedor, 2026-12-27: Gitte may be able to do a lot, but must never look overloaded. For every new action this means:

- The footer shows at most four entries at every width: opening the selected row, the one write action that is due (commit, else push, else pull), the branch list, and `more`. Since 2026-12-30; before that it had grown to ten entries on a wide screen. A test in `src/app.zig` holds the limit.
- Everything else goes into the `more` list (`.`). It only lists what fits the selected row, in plain words, with its key next to it, and one line separates the actions of the row from those of the repository. There is no second level. Nobody has to learn a key to reach an action, and by touch every action is one tap on `more` and one on the entry.
- A new action gets no permanent place on the screen. Information such as the search text appears only while it applies.

## Order

1. Remote status on the branch through the HTTP API of GitLab and GitHub. Exists since 2026-12-27 for the current branch. Since 2026-12-28 a merge or pull request can be opened for the branch, as one entry under `more`. Open: the status of other branches in the branch list, and a pull request from a fork.
2. Writing Git actions. Since 2026-12-27 also undoing a commit (revert) and creating and removing worktrees. As of 2026-12-26 there are commit with selection of individual files, amend the last commit, push, fetch, pull and merge with conflict display, switch, create, merge and delete branches, stash, and discard. Since 2026-12-30 also leaving blocks of lines out of a commit, keeping one side of a conflict, copying a commit to the current branch, tags, the history and last author of a file, and going back to an earlier commit with a list of the commits left behind, see `docs/decisions/2026-12-30-everyday-gaps.md`. Deliberately not planned: rebase with reordering, bisect, submodules, choosing single lines instead of blocks. The new code was audited by several reviewers who checked each other, see [the audit of 2026-12-30](audits/2026-12-30-everyday-gaps.md). The interface was gone through again on the same day, see [the review of the `more` list](audits/2026-12-30-ui.md).
3. Control from outside: commands without an interface with `--json`, plus `reload` and `select` for a running gitte, exist since 2026-12-26, see `docs/architecture.md`. Open: opening the diff, the branch list and the commit dialog from outside.
4. Review comments with a way back to the agent. Exist since 2026-12-27, see `docs/architecture.md`. Open: telling an agent that waits that new comments are there.
5. [UI and UX review of 0.4.0](audits/2026-12-28-ui.md). The first pass covers dialog safety, file selection, search and action visibility across terminal sizes. The review lists remaining questions for testing with people.
6. Configuration through `git config` in the namespace `gitte.*`, decided on 2026-12-28, see `docs/decisions/2026-12-28-configuration-through-git-config.md`. `gitte.forge` exists. Planned, none of them built yet and the names not final:

| Switch | What it is for |
|---|---|
| colours, or a light and a dark theme | the most common wish for a terminal tool |
| target branch for requests | when it is not the main branch of the remote |
| behaviour of pull | for example always ask, or never merge |
| diff in Rex as a floating pane or in the same window | asked for by Jonas Kwiedor before |
