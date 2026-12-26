# gitte ist ein eigenständiges Zig-Programm, kein Rex-Plugin

- Datum: 2026-12-26

## Anlass

Gesucht war ein Git-Client für das Terminal, der einfacher ist als LazyGit, optisch an GitKraken erinnert, zu Rex passt, mit Agenten zusammenarbeitet und auf dem iPhone lesbar bleibt. Offen war, ob er als Rex-Plugin, als eigenständiges Programm oder als beides entsteht, und in welcher Sprache.

## Entscheidung

`gitte` ist ein eigenständiges Terminal-Programm in Zig mit libvaxis. Die Anbindung an Rex läuft über die `rex`-CLI und liegt allein in `src/rex.zig`. Git wird über die `git`-CLI angesprochen, damit Konfiguration, Hooks und Signaturen unverändert gelten und Worktrees vollständig funktionieren.

Zig hat Jonas Kwiedor gewählt. Für Zig spricht, dass Rex auf libghostty aufbaut und libvaxis Maus, Kitty-Tastatur, Kitty-Grafik und das Program Status Protocol mitbringt.

## Verworfen

- **Rex-Plugin:** Block-Plugins gibt es erst im Preview-Server 1.1.0, sie sind undokumentiert und ändern sich noch. Der produktive Rechner läuft auf 1.0.1 und soll nicht auf den Preview-Kanal. Ein Plugin, das ganz in Lua geschrieben ist, liefe außerdem nur in Rex. Jonas Kwiedor hat das Plugin am 2026-12-26 vorerst verworfen, auch als zusätzliche Schicht. Es steht nicht mehr in der Reihenfolge in `docs/product.md`.
- **Go mit Bubble Tea:** hätte zu den übrigen Projekten gepasst und wäre wegen der stabilen Sprache wartungsärmer. Zig ist noch nicht bei 1.0, deshalb ist die Version festgelegt.
- **Git-Bibliothek statt CLI:** eigene Implementierungen decken Worktrees, Hooks und Signaturen nicht vollständig ab.
