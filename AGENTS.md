# gitte

Git-Client für das Terminal mit Commit-Graph, Worktrees und Branches, gebaut für Rex und für die Arbeit mit Agenten. Geschrieben in Zig mit libvaxis.

## Befehle

- `zig build`: baut `zig-out/bin/gitte`
- `zig build test`: führt alle Tests aus
- `zig build run -- <path>`: startet gitte für ein Repository
- `gitte show [REVISION]`: zeigt Änderungen, in Rex als Floating Pane
- `gitte status|log|branches|diff|commit|push|pull|fetch|switch|merge|delete|stash|discard|abort --json`: dieselben Aktionen ohne Oberfläche, für Agenten
- `gitte reload`, `gitte select REVISION`: steuern ein offenes gitte

## Regeln

- Zig ist auf 0.17.1 festgelegt. Die Standardbibliothek ändert sich zwischen Versionen stark, deshalb gegen die installierte Version und den Quelltext von libvaxis prüfen, nicht aus dem Gedächtnis schreiben.
- Einfachheit geht vor Funktionsumfang, siehe `docs/product.md`.
- Zur Laufzeit ist `git` das einzige fremde Programm. Kein `glab`, `gh`, `less` oder anderes Tool aufrufen. `rex` nur, wenn `REX_BLOCK` gesetzt ist.
- Git läuft immer über die `git`-CLI, nie über eine Bibliothek.
- `src/git.zig`, `src/graph.zig` und `src/diff.zig` kennen weder libvaxis noch Rex und bleiben ohne Terminal testbar.
- Jede Ansicht in einem Rex-Pane starten und mit `rex capture` prüfen, auch bei etwa 45 und bei 27 Spalten.
- Keine Inline-Kommentare im Code.

## Dokumentation

- `docs/product.md`: lesen vor jeder neuen Funktion, enthält Grundsätze und Reihenfolge
- `docs/architecture.md`: lesen vor Änderungen an Modulen, Layout oder Speicherverwaltung
- `docs/integrations/rex.md`: lesen vor Änderungen an Splits, Floating Panes, Maus oder Status
- `docs/integrations/libvaxis.md`: lesen vor Änderungen an Eingabe, Zeichnen oder Ausgabe
- `docs/operations.md`: lesen vor einem Release oder Änderungen an `.github/` und `scripts/package.sh`
- `docs/decisions/`: Entscheidungen mit Begründung
