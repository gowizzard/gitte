# Architektur

## Module

| Datei | Aufgabe | Abhängigkeiten |
|---|---|---|
| `src/git.zig` | ruft `git` auf und parst Log, Worktrees, Status, Branches und Commit-Details | nur `std` |
| `src/graph.zig` | berechnet aus Commits und Eltern die Lanes des Graphen | nur `std` |
| `src/diff.zig` | zerlegt einen Patch in Dateien mit Status und in Zeilen mit alter und neuer Zeilennummer | nur `std` |
| `src/root.zig` | Modul `gitte`, bündelt `git`, `graph` und `diff` | |
| `src/rex.zig` | öffnet und schließt Rex-Splits und Floating Panes über die `rex`-CLI | nur `std` |
| `src/theme.zig` | leitet Farben aus der Hintergrundfarbe des Terminals ab | libvaxis |
| `src/ui.zig` | Hilfen zum Schreiben und Kürzen von Text | libvaxis |
| `src/diff_view.zig` | Diff-Ansicht: eine Datei zur Zeit, daneben Commit und Dateiliste | libvaxis |
| `src/app.zig` | Zustand, Eingabe und Zeichnen | alles |
| `src/main.zig` | Argumente, Unterbefehl `show` | alles |

## Graph-Layout

Jede Zeile ist ein Commit. Eine Lane ist eine Spalte, die auf einen bestimmten Commit wartet.

- Der erste Elternteil behält immer die Lane des Commits. Dadurch bleibt ein Branch bis zu seinem Abzweigpunkt in einer eigenen Spalte, wie in GitKraken.
- Weitere Eltern (Merges) verbinden sich mit einer Lane, die schon auf sie wartet, oder bekommen die erste freie Lane.
- Warten mehrere Lanes auf denselben Commit, nimmt er die linke, die anderen laufen in seiner Zeile zusammen.
- Eine Lane belegt zwei Zellen: die Linie und den Zwischenraum für Querverbindungen. Die Farbe hängt an der Spalte.
- Jede Zeile merkt sich in `below`, welche Lanes unter ihr weiterlaufen. Die schmale Ansicht zeichnet damit die zweite Zeile eines Commits.

## Zeilen, die keine Commits sind

Die Liste enthält neben Commits zwei weitere Arten von Zeilen, unterschieden über `git.Commit.kind`:

- **Offene Änderungen** (`changes`): Hat der aktuelle Worktree Änderungen, setzt `App.withChanges` eine Zeile ohne Hash an den Anfang, mit `HEAD` als Elternteil. Sie ist beim Start ausgewählt. Ihre Dateiliste kommt aus `git.Repo.changes`, der Diff ist derselbe wie bei `gitte show` ohne Revision.
- **Stash** (`stash`): `git log` läuft mit `--exclude=refs/stash`, weil ein Stash aus zwei oder drei Commits besteht. `git.Repo.stashes` liest stattdessen `git stash list`, behält nur den ersten Elternteil, und `git.withStashes` setzt jeden Stash direkt über den Commit, auf dem er entstanden ist.

Branches, Remotes und Tags erkennt `parseRefs` an den vollen Namen (`--decorate=full`), nicht am Namen des Remotes.

## Ansichten

| Breite | Ansicht |
|---|---|
| ab 110 Spalten | Graph und Detailspalte |
| 84 bis 109 | Graph, ab 18 Zeilen mit Karte zum gewählten Eintrag darunter |
| 60 bis 83 | schmale Ansicht: Graph mit Karte darunter |
| unter 60 | wie darüber, aber jeder Commit belegt zwei Zeilen: Betreff, darunter Labels und Alter, ohne Label Autor und Alter |

Die Liste der Worktrees und Branches ist nicht dauerhaft sichtbar. `Tab` oder ein Klick auf den Branch-Namen im Kopf klappt sie auf: ab 84 Spalten als Panel über dem linken Rand des Graphen, darunter als eigene Seite. Eine Auswahl springt zum Commit und klappt sie wieder zu. Jonas Kwiedor hat das am 2026-12-26 so entschieden, weil eine Auswahl ohnehin immer zum Graph zurückführte und die feste Spalte 30 Spalten kostete. Die Liste zeigt Worktrees, lokale Branches mit ihrem Abstand zum Upstream und die Branches, die es nur auf einem Remote gibt.

Ab 110 Spalten ist die Commit-Liste höchstens 150 Spalten breit, der Rest geht an die Detailspalte. Sonst stehen Autor und Alter auf sehr breiten Bildschirmen weit von der Nachricht entfernt.

In der breiten Ansicht steht die Spalte mit Branches und Tags links vom Graph und ist mit einer Linie in der Farbe der Lane mit dem Commit verbunden.

## Schreibende Aktionen

Commit, Push und Pull laufen über `git.Repo.act`. Die Funktion liefert statt eines Fehlers ein `Outcome` mit einem Satz, den `git.explain` aus der Ausgabe von Git bildet. `gitte` zeichnet vor dem Aufruf einmal neu, damit `committing…` sichtbar ist, und lädt danach alles neu.

- **Commit:** `git add -A`, dann `git commit -m`. Hooks und Signaturen gelten wie in der Shell. Die Nachricht kommt aus einem eigenen Dialog, Git startet keinen Editor.
- **Push:** `git push`, ohne Upstream `git push --set-upstream <erstes Remote> <branch>`. Nie mit `--force`.
- **Pull:** `git pull --ff-only`. Einen Merge oder Rebase gibt es noch nicht, weil `gitte` Konflikte nicht anzeigen kann.
- `GIT_TERMINAL_PROMPT=0` ist gesetzt, damit Git nicht im Terminal nach einem Passwort fragt und die Oberfläche zerstört. Zugangsdaten müssen aus dem SSH-Agenten oder einem Credential Helper kommen.

Anklickbare Flächen stehen in `App.hits` mit Zeile und Spalten. Die Fußzeile und der Commit-Dialog tragen sich dort beim Zeichnen ein.

## Diff

`gitte` zeigt Diffs selbst an und ruft keinen Pager auf. `git.Repo.patch` liefert den Text: für eine Revision `git show --format= --diff-merges=first-parent`, damit auch ein Merge-Commit seine Änderungen zeigt, für einen Bereich `git diff`, für die offenen Änderungen `git diff HEAD` plus je unverfolgter Datei `git diff --no-index /dev/null <file>`.

Dieselbe Ansicht läuft auf drei Wegen:

- ohne Rex im selben Terminal, über der Graph-Ansicht
- in Rex als eigener Prozess `gitte show --here <revision>` in einem Split oder Floating Pane
- ist stdout kein Terminal, gibt `gitte show` den Patch als Text aus

Die Ansicht folgt GitKraken: immer eine Datei, links alte und neue Zeilennummer, hinzugefügte Zeilen grün und entfernte rot hinterlegt. Ab 100 Spalten steht rechts eine Spalte mit Commit, Autor und der anklickbaren Dateiliste. Darunter entfällt sie, und ein Zähler wie `2/13` zeigt die Position. Unter 72 Spalten gibt es nur eine Zeilennummer, unter 34 keine. Rohe Git-Zeilen wie `index`, `---` oder `@@ -1,2 +1,3 @@` erscheinen nicht, weil sie nur versteht, wer Patches lesen kann.

Lange Zeilen werden umbrochen, nach einem Leerzeichen, wenn eines in der hinteren Hälfte der Zeile steht, sonst hart. Die Einrückung bleibt erhalten. Geblättert wird in logischen Zeilen, deshalb braucht die Ansicht keine vorberechnete Zeilentabelle.

## Speicher

Vier Arenen mit unterschiedlicher Lebensdauer:

- `data_arena`: alles aus `git`, wird bei jedem Neuladen geleert
- `details_arena`: Details des gewählten Commits, wird bei jedem Wechsel geleert
- `diff_arena`: der geöffnete Diff, wird beim Schließen geleert
- `frame_arena`: Texte eines Bildes, wird zu Beginn jedes Zeichnens geleert

libvaxis speichert in den Zellen nur Verweise auf den Text. Formatierter Text muss deshalb bis nach `render` leben, also in der `frame_arena` liegen und nicht auf dem Stack.

Die Details eines Commits lädt die Hauptschleife erst, wenn keine Eingaben mehr anstehen. So startet beim Halten einer Pfeiltaste nicht für jeden Zwischenschritt ein `git show`.
