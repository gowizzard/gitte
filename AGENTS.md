# gitte

Git client for the terminal with commit graph, worktrees and branches, built for Rex and for working with agents. Written in Zig with libvaxis.

## Commands

- `zig build`: builds `zig-out/bin/gitte`
- `zig build test`: runs all tests
- `zig build run -- <path>`: starts gitte for a repository
- `gitte show [REVISION]`: shows changes, in Rex as a floating pane
- `gitte status|log|branches|diff|remote|request|review|commit|push|pull|fetch|switch|merge|delete|stash|discard|abort|revert|pick|reset|tag|lost|blame|resolve|worktree --json`: the same actions without an interface, for agents
- `gitte reload`, `gitte select REVISION`: control an open gitte
- `gitte skill`, `gitte skill install [AGENT...]`: print the skill in `skills/gitte/SKILL.md` or install it for coding agents
- `gitte knit`: shows the moving logo, for fun; deliberately not in the help and not in the interface. `src/mascot_shapes.zig` is exported from `src/logo.ts` of the website project and `src/mascot.zig` follows its `src/ascii.ts`

## Rules

- Zig is pinned to 0.17.1. The standard library changes a lot between versions, so check against the installed version and the libvaxis source, do not write from memory.
- Simplicity comes before feature scope, see `docs/product.md`.
- At runtime, `git` is the only external program. Do not call `glab`, `gh`, `less` or any other tool. `rex` only when `REX_BLOCK` is set. GitLab and GitHub are asked over HTTPS in `src/forge.zig`.
- The interface must never look overloaded. A new action goes into the `more` list, not into the footer or onto the screen, see `docs/product.md`. The footer has at most four entries, and a test holds that.
- Git always runs through the `git` CLI, never through a library.
- `src/git.zig`, `src/graph.zig`, `src/diff.zig`, `src/forge.zig` and `src/review.zig` know neither libvaxis nor Rex and stay testable without a terminal.
- Start every view in a Rex pane and check it with `rex capture`, also at about 45 and at 27 columns.
- No inline comments in code.

## Documentation

- `docs/product.md`: read before every new feature, contains principles and order
- `docs/architecture.md`: read before changes to modules, layout or memory management
- `docs/integrations/rex.md`: read before changes to splits, floating panes, mouse or status
- `docs/integrations/libvaxis.md`: read before changes to input, drawing or output
- `docs/integrations/forges.md`: read before changes to the pipeline and merge request status, contains what GitLab and GitHub answer and which login they accept
- `CONTRIBUTING.md`: rules for contributors and the demo data
- `docs/operations.md`: read before a release or changes to `.github/` and `scripts/package.sh`
- `docs/decisions/`: decisions with reasoning
