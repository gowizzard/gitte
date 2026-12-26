# Betrieb

## Release veröffentlichen

1. Version in `build.zig.zon` erhöhen, committen und pushen. `gitte --version` liest sie beim Bauen von dort.
2. Auf GitHub ein Release mit dem Tag `v<version>` anlegen und veröffentlichen.
3. Der Workflow `.github/workflows/release.yml` prüft, dass Tag und Version übereinstimmen, führt die Tests aus, baut mit `scripts/package.sh` die Archive für macOS und Linux (jeweils ARM64 und x86_64), hängt sie mit `checksums.txt` an das Release und schreibt die Release Notes mit git-cliff aus den Commits (`cliff.toml`).
4. Ist das Secret `HOMEBREW_TAP_TOKEN` gesetzt und das Release kein Pre-Release, schreibt der Workflow die Formel aus `scripts/formula.sh` nach `Formula/gitte.rb` im Repository `gowizzard/homebrew-tap`. Ohne Secret gibt er eine Warnung aus und lässt das Tap unverändert.

`scripts/package.sh` läuft auch lokal und legt alles unter `dist/` ab. Die Linux-Binärdateien sind statisch gegen musl gelinkt und laufen ohne weitere Bibliotheken.

## Einmalige Einrichtung für Homebrew

- Repository `gowizzard/homebrew-tap` öffentlich anlegen. Der Name muss mit `homebrew-` beginnen, damit `brew install gowizzard/tap/gitte` funktioniert.
- Ein Fine-grained Token mit Schreibrecht auf den Inhalt nur dieses Repositorys erzeugen und in `gowizzard/gitte` als Secret `HOMEBREW_TAP_TOKEN` in der Umgebung `release` hinterlegen.
- Die Release-Archive lassen sich nur laden, wenn `gowizzard/gitte` öffentlich ist.

Nicht geprüft: Der Workflow ist bis zum ersten Release noch nie auf GitHub gelaufen. Lokal geprüft sind `scripts/package.sh`, `scripts/formula.sh` und die Syntax der Formel (2026-12-26).
