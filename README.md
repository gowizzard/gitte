<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/gitte-white.svg">
    <img src="docs/images/gitte-black.svg" width="128" alt="gitte">
  </picture>
</p>

<h1 align="center">gitte</h1>

<p align="center">A simple Git client for the terminal.</p>

`gitte` ist ein Git-Client für das Terminal, der ohne Git-Vorwissen bedienbar sein soll. Er zeigt den Commit-Graph mit farbigen Linien, ganz oben die Änderungen, die noch nicht committet sind, und kann committen, pushen und pullen. Jede Aktion geht mit der Tastatur, der Maus oder dem Finger, auch in sehr kleinen Terminals wie [Rex](https://www.superlogical.com/rex/docs/what-is-rex) auf dem iPhone. Außer `git` braucht `gitte` kein weiteres Programm.

## Installation

Du brauchst Zig 0.17.1 und Git.

```sh
zig build -Doptimize=ReleaseSafe
rm -f ~/.local/bin/gitte && cp zig-out/bin/gitte ~/.local/bin/gitte
```

Die alte Datei erst löschen und dann kopieren. Überschreibt man sie nur, beendet macOS das Programm beim Start mit Signal 9.

## Verwendung

```sh
gitte [PATH]
```

Ohne `PATH` nimmt `gitte` das Repository des aktuellen Verzeichnisses. Beim Start ist die Zeile mit den offenen Änderungen ausgewählt, daneben stehen die betroffenen Dateien.

### Ansehen

| Taste | Wirkung |
|---|---|
| `↑` `↓` oder `j` `k` | Auswahl bewegen |
| `g` `G`, `Bild↑` `Bild↓` | zum Anfang, zum Ende, seitenweise |
| `Enter` | den Diff des gewählten Eintrags öffnen |
| `→` `←` | in die Dateiliste rechts wechseln und zurück, `Enter` öffnet dort den Diff der gewählten Datei |
| `Tab` | die Liste der Worktrees und Branches auf- und zuklappen, auch per Klick auf den Branch-Namen im Kopf. `Enter` springt dort zum Commit und schließt sie |
| `r` | neu laden |
| `q` | beenden |

Die Diff-Ansicht zeigt eine Datei zur Zeit mit Zeilennummern, auf breiten Bildschirmen daneben den Commit und die Liste der geänderten Dateien. `↑` und `↓` blättern, `←` und `→` wechseln die Datei, `q` schließt die Ansicht.

In Rex öffnet sich der Diff als Floating Pane über `gitte`. Außerhalb von Rex erscheint er im selben Terminal.

### Committen, pushen, pullen

| Taste | Wirkung |
|---|---|
| `c` | alle offenen Änderungen committen |
| `p` | den aktuellen Branch pushen |
| `u` | pullen |
| `e` | den letzten Commit korrigieren, solange er nicht gepusht ist |
| `z` | offene Änderungen beiseitelegen, auf einem Stash: ihn zurückholen |
| `r` | vom Remote holen und neu laden |

- **Commit:** `c` öffnet unten eine Leiste für die Nachricht, `gitte` startet dafür keinen Editor. Ohne Auswahl enthält der Commit alle offenen Änderungen, auch neue Dateien. Hooks und Signaturen gelten wie in der Shell.
- **Dateien auswählen:** In der Dateiliste der offenen Änderungen hat jede Datei ein Häkchen. Ein Tipp auf das Häkchen oder die Leertaste nimmt sie aus dem Commit heraus (`○`) oder wieder hinein (`✓`). Abgewählte Dateien bleiben unverändert liegen. Nach dem Commit sind wieder alle ausgewählt.
- **Push:** legt beim ersten Mal den Branch auf dem Remote an und überschreibt dort nie etwas.
- **Pull:** Lässt sich dein Branch ohne Merge vorspulen, passiert das sofort. Haben beide Seiten neue Commits, fragt `gitte`, ob es mergen soll.
- **Konflikte:** Hält der Merge an, steht das rot im Kopf, und die betroffenen Dateien tragen ein `!`. Du oder ein Agent behebt sie in den Dateien, `gitte` erkennt das an den verschwundenen Konfliktmarkern. Danach schließt `c` den Merge ab. `a` bricht ihn ab und stellt den Stand vor dem Pull wieder her.

- **Letzten Commit korrigieren:** `e` öffnet die Nachricht des letzten Commits zum Ändern. Offene Änderungen kommen mit hinein, abgewählte Dateien nicht. Ist der Commit schon gepusht, lehnt `gitte` das ab.
- **Stash:** `z` legt alle offenen Änderungen beiseite, auch neue Dateien, auf Wunsch mit Namen. Stashes stehen im Graph; `z` auf einem Stash holt ihn zurück und entfernt ihn, `x` löscht ihn.
- **Aktualität:** Beim Start holt `gitte` im Hintergrund vom Remote, damit `↓` stimmt. Dabei fragt es nie nach einem Passwort; klappt es nicht, bleibt die Anzeige beim letzten Stand.

### Branches

| Taste | Wirkung |
|---|---|
| `s` | zum Branch des ausgewählten Commits oder Listeneintrags wechseln |
| `m` | diesen Branch in den aktuellen mergen |
| `x` | diesen Branch lokal löschen |
| `n` | neuen Branch am ausgewählten Commit anlegen und dorthin wechseln |

Mit Maus oder Finger: Die Fußzeile zeigt zur ausgewählten Zeile die möglichen Aktionen und lässt sich anklicken. Im schmalen Pane sind es Knöpfe an der Karte. `+ New branch` steht oben in der Branch-Liste. Löschen geht nur, wenn die Commits des Branches noch woanders liegen, der Branch auf dem Remote bleibt bestehen. Ein Branch, den es nur auf dem Remote gibt, wird beim Wechseln lokal angelegt. Offene Änderungen kommen mit, solange der Wechsel sie nicht überschreiben würde.

### Änderungen verwerfen

`x` in der Dateiliste der offenen Änderungen oder ein Tipp auf das `✕` am Zeilenende verwirft die Änderungen dieser Datei. Eine geänderte oder gelöschte Datei geht auf den letzten Commit zurück, eine neue Datei wird gelöscht. Das lässt sich nicht rückgängig machen, deshalb fragt `gitte` vorher nach.

Fragt Git nach einem Passwort, schlägt die Aktion fehl. Die Zugangsdaten müssen aus dem SSH-Agenten oder einem Credential Helper kommen.

### Maus, Finger und kleine Terminals

Klick wählt aus, das Mausrad blättert, die Hinweise in der Fußzeile sind Knöpfe, und ein Klick auf eine Datei öffnet ihren Diff.

Unter 84 Spalten schaltet `gitte` in eine schmale Ansicht. Sie zeigt den Graph mit einer Karte zum gewählten Eintrag darunter, unter 60 Spalten mit zwei Zeilen je Commit, und die Fußzeile besteht aus antippbaren Wörtern wie `diff`, `commit`, `pull` und `branches`. Ein zweiter Tipp auf den gewählten Eintrag öffnet ebenfalls den Diff. Das funktioniert bis hinunter zu etwa 27 Spalten.

### Änderungen anzeigen

```sh
gitte show [REVISION] [-C PATH]
```

| Aufruf | Zeigt |
|---|---|
| `gitte show` | die nicht committeten Änderungen, auch neue Dateien |
| `gitte show HEAD~1` | einen Commit |
| `gitte show main..feature` | den Unterschied zwischen zwei Ständen |

In einem Rex-Pane öffnet der Befehl die Änderungen in einem Floating Pane im selben Fenster und kehrt sofort zurück. So kann ein Agent dir zeigen, was er geändert hat. Ein weiterer Aufruf ersetzt das vorige Floating Pane. Eine unbekannte Revision meldet der Befehl mit Exit-Code 1, ohne etwas zu öffnen. Außerhalb von Rex zeigt er sie im selben Terminal, und wenn die Ausgabe umgeleitet ist, gibt er den Patch als Text aus.

### Befehle für Agenten und Skripte

Alles, was die Oberfläche kann, gibt es auch als Befehl ohne Oberfläche. So arbeitet ein Agent direkt mit `gitte`, ohne ein Pane zu öffnen.

| Befehl | Wirkung |
|---|---|
| `gitte status` | Branch, Abstand zum Remote und offene Änderungen |
| `gitte log [-n N]` | die neuesten Commits aller Branches, ohne `-n` 20 |
| `gitte branches` | Worktrees, Branches und Branches, die es nur auf dem Remote gibt |
| `gitte diff [REVISION]` | Änderungen als Patch, mit `--json` als Liste der Dateien |
| `gitte commit -m MESSAGE [PATH...]` | alle offenen Änderungen committen, mit `PATH` nur diese Dateien |
| `gitte push` | den aktuellen Branch pushen |
| `gitte pull [--merge]` | pullen, mit `--merge` auch wenn beide Seiten neue Commits haben |
| `gitte switch BRANCH` | zu einem Branch wechseln, mit `-c` einen neuen anlegen |
| `gitte discard PATH...` | die Änderungen dieser Dateien verwerfen |
| `gitte abort` | einen Merge abbrechen, der an Konflikten angehalten hat |
| `gitte merge BRANCH` | einen Branch in den aktuellen mergen |
| `gitte delete BRANCH` | einen lokalen Branch löschen |
| `gitte stash`, `gitte stash apply [INDEX]`, `gitte stash drop INDEX` | Änderungen beiseitelegen, zurückholen, löschen |
| `gitte commit --amend [-m MESSAGE]` | den letzten Commit korrigieren |
| `gitte fetch` | vom Remote holen, ohne etwas zu ändern |
| `gitte reload` | jedes offene `gitte` für dieses Repository lädt neu |
| `gitte select REVISION` | jedes offene `gitte` wählt diesen Commit aus |

Jeder Befehl nimmt `-C PATH`, `--json` und `--help`. Ohne `--json` ist die Ausgabe für Menschen gedacht. Schlägt ein Befehl fehl, endet er mit Exit-Code 1: ohne `--json` steht der Grund auf stderr, mit `--json` auf stdout.

```sh
gitte status --json
gitte commit -m "fix: round totals to cents" --json
```

```json
{
  "ok": false,
  "error": "pull first, the remote is ahead"
}
```

Ein offenes `gitte` lädt nach `gitte commit`, `gitte push` und `gitte pull` von selbst neu. Mit `gitte select` zeigt ein Agent dir im Graph, welchen Commit er meint.

`gitte show` bleibt der Befehl, mit dem ein Agent einem Menschen etwas zeigt. `gitte diff` ist der, mit dem er selbst liest.

## Entwicklung

```sh
zig build
zig build test
zig build run -- /path/to/repository
```

Das Programm liegt danach unter `zig-out/bin/gitte`. Regeln und Aufbau stehen in `AGENTS.md` und unter `docs/`.

### Demodaten

```sh
scripts/demo.sh
zig-out/bin/gitte /tmp/gitte-demo/shop
```

Das Skript legt unter `/tmp/gitte-demo` einen kleinen Shop mit erfundenen Autoren an. Ein anderes Ziel nimmt es als Argument. Ein erneuter Aufruf löscht den Ordner und baut alles neu auf, so ist nach jedem Test wieder der Ausgangszustand da. Einen Ordner, den es nicht selbst angelegt hat, fasst es nicht an.

| Ordner | Inhalt |
|---|---|
| `shop` | Hauptrepository auf `main`, zwei Commits vor `origin`, mit sieben geänderten Dateien (vorgemerkt, bearbeitet, gelöscht), einer neuen Datei und einem Stash |
| `shop-tax-fix` | Worktree auf `fix/tax-rounding` mit einer offenen Änderung |
| `shop-search` | Worktree auf `feature/search`, einen Commit vor `origin`, mit einer bearbeiteten Datei |
| `shop-wishlist` | Worktree auf `feature/wishlist` mit zwei bearbeiteten Dateien und einer neuen |
| `shop-release` | Worktree auf `release/0.2`, ohne Änderungen |
| `shop-v0.1` | Worktree ohne Branch auf dem Tag `v0.1.0` |
| `origin.git` | lokales Remote, damit Push, Pull und Fetch ohne Netz funktionieren |

Die Historie hat 45 Commits auf neun Branches mit Merges und drei Tags. Viele Commits ändern bestehende Zeilen statt nur Dateien anzulegen. Dazu kommen ein Commit mit zwölf Dateien, eine Binärdatei, eine umbenannte Datei, eine sehr lange Betreffzeile und Umlaute. `feature/coupons` liegt einen Commit vor und einen hinter `origin`, `feature/price-labels` erzeugt beim Merge in `main` einen Konflikt in `src/money.ts`, `chore/ci` und `spike/offline-cache` gibt es nur lokal, `origin/renovate/eslint-9` nur auf dem Remote. Die Zeitstempel sind relativ zum Aufruf, das Alter der Commits bleibt also gleich.

Für lange Historien hängt `--commits 500` entsprechend viele ältere Commits mit gelegentlichen Merges an:

```sh
scripts/demo.sh --commits 500
```

## Besonderheiten

- Der Commit nimmt immer alles. Einzelne Dateien auswählen, Branches wechseln oder anlegen, Stash und Rückgängig gibt es noch nicht.
- `gitte` aktualisiert sich nicht von selbst. Nach Änderungen von außen lädt `r` neu.
- `gitte` lädt die letzten 3000 Commits über alle Branches. Ein Branch, dessen Spitze älter ist, lässt sich in der Liste der Branches auswählen, aber nicht anspringen.
- Die Farben richten sich nach der Hintergrundfarbe, die das Terminal meldet. Meldet es keine, nimmt `gitte` ein dunkles Theme an.

## Weitere Informationen

Hier sind einige Links zu weiteren Informationen:

- [Rex Dokumentation](https://www.superlogical.com/rex/docs/what-is-rex)
- [libvaxis](https://github.com/rockorager/libvaxis)

## Hilfe & Fragen

Bei Fragen zu `gitte` kannst du dich jederzeit per Slack an Jonas Kwiedor wenden.
