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
| `src/cli.zig` | Befehle ohne Oberfläche: `status`, `log`, `branches`, `diff`, `commit`, `push`, `pull` | `gitte`, kein libvaxis |
| `src/control.zig` | Kanal zu einem laufenden `gitte`: anmelden, Nachricht senden, Nachricht abholen | nur `std` |
| `src/main.zig` | Argumente, Unterbefehl `show`, Verteilung auf `cli.zig` | alles |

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

- **Commit:** `git add -A`, dann `git commit -m`. Hooks und Signaturen gelten wie in der Shell. Ohne Auswahl gehen alle Änderungen in den Commit. Abgewählte Dateien merkt sich die Oberfläche nur im Speicher (`App.skipped`), der Index von Git bleibt unberührt; der Commit läuft dann als `git add -A -- <Pfade>` und `git commit -m <Nachricht> -- <Pfade>`. Eine eigene Ansicht für „staged“ und die Auswahl einzelner Zeilen gibt es bewusst nicht, das wäre mehr, als gitte braucht (2026-12-26). Die Nachricht kommt aus einer Leiste am unteren Rand über die ganze Breite, Git startet keinen Editor. Die Leiste liegt bewusst unten und nicht in der Mitte, damit der Graph sichtbar bleibt (Wunsch von Jonas Kwiedor, 2026-12-26). Das Feld bricht auf bis zu drei Zeilen um.
- **Push:** `git push`, ohne Upstream `git push --set-upstream <erstes Remote> <branch>`. Nie mit `--force`.
- **Pull:** `git pull --ff-only`. Meldet Git, dass beide Seiten Commits haben, fragt die Oberfläche nach und ruft `git pull --no-rebase --no-edit` auf; als Befehl verlangt das `--merge`. Einen Rebase gibt es nicht.
- **Merge mit Konflikten:** `git.Repo.mergeState` meldet einen laufenden Merge (`MERGE_HEAD` existiert) und die Dateien mit Konflikt. Als Konflikt gilt eine unmerged Datei, in der `git grep` noch eine Zeile findet, die mit `<<<<<<< ` beginnt. So verschwindet eine Datei aus der Liste, sobald jemand sie im Editor bereinigt hat, ohne dass `git add` nötig ist. Konflikte ohne Marker (Binärdateien, gelöscht gegen geändert) erkennt das nicht, dort gilt der Stand im Arbeitsverzeichnis. Solange Konflikte offen sind, ist der Commit gesperrt. `git merge --abort` bricht ab. Während eines Merges gibt es keine Dateiauswahl und kein Verwerfen.
- **Branch wechseln und anlegen:** `git switch <branch>`, für einen Branch nur auf dem Remote `git switch --track <remote>/<branch>`, neu mit `git switch --create <name> [<start>]`. Im Namen wird ein Leerzeichen beim Tippen zu `-`.
- **Verwerfen:** Ist die Datei in `HEAD`, dann `git restore --source=HEAD --staged --worktree`, sonst `git rm --cached` und `git clean --force`. Pfade gehen als `:(top,literal)` an Git, damit Sonderzeichen nicht als Muster gelten. Die Oberfläche fragt immer nach; der Befehl `gitte discard` verlangt ausdrückliche Pfade und kennt kein „alles“.
- **Fetch:** `git fetch --all --prune --quiet` bei `r` und als Befehl. Beim Start läuft derselbe Fetch nebenläufig (`App.fetchInBackground`) und meldet sich mit dem Ereignis `refresh`; dafür ist `core.sshCommand=ssh -o BatchMode=yes` gesetzt, damit SSH nicht ungefragt im Terminal nach einer Passphrase fragt. Wer ein eigenes `core.sshCommand` nutzt, bekommt beim Start deshalb keinen Fetch, `r` nutzt die normale Einstellung.
- **Letzten Commit korrigieren:** `git commit --amend`, nur solange `HEAD` nicht im Upstream enthalten ist (`git merge-base --is-ancestor HEAD @{upstream}`), sonst müsste der Push überschreiben. Der Text der alten Nachricht unterhalb der ersten Zeile bleibt erhalten.
- **Stash:** `git stash push --include-untracked`, zurückholen mit `git stash pop`, löschen mit `git stash drop`. Die Oberfläche kennt den Stash über seinen Commit-Hash und sucht daraus `stash@{n}`. Kollidiert ein Stash mit offenen Änderungen, behält Git ihn; diese Konflikte zeigt gitte nicht als Merge an (kein `MERGE_HEAD`).
- **Branch mergen und löschen:** `git merge --no-edit <branch>` mit derselben Konfliktbehandlung wie beim Pull, `git branch --delete` ohne `--force`, damit kein Commit verloren geht.
- **Knöpfe an der Zeile:** `App.rowActions` liefert zur ausgewählten Zeile die möglichen Aktionen. Die Detailspalte zeichnet sie als Liste unter dem Commit, eine Zeile pro Aktion mit Taste und ausgeschriebenem Satz (`App.drawActionList`); Kästchen in der Titelzeile wirkten eingequetscht und wurden verworfen (Jonas Kwiedor, 2026-12-26). Die Karte im schmalen Pane zeichnet sie als Knöpfe über die volle Breite. In der Fußzeile stehen sie bewusst nicht noch einmal, die zeigt nur die festen Aktionen (Rückmeldung von Jonas Kwiedor, 2026-12-26: zu viel in der Fußzeile).
- **Bedienung mit dem Finger:** Unter 84 Spalten und ab 20 Zeilen ist die Fußzeile eine drei Zeilen hohe Leiste mit gleich breiten Feldern (`App.drawTabBar`), Meldungen stehen in ihrer obersten Zeile. Die Knöpfe der Karte und der Eingabeleiste teilen sich dort die volle Breite. `Hit.last_row` erlaubt Flächen über mehrere Zeilen.
- `GIT_TERMINAL_PROMPT=0` ist gesetzt, damit Git nicht im Terminal nach einem Passwort fragt und die Oberfläche zerstört. Zugangsdaten müssen aus dem SSH-Agenten oder einem Credential Helper kommen.

Anklickbare Flächen stehen in `App.hits` mit Zeile und Spalten. Fußzeile, Leiste und Knöpfe tragen sich dort beim Zeichnen ein. Commit-Nachricht, Branch-Name und alle Rückfragen (Verwerfen, Merge, Abbruch) nutzen dieselbe Leiste am unteren Rand (`App.input` mit `Input.kind`); zerstörende Aktionen färben sie rot.

## Befehle ohne Oberfläche

Jede Aktion der Oberfläche gibt es auch als Befehl, damit Agenten ohne Pane arbeiten können. Oberfläche und Befehle rufen dieselben Funktionen in `git.zig` auf, deshalb gelten überall dieselben Regeln und Fehlersätze.

Der Aufbau folgt der `rex`-CLI (geprüft am 2026-12-26 mit Rex 1.0.1): Befehle nach Lesen und Schreiben gruppiert, je Befehl eine Hilfe mit Beschreibung, Beispielen, Aufruf und Optionen, `--json` für Maschinen. Ghostty war auf dem Rechner nicht installiert und wurde nicht verglichen.

- Ohne `--json` ist die Ausgabe Text für Menschen und kein stabiles Format. Mit `--json` sind die Feldnamen die Schnittstelle, sie entsprechen den Strukturen in `git.zig`. Wer dort ein Feld umbenennt, ändert die Schnittstelle.
- Ein Fehler endet mit Exit-Code 1. Ohne `--json` steht `gitte: <Satz>` auf stderr, mit `--json` steht `{"ok": false, "error": "<Satz>"}` auf stdout.
- Schreibende Befehle antworten mit `"ok": true` und dem, was sich geändert hat.
- Ein Argument, das kein Befehl ist, gilt als Pfad für die Oberfläche. Ein Ordner, der wie ein Befehl heißt, braucht deshalb `./status`.

## Ein laufendes gitte steuern

`gitte reload` und `gitte select REVISION` wirken auf jede Oberfläche, die für dasselbe Repository offen ist. `commit`, `push` und `pull` senden danach von selbst `reload`.

Der Kanal besteht aus Dateien im Ordner `gitte` des Git-Verzeichnisses (`git rev-parse --absolute-git-dir`), also je Worktree getrennt und nie im Arbeitsverzeichnis sichtbar:

- Die Oberfläche legt beim Start `<pid>.open` an und löscht die Datei beim Beenden.
- Ein Befehl schreibt für jede `.open`-Datei `<pid>.draft` und benennt sie in `<pid>.inbox` um, damit die Oberfläche nie eine halbe Nachricht liest. Der Inhalt ist eine Zeile: `reload` oder `select <hash>`.
- Die Oberfläche prüft alle 100 ms, ob ihre `.inbox` existiert, liest sie, löscht sie und führt die Nachricht aus. Das Löschen ist die Empfangsbestätigung.
- Der Befehl wartet bis zu 1,5 Sekunden darauf. Bleibt die Datei liegen, ist der Prozess tot, und der Befehl räumt dessen Dateien weg. `instances` in der Antwort zählt nur bestätigte Empfänger.

Dateien statt Socket, weil `git` das einzige fremde Programm bleibt, kein Port und kein Pfad außerhalb des Repositorys nötig ist und der Kanal ohne Rex funktioniert. `select` löst die Revision vor dem Senden in einen Hash auf, die Oberfläche bekommt nie freie Eingaben.

## Diff

`gitte` zeigt Diffs selbst an und ruft keinen Pager auf. `git.Repo.patch` liefert den Text: für eine Revision `git show --format= --diff-merges=first-parent`, damit auch ein Merge-Commit seine Änderungen zeigt, für einen Bereich `git diff`, für die offenen Änderungen `git diff HEAD` plus je unverfolgter Datei `git diff --no-index /dev/null <file>`.

Dieselbe Ansicht läuft auf drei Wegen:

- ohne Rex im selben Terminal, über der Graph-Ansicht
- in Rex als eigener Prozess `gitte show --here <revision>` in einem Floating Pane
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
