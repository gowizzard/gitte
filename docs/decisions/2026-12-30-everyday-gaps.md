# Six everyday actions come in, and the footer gets shorter

- Date: 2026-12-30

## Reason

A comparison with lazygit, gitui, tig, GitKraken and Fork on 2026-12-30 named six things people miss in daily work: committing only some lines of a file, settling a conflict without an editor, copying a commit to another branch, tags, the history and last author of a file, and going back to an earlier commit with a way to find what was left behind. On 2026-12-26 three of them (cherry-pick, creating tags, selection of individual lines) had been left out on purpose. Jonas Kwiedor asked for all six on 2026-12-30, on the condition that the tool stays clean: not more input, no nesting, and fewer entries in the footer than before.

## Decision

All six are built, and none of them gets a place of its own on the screen:

- **Lines in or out:** in the diff of the uncommitted changes every block of lines (a hunk) has the same checkmark the files have. The choice is a block, not a single line.
- **Conflicts:** a file in conflict gets `keep my lines` and `keep their lines` under `more`. Only the places where both sides changed the same lines are decided; everything else the merge brought stays.
- **Copying a commit:** `copy this commit to <branch>` under `more`, on commits that are not in the history of the current branch. If it does not fit without conflicts, nothing is changed.
- **Tags:** `tag this commit` under `more`, and on a tagged commit `push the tag` and `delete the tag`.
- **History and last author:** `history of this file` under `more` turns into the search `file:<path>`, so it uses the search that exists. The last author of a line appears in the comment bar that a tap on the line opens anyway.
- **Going back:** `move <branch> back to this commit` under `more`, only on commits of the own history and only while nothing after them is pushed. `find lost commits` lists what no branch or tag contains any more and makes a branch from the chosen one.

Every one of them is also a command with `--json`: `pick`, `tag`, `reset`, `lost`, `blame`, `resolve`, and `log --file`.

The footer shows at most four entries at every width: opening the selected row, the one write action that is due (commit, else push, else pull), the branch list, and `more`. Stash, amend, switch, merge, delete, pull and push moved into `more`, which is split by one line into the actions of the selected row and those of the repository. A test holds the limit of four.

## Rejected

- **Rebase with reordering** stays out. It is the action with which people without Git knowledge lose work most easily, and `reset` plus `pick` cover the common cases.
- **Choosing single lines** instead of blocks: it needs a cursor inside the diff and a second selection model. A block is one tap.
- **Deciding every conflict on its own** in the diff view: the same argument, and an agent or an editor does this better. The file as a whole is one decision here.
- **A view of its own for blame or for the history of a file:** a new view has to hold at 27 columns and adds a place to get lost in. The search and the comment bar were already there.
- **A conflict that stops a copied commit halfway**, as `git cherry-pick` does: a second kind of unfinished state next to the merge. gitte aborts and says so, as it does for an undo.
- **Bisect and submodules** stay out, nobody asked for them.

Replaces the list "Deliberately not planned" of 2026-12-26 in `docs/product.md`.
