# libvaxis and Zig 0.17

Verified on 2026-12-26 with Zig 0.17.1 and libvaxis 0.6.0 (commit `57da78d`).

- **Dependencies are stored as archives in the cache.** Zig 0.17 unpacks them into `zig-pkg/` in the project at build time. The folder is in `.gitignore`. To look up the API, search there or in the archive under `~/.cache/zig/p/`.
- **The loop already translates mouse events.** `vaxis.Loop` calls `translateMouse` itself. A second call runs into an assertion in pixel mode and terminates the program.
- **`std.Io.File.Writer.init` writes positionally.** If stdout is a file, every process overwrites from position 0. Use `initStreaming` for output, otherwise messages are lost when an agent redirects the output into a file.
- **Cells only store references to the text.** `Window.print` with `commit = false` only measures how many rows a wrapped text needs.
- **Initial size:** `loop.start()` sends a `winsize` event itself, so calling `resize` at startup is not necessary.
- **Renamed functions in `std.mem`:** `find`, `findScalar`, `cut`, `cutPrefix`, `cutSuffix`, `trimStart`, `trimEnd` instead of the former `indexOf` and `trimLeft` names.
- **libvaxis logs what it detects.** At startup it writes lines such as `info(vaxis): kitty graphics capability detected` to stderr, which is the terminal. They landed on the alternate screen and flashed up before the first frame, in debug builds and with `info` also in release builds. `src/main.zig` therefore sets `std_options.log_level` to `.err` (seen on 2026-12-29).
