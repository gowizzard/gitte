# Configuration lives in `git config`, without Lua

- Date: 2026-12-28

## Reason

The question was whether gitte should get a configuration folder with Lua, as Rex, WezTerm and Neovim have, so that people can build their own configuration and perhaps their own layout.

## Decision

gitte is configured with `git config` in the namespace `gitte.*`. It needs no file format and no parser of its own, works globally and per repository with the rules people know from Git, and an agent reads and sets it with one command. `gitte.forge` already works this way.

There is no Lua for now. Jonas Kwiedor agreed to this order on 2026-12-28:

1. Switches in `gitte.*`, see `docs/product.md` for the planned ones.
2. When people ask for actions of their own: named commands in the configuration that appear under `more` and start a program.
3. Lua only when people fail at step 2 in a concrete way, so that the interface follows real examples.

Logic around gitte is already possible from outside: every action is a command with `--json`, and an open gitte follows `reload` and `select`. Rex users write that in Lua there, everyone else in a script, a Git hook or through an agent.

The layout is not configurable. It follows the width of the terminal, and every further layout would have to be checked at 27, 45 and 80 columns.

## Rejected

- **Lua now:** it contradicts the first principle in `docs/product.md`, that anyone can use gitte without setting it up. An interface for Lua would fix the internals right before the planned review of the interface. An interpreter would be a new dependency in a single static binary for four platforms, on a Zig version whose standard library still changes. Configuration that runs code is also an attack surface, since agents start gitte in any repository.
- **A configuration file of its own**, as Ghostty has with `key = value`: possible later, but it adds a second place next to `git config` without a need for it yet.
- **Configurable display**, such as highlighting ticket numbers: the one thing that cannot be done from outside. It would split up the look that is meant to stay the same for everyone.

Open: if gitte is to be positioned for people who like to tinker, as Rex is, Lua becomes a selling point and this decision should be looked at again.
