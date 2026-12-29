# Rex

Verified on 2026-12-26 with Rex Server 1.0.1 on macOS.

## Detection

`gitte` runs in Rex when `REX_BLOCK` is set. The value is the ID of its own pane and serves as the anchor for splits.

## Opening the diff

- **Split:** `rex split --block <REX_BLOCK> --split right --ratio 55 --cwd <repo> --label <text> --json -- <command>`. The response contains `block_ids`; the first one is the new pane.
- **Floating pane:** `rex api call session.new_layer` with `session_id` and `window_id` from `rex whoami --json`, `bounds` as `[x, y, w, h]` in fractions of the window, and a `layout.block` with `flavor` `com.superlogical.terminal.shell` and the `options` `cwd` and `command`.
- **Closing:** `rex block close <id>`. `gitte` remembers the pane it opened last, closes it before the next one and on exit.
- The command in the new pane is `gitte show --here <revision>`, that is `gitte` itself. The pane closes as soon as the diff view is quit with `q`. The path to its own executable comes from `std.process.executablePathAlloc`.

## gitte show

- The floating pane has the label `gitte show: <revision>`. Every call is a separate process, so before opening it searches `rex block list --json` for panes with this label and closes them.
- The revision is verified beforehand with `git rev-parse --verify`. Otherwise the command would report success although the pane only shows a Git error.
- Without `--here` the command opens the floating pane in Rex and returns. With `--here` it shows the diff in its own terminal.

## Mouse

Rex reports mouse positions in pixels (SGR pixel mode). Whoever simulates clicks with `rex send` has to send pixels, not cells. The cell size comes from `rex block call -b <id> size`.

## Status

libvaxis reports `working` while loading and `idle` afterwards through the Program Status Protocol (OSC 7501), if the terminal answers the protocol.

## Block plugins

Block plugins (`rex.plugin`, `rex.block_type`) only exist from Server 1.1.0-preview.1 on. According to the changelog they are experimental and undocumented. `gitte` does not use them, see `docs/decisions/2026-12-26-standalone-tool-in-zig.md`.

## Caution when testing

`rex send-key` and `rex capture` without a valid block ID hit the pane you are in. An empty variable therefore sends the keys into the running agent session. Before every call, check that the ID starts with `block:`. In zsh `float` is a builtin command and cannot be used as a function name.

## Testing

`rex capture` shows the text layer, so the commit markers and the label text. It omits the Kitty graphics: the graph lines, the rounded label ends and the branch names inside labels appear as spaces. Use `NO_COLOR=1` to check the text fallback. The tests in `graph_view.zig` and `app.zig` cover the line segments and their placements.

```sh
rex split --json --focus=false --split=below --keep-open -c <repo> -- zig-out/bin/gitte
rex send-key -b <id> j j enter
rex capture -b <id> --trim
```

For the narrow view, open a floating pane with `bounds` of about `[0.8, 0.02, 0.17, 0.7]` and check the width with `rex block call -b <id> size`.
