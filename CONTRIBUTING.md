# Contributing to Gitte

Thank you for wanting to help. Gitte is a small project maintained in spare time, so a few minutes with this page save both of us a round trip.

## Before you start

- **Bugs:** open an issue with what you did, what you expected, what happened, your terminal and the output of `gitte --version`. A screenshot helps a lot with anything visual.
- **Features:** open an issue first. Gitte puts simplicity before feature scope, and some things are left out on purpose: rebase with reordering, cherry-pick, creating tags, bisect, submodules and selecting single lines. `docs/product.md` has the principles and the order of work.
- **Small fixes** such as typos or an obviously wrong message can go straight into a pull request.

## Development

You need Zig 0.17.1 and Git. The Zig version is pinned because the standard library changes a lot between versions.

```bash
zig build
zig build test
zig build run -- /path/to/repository
```

The program is then at `zig-out/bin/gitte`.

## Rules

- At runtime `git` is the only external program. Git always runs through the `git` CLI, never through a library.
- `src/git.zig`, `src/graph.zig` and `src/diff.zig` know neither libvaxis nor Rex and stay testable without a terminal.
- No inline comments. Name things so that the code explains itself.
- Every view has to work in a narrow terminal. Check it at about 45 and at 27 columns.
- Add or adapt a test when you change behaviour in `src/git.zig`, `src/graph.zig`, `src/diff.zig` or `src/cli.zig`.
- When you change something the README or `docs/` describes, update it in the same pull request.

`AGENTS.md` lists which file under `docs/` to read before which kind of change.

## Pull requests

- Branch from `main` and keep one topic per pull request.
- Commit messages follow [Conventional Commits](https://www.conventionalcommits.org), in English, lowercase and imperative: `fix: explain a rejected push`. The release notes are generated from them.
- `zig fmt --check src build.zig build.zig.zon`, `zig build` and `zig build test` must pass. The pipeline runs all three.
- You may use AI tools. You must understand and be able to explain every line you submit.

## Demo data

```bash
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

```bash
scripts/demo.sh --commits 500
```


## Recording the demo

The animation in the README is recorded with [VHS](https://github.com/charmbracelet/vhs) from `docs/demo.tape`:

```bash
scripts/demo.sh
PATH="$PWD/zig-out/bin:$PATH" vhs docs/demo.tape
```

## Code of conduct

This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md). By taking part you agree to keep to it.
