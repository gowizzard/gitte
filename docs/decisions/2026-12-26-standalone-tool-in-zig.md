# gitte is a standalone Zig program, not a Rex plugin

- Date: 2026-12-26

## Reason

Wanted was a Git client for the terminal that is simpler than LazyGit, looks like GitKraken, fits Rex, works together with agents and stays readable on the iPhone. Open was whether it becomes a Rex plugin, a standalone program or both, and in which language.

## Decision

`gitte` is a standalone terminal program in Zig with libvaxis. The connection to Rex runs through the `rex` CLI and lives only in `src/rex.zig`. Git is used through the `git` CLI, so that configuration, hooks and signatures apply unchanged and worktrees work completely.

Jonas Kwiedor chose Zig. In favour of Zig: Rex builds on libghostty, and libvaxis brings mouse, Kitty keyboard, Kitty graphics and the Program Status Protocol.

## Rejected

- **Rex plugin:** block plugins only exist from the preview server 1.1.0 on, they are undocumented and still change. The productive machine runs 1.0.1 and is not meant to move to the preview channel. A plugin written entirely in Lua would also only run in Rex. Jonas Kwiedor rejected the plugin for now on 2026-12-26, also as an additional layer. It is no longer in the order in `docs/product.md`.
- **Go with Bubble Tea:** would have matched the other projects and would need less maintenance because the language is stable. Zig is not at 1.0 yet, which is why the version is pinned.
- **Git library instead of the CLI:** implementations of their own do not cover worktrees, hooks and signatures completely.
