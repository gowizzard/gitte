# Security and data safety audit of the six everyday actions

30 December 2026 · Branch `feat/everyday-gaps` before its merge · Zig 0.17.1, git 2.98.0 on macOS

Subject: the code that came with lines left out of a commit, one side of a conflict, copying a commit, tags, the history and last author of a file, and going back with the list of lost commits (`docs/decisions/2026-12-30-everyday-gaps.md`).

**The worst findings were about files Git does not protect.** Going back, copying a commit and making a branch at a commit could replace or delete an ignored file without a word, and settling a conflict for one side could be steered by the content of the incoming branch. All confirmed findings are fixed on this branch, each with a test against a real repository in `src/git_test.zig`.

## How it was done

Three reviewers worked independently on the same code with different questions, without seeing each other's work, each in throwaway repositories with the built binary:

1. how arguments reach `git` (option injection, names that resolve to the wrong thing),
2. whether a person can lose work or get a wrong commit,
3. content from others reaching the terminal, a buffer, an index or an unbounded loop.

Two further reviewers then got the findings of the first three, split so that nobody checked their own, with the instruction to disprove them on a frozen copy of the build. All findings held; two were narrower than stated, and the second round added two of its own (marked "round 2"). After the fixes a sixth reviewer repeated every case against the fixed build and looked for ways around the fixes, see "Check of the fixes". A seventh reviewer checked the fixes from that check. The three small changes after the seventh were checked by an eighth, and what followed by a ninth. The ninth found the probe for case folding wrong when the Git directory lies on another volume, and that names differing in the case of a letter outside ASCII were still replaced. The final version handles both; it was run by hand in the ninth reviewer's cases (two volumes, `Über.log` against `über.log`, a case-sensitive disk image) and is covered by a test, but not seen by a further reviewer.

Found by more than one first-round reviewer on their own: the conflict markers (all three), the text conversion filter, the root commit in `pick`, equal blocks of lines, the unreadable choice.

## Findings and changes

| Severity | Finding | Change |
| --- | --- | --- |
| High | `gitte reset` replaced an ignored file that the target commit tracks. `git reset --keep` does not look at ignored files. | `Repo.moveBack` checks every path that differs between the two commits and refuses with the name of the file. |
| High | `gitte pick` of a commit that changes a file this branch deleted wrote that file over an ignored local one, and the automatic abort then deleted it, with the message "nothing was changed". A commit without a parent skipped the check altogether. The same modify/delete case existed for merge and pull since 0.5.2. | The check covers every path the incoming side touches, not only added files, and runs before the cherry-pick. Root commits are read with `git diff-tree --root`. A failing check refuses instead of passing. |
| High | Settling a conflict for one side parsed the markers in the working file. Marker lines inside the content of the other side brought its lines into "my side"; a line of seven `=` in a heading cut a side in two; an example of a conflict in a document was rewritten. | The three versions in the index are merged again with `git merge-file --ours` or `--theirs`. Nothing in the working file is parsed. |
| High | When the markers could not be parsed (a stray marker line, longer markers through `conflict-marker-size`, a file over 8 MiB), the whole file of one side was taken and the result reported as settled. What the other side had changed elsewhere in the file was gone. | A whole side is taken only for binary files, files only one side still has and files with a merge driver of their own. A file whose markers are gone counts as settled by hand and is left alone. |
| Medium | A new branch at a commit (`gitte switch -c NAME HASH`, also the way back for a lost commit) replaced an ignored file. | `--no-overwrite-ignore`, as switching already had. |
| Medium | Round 2: merge and pull replaced an ignored *file* with a folder of the same name, because only the exact incoming path was looked at. | `Repo.refuseIgnored` also checks every parent of an incoming path that exists as something other than a folder. It no longer stops after 500 paths. |
| Medium | A tag named like a branch, or like the short id of a commit, took its place in `pick`, `reset`, `tag NAME REVISION`, `blame --at` and, round 2, `revert`. Tags arrive with a fetch, so someone with the right to push tags could make `gitte pick feature` copy another commit. | `Repo.resolve` prefers branches, then remote branches, then looks a hexadecimal name up as an object, and only then asks Git in general. Every writing command passes the resulting full hash on. |
| Medium | During a rebase started outside gitte, `resolve --mine` kept the other branch, because Git swaps the sides there. | Refused during a rebase. |
| Medium | The `more` list indexed past its end when it became shorter while open, for example after an agent ran a command, and the person pressed up. The interface ended. | The position is limited to the list. |
| Medium | During a merge, lines left out before were committed and the choice deleted. | A file with lines left out stays out of the merge commit as a whole and the choice is kept. Git only starts a merge when it does not touch such a file. |
| Medium | `gitte commit` without paths committed lines the person had left out in the interface and deleted the choice. | The command follows the choice and reports `left_out`. |
| Medium | Deleting a tag could leave its commits reachable from nothing, and `gitte lost` only knows commits this folder once had checked out. | Refused while the tag alone holds its commits. |
| Low | A date after the year 9999 in a commit ended `gitte blame` and the comment bar with a panic. | The day is limited to 9999-12-31. |
| Low | A choice of lines that could not be read, or was larger than 1 MiB, counted as "nothing left out", so everything was committed. | It stops the commit. At most 4096 blocks are read. |
| Low | With a `textconv` filter in the configuration, a commit of chosen lines could contain the filtered text instead of the text in the file. | The diffs that feed the selection run with `--no-textconv`. |
| Low | A commit of chosen lines emptied the index, and going back reset it. Content staged with `git add` that differed from the file in the folder was left only as an unreachable object. | Both refuse in exactly that case. Staged content equal to the folder is not affected. |
| Low | Two equal blocks of lines in one file share their id. Leaving one out blocked every commit until it was put back. | Both are left out together, as the interface shows them. |
| Low | `gitte tag` accepted `refs/heads/main`, `heads/main`, `main`, `@`, `FETCH_HEAD` and names of remote branches. Round 2: a fetched tag `refs/heads/main` made `gitte push` fail for everyone with "matches more than one". | These names are refused. The push no longer names the branch as its source, see "Check of the fixes". |
| Low | The file was written directly, also through a parent folder replaced by a symlink during the merge. | The result goes through the index and `git checkout-index`, which does not follow such a link. |
| Low | `resolve --theirs` on a file their side deleted printed "kept their lines". A new file in the way of `reset` gave the advice to discard changes. | The result names removed files. The message for a file in the way says to move it away. |

## Accepted as it is

- `gitte tag v1 -m --json` takes `--json` as the message and still prints JSON. `commit -m` and `stash -m` have done the same since they exist; an option always takes the next word.
- `gitte tag push NAME` and `gitte tag delete NAME` make `push` and `delete` unusable as tag names from the command line.
- `selection.patch` in the Git directory has a fixed name. Two commits of chosen lines at the same moment in one folder could collide; Git's own index lock makes one of them fail.
- A search for `file:` and `gitte lost` run `git` in the foreground without a time limit. Not measured on a very large history.
- `Repo.settle` checks for `index.lock` and then renames onto it; another Git process could take the lock in between. Older code, outside this audit.

## Checked without a finding

- No option injection: revisions with a leading `-` are refused, only full hashes reach `cherry-pick`, `reset`, `tag`, `rev-list`, `merge-base`, `blame` and `cat-file`, and they stand behind `--end-of-options`. Tag names are looked up with `show-ref --verify`, so `../heads/x`, `v1~0` or `a:b` find nothing. The push of a tag has no `+`.
- Paths: `blame`, `log --file` and `resolve` refuse absolute paths, `..`, pathspec magic and symlinks, and use `:(top,literal)`.
- Escape sequences in author names, subjects, reflog messages, tag names and file names reach neither the text nor the JSON output nor the interface.
- Fixed buffers, short hashes and casts in the new interface code are bounded. Blame output cannot be steered by file content. The blame for the comment bar is cancelled after 400 ms and its process ends.
- A commit of chosen lines with CRLF, no final newline, binary files, deletions, mode changes, symlinks, submodules, unusual file names and a range of diff settings committed exactly the chosen lines and left the folder untouched. A failing hook puts the index back.

## How to check again

`zig build test` runs the cases of the table against real repositories in a temporary folder (`src/git_test.zig`); the tests named after the finding are the quickest way to see what a fix has to hold. For the interface, `src/app.zig` has the test for the `more` list that got shorter.

## Check of the fixes

A sixth reviewer repeated every case against the fixed build and tried to get around each fix. Five fixes held as they were. The others had gaps or side effects, which are closed as well:

| What the check found | Change |
| --- | --- |
| The first fix for the push named `HEAD` as the source. A fetched tag called `HEAD` then made `gitte push` send the commit of the tag and report success. | The push names the full hash of the branch as its source and writes the upstream into the configuration itself. |
| The check for ignored files missed a file whose name differs only in case from the incoming one, on a file system that does not tell them apart. | The check asks Git without regard to case. |
| When this branch renamed a folder and the other side added a file to the old one, Git moved the incoming file into the renamed folder, past the check. | Merge, pull, copy, undo and restoring a stash run with `merge.directoryRenames=false`, so files land where the check looked. |
| Undo and restoring a stash had the modify/delete case that was fixed for copy and merge. | Both check every path they touch. |
| A binary file in conflict was refused as "not in conflict", because the test for markers came first. | The merge of the three versions decides first; a binary file is taken whole. |
| A file with two conflicts, one already settled by hand, was rebuilt from the index, and the hand work was gone. | Refused when the file has fewer conflicts left than the three versions produce. |
| When writing the file failed, the index already counted it as settled, and the next commit contained the markers. | The index entry is put back (`git update-index --unresolve`). |
| A folder that had taken the place of the file was deleted with its content. | Refused. |
| `feature~1` and `feature^` still went through a tag named `feature`; `gitte switch -c NAME ID` still preferred a tag named like the short id. | The part before `~` or `^` is resolved first; a hexadecimal start for a new branch goes through `Repo.resolve`. |
| Tag names of digits only, such as a date, were refused. | Only refused when a commit id really starts like that. |
| `gitte commit --amend` took lines the person had left out. More than 4096 blocks or a damaged line in the stored choice counted as fewer blocks, so the rest was committed. | Amend refuses while lines are left out. A choice with a damaged line or too many blocks is unreadable as a whole and stops the commit. |

A seventh reviewer then checked these changes in turn. Five of eight held; three needed one more step:

| What the second check found | Change |
| --- | --- |
| The check without regard to case also ran on file systems that do tell case apart, and refused a merge over an unrelated ignored `readme.md` next to a tracked `README.md`. | gitte no longer guesses how the file system compares names. For every incoming path it asks the file system whether something is there, reads the folder to learn the name that entry really has, and asks Git about that name (`Repo.namesOnDisk`). Two earlier versions failed under review: trusting `core.ignorecase` (eighth reviewer: off on a folding disk) and probing next to the Git directory (ninth reviewer: Git directory and working folder on different volumes). |
| `gitte switch -c NAME feature~1` still went past `Repo.resolve` and followed a tag named `feature`; `gitte switch -c NAME feature` was refused as ambiguous. | Every start of a new branch is resolved first. A remote branch is passed as its full ref, so the upstream is still set. |
| A tag name of 40 hexadecimal digits was accepted, which Git reads as an object id. | Refused. |

After the ninth review the last way to lose hand work in a conflict was closed as well: a side is only taken for a file that still reads as Git wrote it (`conflict.untouched`), so a line typed into it, with all markers still there, refuses the action instead of vanishing. Checked by hand with the conflict styles `merge`, `diff3` and `zdiff3` and with `core.autocrlf`.

A tenth reviewer checked that and the changes to the interface. Everything in the interface held, and so did the push message and every case of the ignored files that earlier reviews had named. Three findings were fixed afterwards and run again in the reviewer's own repositories:

| Found by the tenth reviewer | Change |
| --- | --- |
| The comparison refused files nobody had touched when the working file is not stored as written: the `ident` attribute, a smudge filter, a conflict style changed after the merge, `git checkout --conflict=diff3`. | The file is compared in the three conflict styles, as it lies there and in the form Git would store (`git hash-object --path`), and counts as untouched when any of them fits (`Repo.asGitWroteIt`). |
| A hard link to the ignored file under a name that is not ignored could come first in the folder and hide it. | Every entry with the same inode is asked about. |
| Reading the folder for every incoming path made a merge of 1000 files in a folder of 5000 take 3 seconds instead of 0.3. | A folder is read once per action; entries are only looked at closer when the exact name is missing. 0.34 seconds in the same case. |

An eleventh reviewer checked these three. The comparison and the hard links held in every setup tried (`ident`, filters, changed styles, `eol=crlf`, `core.autocrlf`, longer markers; 28 combinations of command and link). Two things were changed once more, and a twelfth reviewer confirmed both, together with 36 runs of the ignored-file cases and the short forms of the interface at 27 columns, without a finding:

- The folder listing was searched name by name, so 5000 incoming files in a folder of 20000 took 5 seconds, and 1000 files renamed in case only took almost 6. Names are now looked up in a hash table and the inodes of a folder are read once: 1.4 seconds (plain `git merge` 1.15) and 0.33 seconds.
- A file stored with `working-tree-encoding=UTF-16` was answered with "that file is not in conflict", because the markers were looked for in the bytes on disk. They are now also looked for in the form Git would store.

Accepted: a clean filter that itself throws a hand-typed line away (`grep -v DEBUG`) hides that line from the comparison, since Git would never have stored it. Hand edits the comparison is blind to by design: the text after a marker, the length of a marker, line endings, and empty lines at the end of the file.

Known and left as they are:

- A tag `refs/heads/main` that exists on the remote still makes a push fail, because Git matches the destination by its short-name rules and offers no fuller name. Nothing wrong is pushed, and gitte now says what to do: "the remote has a tag and a branch that Git cannot tell apart, delete that tag on the remote".
- A new branch started from `refs/remotes/origin/x` written out in full, or with `branch.autoSetupMerge` set to `always` or `inherit`, gets no upstream, because the start is passed as a hash. The usual `origin/x` sets it.
- With `merge.directoryRenames=false`, a file the other side adds to a folder this side renamed stays under the old folder name instead of stopping the merge with a question.
- A folder that took the place of a file in conflict is not listed as a conflict by `gitte status`, so the merge can be committed in that state. An unsettled conflict in a binary file is not listed either. Both are older than this branch.

- `resolve --mine` keeps the file mode of my side, also when only their side changed it.
- A file whose name starts with `-` cannot be settled with `gitte resolve`.
- A tag of hexadecimal digits that existed before loses against a commit id with the same start.
- `gitte diff REVISION` is read-only and still asks Git directly, so a tag wins over a branch of the same name there.
- Conflict markers shorter than seven characters (`conflict-marker-size` below 7) are not seen as a conflict anywhere in gitte.
