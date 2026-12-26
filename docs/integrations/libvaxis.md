# libvaxis und Zig 0.17

Geprüft am 2026-12-26 mit Zig 0.17.1 und libvaxis 0.6.0 (Commit `57da78d`).

- **Abhängigkeiten liegen als Archiv im Cache.** Zig 0.17 entpackt sie beim Bauen nach `zig-pkg/` im Projekt. Der Ordner ist in `.gitignore`. Zum Nachlesen der API dort oder im Archiv unter `~/.cache/zig/p/` suchen.
- **Die Schleife übersetzt Mausereignisse schon.** `vaxis.Loop` ruft `translateMouse` selbst auf. Ein zweiter Aufruf läuft im Pixel-Modus in eine Assertion und beendet das Programm.
- **`std.Io.File.Writer.init` schreibt positionsbezogen.** Ist stdout eine Datei, überschreibt jeder Prozess ab Position 0. Für Ausgaben `initStreaming` verwenden, sonst gehen Meldungen verloren, wenn ein Agent die Ausgabe in eine Datei umleitet.
- **Zellen speichern nur Verweise auf Text.** `Window.print` mit `commit = false` misst nur, wie viele Zeilen ein umbrochener Text braucht.
- **Erste Größe:** `loop.start()` schickt selbst ein `winsize`-Ereignis, ein eigener Aufruf von `resize` beim Start ist nicht nötig.
- **Umbenannte Funktionen in `std.mem`:** `find`, `findScalar`, `cut`, `cutPrefix`, `cutSuffix`, `trimStart`, `trimEnd` statt der früheren `indexOf`- und `trimLeft`-Namen.
