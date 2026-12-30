# Architecture

## Modules

| File | Task | Depends on |
|---|---|---|
| `src/git.zig` | calls `git` and parses log, worktrees, status, branches and commit details | only `std` |
| `src/graph.zig` | computes the lanes of the graph from commits and their parents | only `std` |
| `src/graph_view.zig` | draws the graph lines and the ends of the labels as graphics | libvaxis, graph, theme |
| `src/mascot.zig`, `src/mascot_shapes.zig` | compute a frame of the moving logo in characters for any grid size; the shapes are the flattened paths of the logo | only `std` |
| `src/knit.zig` | the command `gitte knit`, which shows that logo until a key is pressed | libvaxis, mascot, theme |
| `src/diff.zig` | splits a patch into files with a status and lines with old and new line number | only `std` |
| `src/forge.zig` | asks the HTTP API of GitLab or GitHub for the pipeline and the merge or pull request of a branch | only `std` |
| `src/review.zig` | reads and writes the comments a person leaves on diff lines | only `std` |
| `src/text.zig` | replaces control characters and broken encoding in text that comes from a repository or a host | only `std` |
| `src/root.zig` | module `gitte`, bundles `git`, `graph`, `diff`, `forge`, `review` and `text` | |
| `src/rex.zig` | opens and closes Rex splits and floating panes through the `rex` CLI | only `std` |
| `src/theme.zig` | derives colors from the background color of the terminal | libvaxis |
| `src/ui.zig` | helpers for writing and shortening text | libvaxis |
| `src/diff_view.zig` | diff view: one file at a time, next to it the commit and the file list | libvaxis |
| `src/app.zig` | state, input and drawing | everything |
| `src/cli.zig` | commands without an interface | `gitte`, no libvaxis |
| `src/control.zig` | channel to a running `gitte`: register, send a message, fetch a message | only `std` |
| `src/skill.zig` | prints and installs the skill for coding agents | only `std` |
| `src/main.zig` | arguments, subcommand `show`, dispatch to `cli.zig` | everything |

## Startup

The first frame of the browse view appears about 16 ms after `App.run` begins in the demo repository with six worktrees (release build in a Rex pane, 2026-12-29; it was about 135 ms before that day). Jonas Kwiedor's rule: show something first, load the rest afterwards, because nobody uses a tool that starts slowly. What makes it fast:

- **Git calls start together.** Starting `git` costs about 5 ms each time, far more than the commands need, and a load used to make about 20 calls in a row. `Repo.snapshot` starts everything a frame needs at once and reads the outputs afterwards: merge state, worktrees, branches, remote branches, log, stashes, configuration, remote `HEAD` references, the Git directory, the status of the current worktree, the uncommitted changes and the details of `HEAD`. A new startup need belongs into this batch, not into a call of its own.
- **Answers come from the snapshot.** Settings (`gitte.forge`, the remote of a branch, its URL), the main branch of a remote and the Git directory are held in `Repo.config`, `Repo.remote_heads` and `Repo.git_dir` until the next reload. They point into the data arena, so a copy of `Repo` for a background task clears them (`App.backgroundRepo`). The details of the first row come from `loaded_changes` or `loaded_head` when the row is the uncommitted changes or `HEAD`.
- **The status of the other worktrees comes after the first frame.** Only the first load skips it (`Snapshot.Scope.first_frame`); the main loop fills it in right after the first render. Later reloads load everything.
- **Stashes are read with `git log -g refs/stash`.** `git stash list` starts a second `git` for the same output.
- **The terminal is asked before the load.** `App.run` switches to the alternate screen and sends the capability queries first, so the answers arrive while Git runs and the first frame already has the graphics. The screen is empty for the length of the load, about 14 ms. Loading after the switch was the problem only while the load took about 175 ms.
- The first start of a freshly built binary takes about 200 ms longer on macOS, once per build.
- Still in front of all this: `Repo.open` asks Git for the repository root before the app starts, one call of about 5 ms.

## Graph layout

Every row is a commit. A lane is a column that waits for a certain commit.

- The first parent always keeps the lane of the commit. This keeps a branch in its own column down to the point where it forked, as in GitKraken.
- Further parents (merges) join a lane that already waits for them, or get the first free lane.
- When several lanes wait for the same commit, it takes the left one and the others join in its row.
- The layout uses two cells per lane. When the graph would be clipped, the view drops the gaps between lanes on both rows. Each lane keeps its color.
- A node keeps its incoming and outgoing edges even though its text glyph is a dot. With Kitty graphics, `Links` sends one compressed image of tiles: every direction combination of a line in every lane color, once with a gap for the commit marker and once running through, plus the two ends of a label in every label color. Every cell of the graph that has an edge shows its tile, and the text under a line without a marker is a space. Drawing only the marker cells as graphics made the lines change thickness next to every commit, because the terminal draws its own box characters thinner (seen in Rex on 2026-12-29). A tile is as large as a cell in pixels when the terminal reports its size, so nothing is scaled; a line is an eighth of the cell width. The image is replaced when the cell size or a color changes.
- Every row remembers in `below` which lanes continue under it. The narrow view uses this for the second row of a commit. Without graphics, including `NO_COLOR` and tmux placeholder mode, other views also leave a row for the connections when space allows. Search results have no edges.
- A label ends in half a cell of its color on each side, so two labels next to each other keep a full cell of distance. With graphics the two ends are shapes with rounded outer corners that stay about a twelfth of the cell height away from the top of the row and reach down to its bottom. Only the top is trimmed because text sits low in a cell: with a strip below, the descender of a `p` touched the lower edge while the room above the text was unused. A row has a fixed height, so the gap between labels and the room around the text inside a label share it: a sixteenth looked glued together, an eighth left the text no room (both judged by Jonas Kwiedor on 2026-12-29). The text cells keep the label color as their background, and a tile with two thin strips in the color of the row covers their top and bottom edge, so labels on neighboring rows do not touch. The strips sit under the text (Kitty z-index -1) and above the cell background, so they cannot cut off descenders. The strips need the real background color and are left out until the terminal has reported it. Drawing the whole label as a shape under the text (Kitty z-index -1) was tried and dropped: Rex lightens text whose color is close to the cell background, so the dark label text turned pale, and one stretched placement for the body left a dark seam next to the end (both seen on 2026-12-29). Without graphics the label is the cell background with the half blocks `▐` and `▌` as ends, and labels on neighboring rows touch. Full semicircles on a full-height background were tried first and made neighboring labels look glued together (feedback from Jonas Kwiedor, 2026-12-29). The background outside the ends follows the selection. A local branch and its matching remote share one label when both fit, with a straight edge between the two colors.
- Label text stays terminal text. A terminal font fills the row (at 34 pixels of row height the letters reach over 28), so padding inside a label and the gap between labels share about 6 pixels and cannot both grow. Tried and dropped on 2026-12-29: the Kitty text sizing protocol (OSC 66), which Rex swallows, and branch names drawn by Gitte from tiles of a smaller font, which Jonas Kwiedor rejected as far worse to read than terminal text. In that attempt a cell with two pictures (letter at z-index 0, strip at z-index -1) showed only the strip in Rex.

## Rows that are not commits

Besides commits the list holds two more kinds of rows, told apart by `git.Commit.kind`:

- **Uncommitted changes** (`changes`): when the current worktree has changes, `App.withChanges` puts a row without a hash at the top, with `HEAD` as its parent. It is selected at startup. Its file list comes from `git.Repo.changes`, the diff is the same as `gitte show` without a revision.
- **Stash** (`stash`): `git log` runs with `--exclude=refs/stash`, because a stash consists of two or three commits. `git.Repo.stashes` reads `git stash list` instead, keeps only the first parent, and `git.withStashes` puts every stash right above the commit it was made on.

`parseRefs` recognizes branches, remotes and tags by their full names (`--decorate=full`), not by the name of the remote.

## Views

| Width | View |
|---|---|
| from 110 columns | graph and detail column |
| 84 to 109 | graph, from 18 rows on with a card for the selected entry below |
| 60 to 83 | narrow view: graph with a card below |
| below 60 | as above, but every commit takes two rows: subject, below it labels and age, without a label author and age |

The list of worktrees and branches is not visible all the time. `Tab` or a click on the branch name in the header opens it: from 84 columns on as a panel over the left edge of the graph, below that as its own page. A selection jumps to the commit and closes it. Jonas Kwiedor decided this on 2026-12-26, because a selection always led back to the graph anyway and the fixed column cost 30 columns. The list shows worktrees, local branches with their distance to the upstream, and the branches that only exist on a remote.

From 110 columns on the commit list is at most 150 columns wide, the rest goes to the detail column. Otherwise author and age end up far away from the message on very wide screens.

In the wide view the column with branches and tags is left of the graph and connected to the commit with a line in the color of the lane.

The file list uses the same selection and scroll position logic at every width. Below 110 columns, focusing the files gives `drawCardFiles` the full body instead of the preview area. The graph selection stays in place. In the detail column, focusing the files reserves space for the list even when the commit message is long. A row has no discard icon: discarding is `x` on the selected file or `discard this file` under `more`, because a column of icons made the list look heavy and sat next to the tap target for the diff (decided with Jonas Kwiedor, 2026-12-29).

## The more list

Decision with Jonas Kwiedor, 2026-12-27: the tool may do a lot but must never look overloaded, see `docs/product.md`. So actions that are not needed all the time have no place of their own on the screen. The footer has one entry `more` (`.`), which opens a sheet at the bottom (`App.menu`, `App.menuItems`, `App.drawMenu`).

- `menuItems` builds the list for the selected row and the focus: search, copy, undo, new branch and new worktree on a commit; copy and worktree on a branch; copy and remove on a worktree; the link of the merge or pull request when there is one.
- Every entry carries its key. The key works without opening the list. In the narrow view the keys are hidden and each entry gets two rows when space allows. The card marks its file count with `all ›` and makes that row a link to the whole list when files are hidden, so the list is reachable without `more`. The list includes `view all files` when there is no detail column and the actions that could not fit on the card. In short panes the list scrolls with the selection.
- While the list is open it takes all keys and clicks. A click outside closes it.
- The tab bar of the narrow view gives every field the width of its label once the labels no longer fit equal fields, so five entries still fit 27 columns.

## Search

`/` opens the input bar and filters the loaded commits while the person types (`App.setFilter`, `App.applyFilter`). `git.matches` compares without case against the subject, the author, the names of branches and tags, and the start of the hash.

- `App.all_commits` and `App.all_lanes` keep the full list from `data_arena`. `App.commits` and `App.lanes` are what is drawn: the full list, or the matches in `filter_arena`. The matches are laid out as single nodes without parents, because lanes between commits that are not shown would lie.
- The header reserves space for the search chip before drawing the branch and status. `Esc` in the graph or a click on the chip clears the filter. Cancelling the input, confirming with no match or jumping to a branch outside the results also clears it.
- The row with the uncommitted changes never matches. `hasChanges` therefore looks at `all_commits`.
- `gitte log --search TEXT` uses the same `git.matches` over the newest 3000 commits.

The search does not look into file contents or diffs. That would need `git log -S` and a second kind of result.

## Writing actions

Commit, push and pull run through `git.Repo.act`. Instead of an error the function returns an `Outcome` with a sentence that `git.explain` builds from the output of Git. `gitte` draws once before the call so that `committing…` is visible, and loads everything again afterwards. That drawing empties the `frame_arena`: allocate what the call needs after `App.busy`, not before.

- **Commit:** `git add -A`, then `git commit -m`. Before staging, `Repo.keepIndex` copies the index to `index.gitte`, and `Repo.settle` puts it back through `index.lock` with its old modification time when the commit fails, for example in a hook. Otherwise everything stays staged, and a later `git merge --abort` drops changes that had nothing to do with the merge. With the same time git still notices edits made in the same second. Not covered: gitte ending by a signal between the two steps. With paths, a path that is neither in the working directory nor in the index is left out of `git add`, because Git fails on it there; this is a file whose deletion is already staged, and `git commit -- <path>` still takes it. Every chosen path is passed as `:(top,literal)<path>`, so a name such as `note[1].txt` is never read as a pattern (audit S3). The uncommitted changes are listed with `git diff --numstat -z --no-renames`: names arrive unquoted, and a rename shows as one deleted and one added file, so every listed path can be handed back for a commit. Before the first commit the comparison runs against the empty tree instead of `HEAD` (audit S5). Lines of new files are counted by reading them, without a Git process per file. Hooks and signing apply as in the shell. Without a selection all changes go into the commit. The interface remembers deselected files only in memory (`App.skipped`), the index of Git stays untouched; the commit then runs as `git add -A -- <paths>` and `git commit -m <message> -- <paths>`. There is deliberately no view for "staged" and no selection of single lines, that would be more than gitte needs (2026-12-26). The message comes from a bar at the bottom over the full width, Git starts no editor. The bar is at the bottom and not in the middle on purpose, so that the graph stays visible (wish of Jonas Kwiedor, 2026-12-26). The field wraps to up to three lines.
- **Push:** `git push <remote> refs/heads/<branch>`, with `--set-upstream` while the branch does not track a branch of its own name. The full ref is passed since 2026-12-30, because git reads a branch name such as `+main` as a forced refspec, and because a bare `git push` follows `push.default` and can send the commits to another branch than the one gitte reports. The remote is the one Git is configured to push to (`branch.<name>.pushRemote`, `remote.pushDefault`, `branch.<name>.remote`), else the only remote, else `origin`. With several remotes, none configured and no `origin`, gitte stops and says how to choose; it used to take the first name in `git remote`, which could publish to the wrong place (audit of 2026-12-27, S1). Never with `--force`.
- **Pull:** `Repo.takeUpstream` fetches the remote of the branch with `--no-write-fetch-head`, resolves `@{upstream}` to a commit and merges exactly that commit, with `git merge --ff-only`. When Git reports that both sides have commits, the interface asks and merges with `--no-edit` and the message `Merge remote-tracking branch '<upstream>'`; as a command this needs `--merge`. It is not `git pull` since 2026-12-30, so that the commit can be checked before anything changes.
- **Ignored files are not replaced.** Git overwrites an ignored, untracked file without a word when an incoming commit has a file at that path, and an abort cannot bring it back because it was never an object. Before a pull and a merge, `Repo.ignoredInTheWay` lists the files the other side adds (`git diff --diff-filter=A HEAD...<target>`), keeps those that exist on disk and asks `git ls-files --others --ignored` about them; a revert does the same with the files its commit deleted. One hit refuses the action and names the file. A switch runs with `--no-overwrite-ignore`. There is no rebase.
- **Merge with conflicts:** `git.Repo.mergeState` reports a running merge and the files with a conflict. The merge is detected with `git show-ref --verify MERGE_HEAD`, which only accepts that exact name; `git rev-parse MERGE_HEAD` also resolves a tag or branch of that name. A conflict is an unmerged file in which `git grep` still finds a line that starts with seven or more `<` and a space, so a longer `conflict-marker-size` is seen too; the files are passed as `:(top,literal)`. So a file leaves the list as soon as someone cleaned it up in the editor, without `git add`. This does not see conflicts without markers (binary files, deleted against changed); there the state in the working directory counts. While conflicts are open the commit is locked. `git merge --abort` aborts. During a merge there is no file selection and no discard.
- **Switching and creating a branch:** `git switch <branch>`, for a branch only on the remote `git switch --track <remote>/<branch>`, new with `git switch --create <name> [<start>]`. In the name a space becomes `-` while typing.
- **Discard:** refused during a merge, for a submodule, and when a file and a non-empty folder swapped places at the path (git would delete the folder with everything in it). `git.Repo.discard` checks this itself, so the interface and the command behave the same; the same holds for the stash during a merge. If the file is in `HEAD`, `git restore --source=HEAD --staged --worktree`, otherwise `git rm --cached` and `git clean --force`. Paths go to Git as `:(top,literal)` so that special characters do not count as patterns. The interface always asks; the command `gitte discard` needs explicit paths and knows no "everything".
- **Fetch:** `git fetch --all --prune --no-write-fetch-head --quiet` on `r` and as a command. `FETCH_HEAD` is left alone because a pull running at the same time reads its merge targets from that file. When a remote fetches into refs outside `refs/remotes/`, as after `git clone --mirror`, pruning would delete local branches and the stash: there the fetch at startup is skipped and the one on request runs with `--no-prune` (`git.writesOutsideRemotes`). At startup the same fetch runs concurrently (`App.fetchInBackground`) and reports back with the event `refresh`; for this `core.sshCommand=ssh -o BatchMode=yes` is set, so that SSH does not ask for a passphrase in the terminal unasked. Whoever uses their own `core.sshCommand` therefore gets no fetch at startup, `r` uses the normal setting.
- **Amending the last commit:** `git commit --amend`, only while `HEAD` is not contained in the upstream (`git merge-base --is-ancestor HEAD @{upstream}`), otherwise the push would have to overwrite. The text of the old message below the first line is kept. With chosen files it runs `git commit --amend --only -- <paths>`, so other staged changes stay staged; an empty choice changes only the message (audit S2).
- **Stash:** `git stash push --include-untracked`, bring back with `git stash pop`, delete with `git stash drop`. The interface knows the stash by its commit hash and finds `stash@{n}` from it. When a stash collides with open changes Git keeps it; gitte does not show these conflicts as a merge (no `MERGE_HEAD`).
- **Merging and deleting a branch:** `git merge --no-edit <branch>` with the same conflict handling as the pull, `git.Repo.deleteBranch` checks itself and then deletes with `--force`: the name must match a branch exactly (so `Spike` does not delete `spike` on a file system that ignores case), the branch must not be open in a worktree, and `git rev-list -1 <branch> --not --exclude=<branch> --branches --remotes` must be empty, so every commit is on another local or remote branch. `git branch --delete` only compares with the upstream or with `HEAD`, which misses a detached `HEAD`. Not covered: a remote branch that was deleted on the server but not pruned here yet still counts. When a tag has the name of the branch, the merge passes `refs/heads/<branch>` or `refs/remotes/<branch>` with the usual message, because git would merge the tag. Branch names are read with `%(refname:lstrip=2)`; the short form turns into `heads/<name>` when a tag has the same name.
- **Undoing a commit:** `git revert --no-edit <hash>` (`git.Repo.revert`). A merge commit is refused before Git runs (`<hash>^2` exists), because the person would have to choose a parent. Before it runs, `git.Repo.openOperation` looks for a merge, revert, cherry-pick or rebase that is already open and refuses with its name. When the revert stops at a conflict, `git revert --abort` runs right away, but only when this revert left a `REVERT_HEAD`, and the action fails with a sentence; gitte has no view for a revert in progress, and `mergeState` only knows `MERGE_HEAD`. A commit whose changes the branch does not contain ends as "nothing to undo". The interface asks first, in normal color: nothing is lost, the commit can be undone again.
- **Worktrees:** `git worktree add` and `git worktree remove` without `--force` (`git.Repo.addWorktree`, `removeWorktree`). Removal resolves the given path and the listed worktrees, refuses the folder gitte runs in or one that contains it however the path is written, and sets `status.showUntrackedFiles=normal` for the call, since git otherwise deletes a folder with new files when the person turned that setting off. The interface never asks for a folder: `git.worktreePath` puts it next to the repository as `<repository>-<branch with - for />`. An existing local branch is checked out, a branch only on the remote gets a tracking branch, any other name becomes a new branch from the selected commit. A folder that exists is refused before Git runs. Removing asks first and is red, since a folder leaves the disk; Git refuses it while the folder has uncommitted changes, and the branch always stays. The folder gitte runs in cannot be removed.
- **Copy:** `y` writes the commit id, branch name, file path or worktree folder to the clipboard with OSC 52 through libvaxis. There is no other program involved, so it also works over SSH and in Rex. A terminal without OSC 52 ignores it silently.
- **Actions of the row:** `App.rowActions` returns the possible actions for the selected row. In the wide view they are only key hints in the footer; boxes and an action list in the detail column were tried and dropped, because they made the column restless (Jonas Kwiedor, 2026-12-26). The card in the narrow pane draws them as buttons over the full width.
- **Use with a finger:** below 60 columns and from 20 rows on the footer is a bar three rows high (`App.drawTabBar`), messages are in its top row. From 60 to 83 columns it is one row of clickable words: the tall bar looked too heavy in a narrow pane on a desktop (Jonas Kwiedor, 2026-12-27). Header and footer have no background colour of their own: a pane is rarely a whole number of rows high, the terminal paints the rest below the last row in that row's colour, and a coloured footer then looked taller than the header (Jonas Kwiedor, 2026-12-27). The buttons of the card and of the input bar share the full width there. `Hit.last_row` allows areas over several rows.
- `GIT_TERMINAL_PROMPT=0` is set so that Git does not ask for a password in the terminal and destroy the interface. Credentials have to come from the SSH agent or a credential helper. Reading calls (`Repo.read`, the jobs of the snapshot) carry the same environment as writing ones since 2026-12-30; in a partial clone `git show` fetches from the remote and asked otherwise.
- **ssh does not ask inside the interface.** After the first load `App.keepSshQuiet` sets `GIT_SSH_COMMAND` to the ssh command of the person (`GIT_SSH_COMMAND`, else `core.sshCommand`, else `ssh`) plus `-o BatchMode=yes`. A passphrase prompt shares the terminal with the input thread of gitte, which took part of the typed characters and ran the rest as keys. A key that needs its passphrase now fails with a sentence that names the ssh agent. The commands without an interface are not changed, there ssh may ask. Not covered: a gpg pinentry in the terminal and hooks that read from `/dev/tty`.
- **A dialog belongs to the state it was opened for.** `App.rememberState` keeps `HEAD`, the branch and whether a merge runs while no dialog is open. Before a commit or an amend `App.movedOn` compares them with the repository and reads the conflicts again; on a difference the dialog closes with a sentence. Another process, usually an agent, can commit, switch or merge while the dialog is open, and the interface reloads underneath it.
- **Pasted text is text.** Bracketed paste is on. A paste goes into an open text field as one line, with line breaks as spaces, and never submits; without a text field it is dropped. Before that a line break confirmed the dialog and the rest of the text ran as keys. A terminal that sends no paste markers still types the text.

Clickable areas are in `App.hits` with row and columns. Commit message, branch name, search, comments and all questions use the same input bar at the bottom. Destructive actions color it red. While the bar is open, `drawInput` replaces the footer, clears the underlying click targets and registers only the two visible buttons. Validation messages appear directly above them.

## Content that gitte did not write

Commit texts, author names, file names, branch names and the answers of a git host are written by other people. Three rules keep them from doing anything but being shown (2026-12-30, after an external review):

- **Git output is read with NUL between fields and a fixed number of fields.** `git log` and `git show` use `%x00`; a commit can contain any other byte, also the separators used before, and could add rows of its own to the log. A row only counts when its hash is 40 or 64 hex characters, parents likewise. Every revision goes to git after `--end-of-options`.
- **Text is cleaned before it is shown.** `text.clean` replaces control characters, C1 codes and bytes that are not valid UTF-8 with U+FFFD. `parseLog` and `parseDetails` clean what they return, `ui.put`, `ui.fit` and `ui.safe` clean everything that is drawn, and `Context.emit` cleans the output of every command, JSON included (the JSON escapes stay, a raw DEL or C1 code does not). `ui.safe` also replaces a grapheme cluster longer than 64 bytes: libvaxis 0.6.0 narrows its width to `u8` and aborts. A new direct call of `Window.print` has to pass its text through `ui.safe`.
- **The graph has at most `graph.max_lanes` (256) lanes for further parents**, and a parent that is named twice is drawn once. A commit object may list any number of parents.

The eight low findings that were still open after 0.5.2 were closed on 2026-12-30; what remains of them is named where the behaviour is described: no file lock around `review.jsonl`, a signal during a commit can still leave everything staged, and `gitte show` and the diff view load their patch without a time limit.

## Remote status

`src/forge.zig` shows the pipeline of the newest pushed commit and the open merge or pull request of the current branch. What the two services answer and which login they accept is in `docs/integrations/forges.md`.

- The remote is the one the branch tracks, otherwise `origin`. `forge.parseRemote` reads host and project path from HTTPS, `ssh://` and `git@host:path` addresses. `github.com` is GitHub, every other host counts as GitLab, because that is by far the most common self-hosted service. `git config gitte.forge github|gitlab|none` overrides this.
- Requests only go over HTTPS, through `std.http.Client`. No other program is called, `gh` and `glab` are not needed.
- The token comes from the environment when its host matches (`GITHUB_TOKEN`, `GH_TOKEN`, and `GITLAB_TOKEN` for gitlab.com or the host in `GITLAB_HOST`), otherwise from `git credential fill` for that host. A token from the environment is never sent to a host it was not meant for: when `GITLAB_HOST` is set, `GITLAB_TOKEN` belongs to that host only and no longer to gitlab.com as well. It goes out in the `authorization` field of `std.http.Client`, redirects are not followed, and an answer is read up to 1 MiB. Until 0.3.2 the token was passed as `privileged_headers`, which the client of Zig 0.17.1 checks but never writes, so every request went out without a login (audit S4, checked with a local server). Tokens are never printed or stored.
- The pipeline is only asked for when the newest commit is pushed, otherwise the remote does not know it. On GitHub the state is the worst of all check runs of the commit, on GitLab the status of the newest pipeline for the commit.
- `forge.create` opens a merge or pull request (`gitte request`, and `o` or the entry under `more` in the interface). It first asks for an open request of the branch and returns that one instead of creating a second. The target is the main branch of the remote as Git knows it (`refs/remotes/<remote>/HEAD`, `git.Repo.mainBranch`), the title defaults to the subject of the newest commit. The branch must be pushed. The entry only appears when the remote answered, the branch is pushed, is not the main branch and has no request, so it takes no room otherwise. In the interface the call runs in the foreground like push, behind `creating…`, with an arena of its own: `App.busy` draws, and drawing resets the frame arena, so nothing that is needed after `busy` may live there. What the services refuse comes back in their own words (`forge.parseProblem`).
- In the interface one task runs for the whole session (`App.remoteInBackground`). `App.askRemote` hands it a query after every reload whose branch, head or remote changed, and wakes it through an `Io.Event`. The result comes back in a fixed-size struct under a mutex with the event `remote`, so no memory crosses between the tasks. While a pipeline runs, and for a short while after a push from the interface, the task asks again every 10 seconds.
- The header shows a mark and a word for the pipeline and the number of the request, in the narrow view only the mark and the number. Nothing is shown when there is neither, when the host does not answer or when there is no login: the status is an extra, and a missing one is not an error in the interface. `gitte remote` says why.
- A click on the number, `Y`, or the entry in the more list copies the link of the request. gitte opens no browser.

## Review comments

A person comments on a line of a diff, and the agent reads the comments.

- In the diff view a click or tap on a line, or `c` for the first line on screen, opens the input bar. The comment is drawn under its line. The same action on a commented line edits it; saving it empty removes it. `y` copies all comments as text, for an agent that is not asked to read them itself.
- `DiffView.code_rows` remembers during drawing which line each screen row belongs to, so a click finds its line also after wrapped lines and comments.
- A comment belongs to a file, a line number and a side: `new` for added and unchanged lines with the number in the new version, `old` for removed lines with the number in the old one. It also keeps the text of the line and the revision of the diff, a full hash, a range as given, or empty for the uncommitted changes.
- Comments are in `review.jsonl` in the folder `gitte` of the Git directory, one JSON object per line. Like the control channel this is per worktree, never visible in the working directory and never committed. Only a missing file counts as "no comments". A file that cannot be read, or is larger than 4 MiB, is an error, and nothing is written over it; saving writes a draft and renames it.
- `gitte review --json` prints them, each with an `id` (a hash over place, line and text, `review.id`). `gitte review clear ID...` removes only those, so a comment the person wrote or changed after the agent read the list stays; without ids it removes all. There is no lock around the file: two writers in the same instant can still lose a comment. gitte does not track whether a comment is resolved: the agent reads, fixes and clears.
- Comments are not sent to GitLab or GitHub. They are a note from the person to their agent, not a code review for the team.

## Commands without an interface

Every action of the interface also exists as a command, so that agents can work without a pane. Interface and commands call the same functions in `git.zig`, so the same rules and error sentences apply everywhere.

The structure follows the `rex` CLI (checked on 2026-12-26 with Rex 1.0.1): commands grouped by reading and writing, per command a help with description, examples, usage and options, `--json` for machines. Ghostty was not installed on the machine and was not compared.

- Without `--json` the output is text for people and not a stable format. With `--json` the field names are the interface, they match the structs in `git.zig`, `forge.zig` and `review.zig`. Whoever renames a field there changes the interface.
- A failure ends with exit code 1. Without `--json`, `gitte: <sentence>` goes to stderr, with `--json`, `{"ok": false, "error": "<sentence>"}` goes to stdout.
- Writing commands answer with `"ok": true` and what changed.
- An argument that is not a command counts as a path for the interface. A folder named like a command therefore needs `./status`.

## Commit details

The details of the selected commit come from `git show --numstat`, which can take many seconds for a commit that changes a huge number of files, also one on a remote branch nobody checked out. So `App.detailsInBackground` runs it outside the interface thread: `loadDetails` hands over the hash and waits 40 ms, which is enough for a normal commit and keeps the column from flickering; after that the result arrives as the event `details`. A new selection cancels the running call, ten seconds and 8 MiB are the limits, and then the column says that the changes take too long to show. The uncommitted changes and `HEAD` still come from the snapshot. Not covered: `gitte show` and the diff view read their patch in one blocking call.

Files left out of a commit stay left out until the next successful commit (`App.skipped`), also when they are not changed for a moment, as between a stash and its return; `skipped_present` counts those that are changed right now. During a merge they stay out as well: `Repo.commitMerge` stages everything else and commits the index. A path the merge itself brought into the index (`Repo.mergedPaths`) is taken off the list, because the merge would be incomplete without it.

## Controlling a running gitte

`gitte reload` and `gitte select REVISION` act on every interface that is open for the same repository. `commit`, `push` and `pull` send `reload` by themselves afterwards.

The channel consists of files in the folder `gitte` of the Git directory (`git rev-parse --absolute-git-dir`), so separate per worktree and never visible in the working directory:

- The interface creates `<pid>.open` at startup, holds an exclusive lock on it while it runs (`control.register`) and deletes the file when it ends.
- A command writes `<pid>.draft` for every `.open` file and renames it to `<pid>.inbox`, so that the interface never reads half a message. The content is one line: `reload` or `select <hash>`.
- The interface checks every 100 ms whether its `.inbox` exists, reads it, deletes it and runs the message. Deleting is the acknowledgement.
- The command waits up to 1.5 seconds for it, once for all open instances together. If the file stays, the command tries the lock on `.open`: when it gets it, the process is dead and its files are removed; when not, the interface is only busy, for example in a push with a slow hook, stays registered and reads the message when it is free. Before 2026-12-30 a busy interface was unregistered and never heard of a later branch switch. `instances` in the answer only counts confirmed receivers.

Files instead of a socket, because `git` stays the only foreign program, no port and no path outside the repository is needed, and the channel works without Rex. `select` resolves the revision to a hash before sending, the interface never gets free input.

## Diff

`gitte` shows diffs itself and calls no pager. `git.Repo.patch` returns the text: for a revision `git show --format= --diff-merges=first-parent`, so that a merge commit shows its changes too, for a range `git diff`, for the uncommitted changes `git diff HEAD` plus `git diff --no-index /dev/null <file>` per untracked file.

`gitte show [REVISION] PATH...` and `gitte diff [REVISION] PATH...` limit the diff to files (`cli.scopeOf`). `git.matchesPath` compares every given path with the files of the full diff: the same path, a folder above it, or the end of the path after a `/`, so the file name alone is enough. The matching files then go to Git as `:(top,literal)` pathspecs, and to the floating pane after `--`. The first word counts as a revision when Git knows it as one, otherwise as a path; `--` forces paths. No match ends with exit code 1 before anything opens.

Decision with Jonas Kwiedor, 2026-12-27: when a person asks an agent for a diff, they want it in the conversation and not in a floating pane. An agent tool only renders what the agent writes in its answer, not the output of a command, so gitte cannot draw there itself. The skill therefore tells agents to print the patch from `gitte diff` as `diff` code blocks, and to open `gitte show` only for the diff view itself or for comments on lines.

The same view runs in three ways:

- without Rex in the same terminal, over the graph view
- in Rex as its own process `gitte show --here <revision>` in a floating pane
- when stdout is not a terminal, `gitte show` prints the patch as text

The view follows GitKraken: always one file, old and new line number on the left, added lines with a green and removed lines with a red background. From 100 columns on there is a column on the right with commit, author and the clickable file list. Below that it is dropped and a counter like `2/13` shows the position. Below 72 columns there is only one line number, below 34 none. Raw Git lines such as `index`, `---` or `@@ -1,2 +1,3 @@` do not appear, because only someone who can read patches understands them.

Long lines are wrapped, after a space when there is one in the back half of the line, otherwise hard. The indentation is kept. Scrolling moves by logical lines, so the view needs no precomputed line table.
- **File names** come from the `diff --git` line: without quotes it is `a/<name> b/<name>` with both halves equal, which also holds for a name that contains ` b/`; a renamed file takes `rename to`. Git quotes names with special characters, `diff.unquote` resolves that. Every patch call passes `--src-prefix=a/ --dst-prefix=b/`, since `diff.noprefix` or `diff.mnemonicPrefix` of the person would change the line.

## Memory

Five arenas with different lifetimes:

- `data_arena`: everything from `git`, emptied on every reload
- `filter_arena`: the commits a search matched, emptied when the search text changes
- `details_arena`: details of the selected commit, emptied on every change
- `diff_arena`: the open diff and its comments, emptied when it closes
- `frame_arena`: texts of one frame, emptied at the start of every drawing

libvaxis only stores references to the text in the cells. Formatted text therefore has to live until after `render`, so in the `frame_arena` and not on the stack.

The main loop only loads the details of a commit when no more input is waiting. So holding an arrow key does not start a `git show` for every step in between.
