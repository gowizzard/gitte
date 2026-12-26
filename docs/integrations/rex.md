# Rex

Geprüft am 2026-12-26 mit Rex Server 1.0.1 auf macOS.

## Erkennung

`gitte` läuft in Rex, wenn `REX_BLOCK` gesetzt ist. Der Wert ist die ID des eigenen Panes und dient als Anker für Splits.

## Diff öffnen

- **Split:** `rex split --block <REX_BLOCK> --split right --ratio 55 --cwd <repo> --label <text> --json -- <command>`. Die Antwort enthält `block_ids`, die erste ist der neue Pane.
- **Floating Pane:** `rex api call session.new_layer` mit `session_id` und `window_id` aus `rex whoami --json`, `bounds` als `[x, y, w, h]` in Anteilen des Fensters und einem `layout.block` mit `flavor` `com.superlogical.terminal.shell` und `options` `cwd` und `command`.
- **Schließen:** `rex block close <id>`. `gitte` merkt sich den zuletzt geöffneten Pane, schließt ihn vor dem nächsten und beim Beenden.
- Das Kommando im neuen Pane ist `gitte show --here <revision>`, also `gitte` selbst. Der Pane schließt sich, sobald die Diff-Ansicht mit `q` beendet wird. Den Pfad zum eigenen Programm liefert `std.process.executablePathAlloc`.

## gitte show

- Das Floating Pane trägt das Label `gitte show: <Revision>`. Jeder Aufruf ist ein eigener Prozess, deshalb sucht er vor dem Öffnen über `rex block list --json` nach Panes mit diesem Label und schließt sie.
- Die Revision wird vorher mit `git rev-parse --verify` geprüft. Sonst meldet der Befehl Erfolg, obwohl im Pane nur ein Git-Fehler steht.
- Ohne `--here` öffnet der Befehl in Rex das Floating Pane und kehrt zurück. Mit `--here` zeigt er den Diff im eigenen Terminal.

## Maus

Rex meldet Mauspositionen in Pixeln (SGR-Pixel-Modus). Wer Klicks mit `rex send` simuliert, muss Pixel schicken, nicht Zellen. Die Zellgröße liefert `rex block call -b <id> size`.

## Status

libvaxis meldet über das Program Status Protocol (OSC 7501) `working` beim Laden und `idle` danach, wenn das Terminal das Protokoll beantwortet.

## Block-Plugins

Block-Plugins (`rex.plugin`, `rex.block_type`) gibt es erst ab Server 1.1.0-preview.1. Sie sind laut Changelog experimentell und nicht dokumentiert. `gitte` nutzt sie nicht, siehe `docs/decisions/2026-12-26-standalone-tool-in-zig.md`.

## Vorsicht beim Testen

`rex send-key` und `rex capture` ohne gültige Block-ID treffen den eigenen Pane. Eine leere Variable schickt die Tasten also in die laufende Agenten-Sitzung. Vor jedem Aufruf prüfen, dass die ID mit `block:` beginnt. In zsh ist `float` ein eingebauter Befehl und taugt nicht als Funktionsname.

## Testen

```sh
rex split --json --focus=false --split=below --keep-open -c <repo> -- zig-out/bin/gitte
rex send-key -b <id> j j enter
rex capture -b <id> --trim
```

Für die schmale Ansicht einen Floating Pane mit `bounds` von etwa `[0.8, 0.02, 0.17, 0.7]` öffnen und die Breite mit `rex block call -b <id> size` prüfen.
