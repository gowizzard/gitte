# Produkt

Anforderungen von Jonas Kwiedor vom 2026-12-26. Bei einem Zielkonflikt gewinnt der weiter oben stehende Punkt.

## Grundsätze

1. **Einfachheit zuerst.** Jeder soll `gitte` bedienen können, auch ohne Git-Vorwissen. Wenige Tasten, klare Wörter in der Fußzeile, eine Hauptansicht, keine rohe Git-Ausgabe. Optisches Vorbild ist GitKraken. Eine Funktion, die die Bedienung komplizierter macht, kommt nicht hinein oder hinter die Aktionspalette.
2. **Keine Dritttools.** `gitte` braucht zur Laufzeit nur `git`. Kein `glab`, `gh`, `less`, `delta` oder ein anderes Programm. GitLab und GitHub werden über ihre HTTP-API angesprochen.
3. **Rex nutzen, aber nicht voraussetzen.** Läuft Rex, öffnet `gitte` Splits und Floating Panes und meldet seinen Status. Ohne Rex funktioniert alles im selben Terminal.
4. **Sehr kleine Terminals.** Jede Ansicht muss auf dem iPhone und in sehr kleinen Panes bedienbar sein, auch per Tipp. Geprüft wird bis 27 Spalten mal 20 Zeilen, die Untergrenze im Code ist 16 mal 5.
5. **Agenten.** Agenten können dem Menschen Änderungen zeigen, und `gitte` soll von außen steuerbar werden.
6. **GitLab und GitHub.** Was die Remotes über einen Branch wissen, soll sichtbar sein.

## Lücken anderer Tools

Stand 2026-12-26, aus READMEs und Dokumentation von lazygit, gitui, tig, mdiff, tuicr, turboreview, opentree, pando, agent-manager, gitpane, keifu und lazyworktree. Nicht selbst ausprobiert.

| Lücke | In gitte |
|---|---|
| Graph und Agenten-Review nie im selben Tool | Graph und Diff-Ansicht vorhanden, Kommentare fehlen |
| Agenten-Tools können kaum Git (Rebase, Stash, Push) | fehlt |
| Worktree-Status zeigt fast nur gitpane | vorhanden |
| Rückkanal zum Agenten meist nur über die Zwischenablage | fehlt |
| lazygit, gitui und tig sind nicht von außen steuerbar | Befehle mit `--json`, dazu `reload` und `select` für ein laufendes `gitte` |
| GitLab-MR und Pipeline-Status zeigt kein Git-Client | fehlt |
| kein Agenten-Tool äußert sich zu kleinen Terminals | vorhanden |
| Agenten-Dashboards verlangen tmux | Rex optional |

## Vergleich in kleinen Terminals

Am 2026-12-26 mit den Demodaten aus `scripts/demo.sh` in Rex-Panes mit 171, 44 und 26 Spalten ausprobiert: `gitte` und lazygit 0.68.0. Die übrigen Angaben stammen aus READMEs und Issue-Trackern.

- **lazygit** behält bei 44 und 26 Spalten seine fünf Felder nebeneinander mit dem Diff. Die Felder sind dann 7 bis 13 Zeichen breit, Branch- und Dateinamen sind abgeschnitten, der Diff zeigt rohe Git-Zeilen. Sein Hochformat greift erst ab 46 Zeilen Höhe. Es hat rund 340 Tastenbelegungen, und Groß- und Kleinschreibung trennt harmlose von zerstörenden Aktionen.
- **gitui** hat keinen Graph. **tig** und **serie** sind zum Lesen gedacht, serie zeichnet den Graph als Bild.
- **keifu** kommt dem Ziel am nächsten: Graph, antippbare Hinweise in der Statuszeile, Labels als `main ↔ origin +1` zusammengefasst. Die kleinste gezeigte Breite ist 54 Spalten, und es lädt höchstens 500 Commits.
- **GitKraken** zeigt die offenen Änderungen als oberste Zeile im Graph und den Stash als einen einzelnen Knoten.
- Kein Tool nennt oder prüft eine Breite unter 54 Spalten, und keines kann Änderungen am Arbeitsverzeichnis rückgängig machen.

Daraus folgt für `gitte`:

- Die offenen Änderungen stehen als oberste Zeile im Graph und sind beim Start ausgewählt. Wer `gitte` öffnet, sieht zuerst, was geändert wurde.
- Ein Stash ist ein einzelner Eintrag mit dem Label `stash`, nicht die zwei Commits, die Git dafür anlegt.
- Unter 60 Spalten belegt ein Commit zwei Zeilen: oben der Betreff, darunter Labels und Alter. In einer Zeile waren die Labels nicht mehr lesbar (`featu…`, `origi…`).
- Zerstörende Aktionen brauchen eine Rückfrage in ganzen Wörtern und dürfen nie nur einen Tastendruck entfernt sein. Das gilt, sobald es schreibende Aktionen gibt.

## Reihenfolge

1. Remote-Status am Branch über die HTTP-API von GitLab und GitHub
2. Schreibende Git-Aktionen. Seit 2026-12-26 gibt es Commit mit Auswahl einzelner Dateien, letzten Commit korrigieren, Push, Fetch, Pull und Merge mit Konfliktanzeige, Branch wechseln, anlegen, mergen und löschen, Stash sowie Verwerfen. Bewusst nicht geplant (Entscheidung mit Jonas Kwiedor, 2026-12-26): Rebase mit Umsortieren, Cherry-Pick, Tags anlegen, Bisect, Submodule, Auswahl einzelner Zeilen.
3. Steuerung von außen: Befehle ohne Oberfläche mit `--json` sowie `reload` und `select` für ein laufendes `gitte` gibt es seit 2026-12-26, siehe `docs/architecture.md`. Offen: Diff, Branch-Liste und Commit-Dialog von außen öffnen.
4. Review-Kommentare mit Rückkanal zum Agenten
