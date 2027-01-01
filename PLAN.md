# nvimsql – Plan

Neovim-Plugin, das SQL aus Markdown-Dokumenten ausführt. Die Befehle stehen in ` ```sql `-Blöcken, das Ergebnis erscheint als Markdown-Tabelle unter dem jeweiligen Block. Das Dokument bleibt dabei immer gültiges Markdown.

Status: Planung, noch kein Code.

## 1. Anforderungen

| # | Anforderung | Umsetzung |
|---|---|---|
| 1 | SQL in ` ```sql `-Blöcken tippen und ausführen | `:SqlRun`, Lua-API, `<Plug>`-Mappings |
| 2 | Tastenbelegung über die Config | `keymaps` in `setup()`; standardmäßig ist nichts belegt |
| 3 | Alle Befehle im Dokument ausführen | `:SqlRun` / `<Plug>(nvimsql-run-all)` |
| 4 | Nur die visuelle Auswahl ausführen | `<Plug>(nvimsql-run-selection)` |
| 5 | Ergebnis als MD-Tabelle unter dem Befehl | Tabelle direkt unter dem SQL-Block, siehe Abschnitt 4 |
| 6 | Verbindung über Python-Module | Python-Prozess mit Treibern, siehe Abschnitte 3 und 6 |
| 7 | Zuerst SQLite und Postgres, erweiterbar | ein Modul pro Datenbank mit gemeinsamer Schnittstelle |

Nicht in Version 1: reine `.sql`-Dateien, Autovervollständigung, Schema-Browser, editierbare Ergebnisse, Export.

## 2. Bedienung

````markdown
<!-- nvimsql: dev -->
# Benutzer prüfen

Alle vorhandenen Benutzer:

```sql
SELECT id, name FROM users;
```

| id | name  |
|----|-------|
| 1  | Alice |
| 2  | NULL  |

Der fehlende Name wird ergänzt:

```sql
UPDATE users SET name = 'Bob' WHERE id = 2;
```

| rows affected |
|---------------|
| 1             |
````

| Befehl | Wirkung |
|---|---|
| `:SqlRun` | alle ` ```sql `-Blöcke im Buffer ausführen |
| `:'<,'>SqlRun` | SQL in den ausgewählten Zeilen ausführen |
| `:SqlConnection [name]` | Verbindung für den Buffer anzeigen oder wählen |
| `:SqlCancel` | laufende Ausführung abbrechen |
| `:SqlInstall` | Python-Umgebung einrichten oder erneuern |
| `:SqlClear` | alle Tabellen direkt unter ` ```sql `-Blöcken entfernen |

Ex-Befehle kennen nur ganze Zeilen. Das visuelle Mapping liest deshalb die Auswahl direkt und funktioniert auch zeichenweise.

### Konfiguration

```lua
require("nvimsql").setup({
  -- python = "/pfad/zu/python", -- optional, siehe Abschnitt 7
  default_connection = "dev",
  connections = {
    dev  = { driver = "sqlite", path = "~/data/dev.db" },
    shop = {
      driver = "postgres",
      host = "localhost", port = 5432,
      dbname = "shop", user = "app",
      password_env = "SHOP_DB_PASSWORD",
    },
  },
  keymaps = { run_all = "<leader>sa", run_selection = "<leader>ss" },
  max_rows = 100,
  max_cell_width = 80,
  stop_on_error = true,
})
```

Die Verbindung wird in dieser Reihenfolge bestimmt:

1. `:SqlConnection` für den Buffer
2. Kommentar `<!-- nvimsql: <name> -->` in den ersten fünf Zeilen
3. `default_connection`

Passwörter kommen aus einer Umgebungsvariable oder aus `~/.pgpass`. Der Kommentar im Dokument darf nur den Namen einer konfigurierten Verbindung enthalten, keine Zugangsdaten.

## 3. Architektur

```text
Neovim (Lua)                            Python-Prozess
Befehle, Mappings, Auswahl   JSON je    SQL-Blöcke finden, zerlegen
Ergebnisse einfügen        <- Zeile ->  Treiber: sqlite, postgres
Extmarks                     stdio      Tabelle formatieren
```

- **Eigener Python-Prozess statt `pynvim`-Remote-Plugin.** Das braucht weder `:UpdateRemotePlugins` noch `pynvim`, und Python lässt sich ohne Neovim testen.
- **Asynchron.** Neovim bleibt während langer Abfragen bedienbar.
- **Der Prozess bleibt am Leben**, mit einer eigenen Verbindung pro Buffer. Temporäre Tabellen und offene Transaktionen überstehen so mehrere Ausführungen, und Buffer beeinflussen sich nicht gegenseitig.
- **Markdown lesen, SQL zerlegen und Tabellen formatieren liegen in Python**, die Lua-Seite bleibt klein.

### Protokoll

```json
{"id": 1, "method": "run", "params": {"session": 3, "connection": {"driver": "sqlite", "path": "..."}, "text": "...", "selection": null}}
{"id": 1, "event": "plan", "blocks": [{"block": 0, "end_line": 8, "statements": 1}]}
{"id": 1, "event": "result", "block": 0, "statement": 0, "ok": true, "lines": ["| id | name |", "..."]}
{"id": 1, "event": "done"}
```

Weitere Methoden: `cancel`, `close_session`. `end_line` ist die Zeile mit dem schließenden Zaun. Nach `plan` setzt Lua dort pro Block ein Extmark. So landen Ergebnisse auch dann an der richtigen Stelle, wenn währenddessen weiter getippt wird.

Abfragen laufen in einem Worker-Thread, damit der Hauptthread `cancel` empfangen kann. Nur das Protokoll schreibt nach stdout, Logs gehen nach stderr.

### Dateien

```text
plugin/nvimsql.lua            Befehle und <Plug>-Mappings
lua/nvimsql/init.lua          setup() und öffentliche API
lua/nvimsql/config.lua        Standardwerte, Prüfung
lua/nvimsql/client.lua        Prozess und Protokoll
lua/nvimsql/buffer.lua        Auswahl, Extmarks, Ergebnistabellen
lua/nvimsql/health.lua        :checkhealth nvimsql
lua/nvimsql/install.lua       venv einrichten (:SqlInstall)
build.lua                     ruft install.lua auf, von lazy.nvim gestartet
requirements.txt              Python-Pakete für die venv
python/nvimsql/__main__.py    Einstiegspunkt
python/nvimsql/server.py      Protokoll, Sitzungen, Worker
python/nvimsql/markdown.py    ```sql-Blöcke finden
python/nvimsql/splitter.py    SQL in Befehle zerlegen
python/nvimsql/formatter.py   Markdown-Tabellen
python/nvimsql/drivers/       base.py, sqlite.py, postgres.py
tests/python/, tests/lua/
doc/nvimsql.txt, README.md
```

## 4. SQL-Blöcke und Ergebnisse

**SQL-Blöcke**

- Ausgeführt wird nur, was in einem ` ```sql `-Block steht. Text und Codeblöcke in anderen Sprachen bleiben unberührt.
- Ein Block darf mehrere Befehle enthalten. Ihre Ergebnisse stehen in gleicher Reihenfolge unter dem Block, denn innerhalb des Blocks würde eine Tabelle nicht dargestellt.
- Wer jede Tabelle direkt unter ihrem Befehl haben möchte, schreibt einen Befehl pro Block.
- Ein Befehl kann nicht über mehrere Blöcke gehen. Fehlt der schließende Zaun, gibt es eine Fehlermeldung, und nichts wird ausgeführt.

**Ergebnistabellen**

- **Regel:** Eine Tabelle direkt unter einem SQL-Block gehört zu diesem Block. Dazwischen dürfen nur Leerzeilen stehen. Marker gibt es nicht.
- Eine erneute Ausführung **ersetzt** diese Tabelle. Folgen mehrere Tabellen aufeinander, nur durch Leerzeilen getrennt, gehören alle zum Block und werden gemeinsam ersetzt.
- Das gilt auch für selbst geschriebene Tabellen an dieser Stelle. Sobald Text oder eine Überschrift dazwischensteht, bleibt eine Tabelle unberührt.
- Damit die Regel reicht, ist **jedes** Ergebnis eine Tabelle:
  - Abfrage ohne Treffer: nur die Kopfzeile
  - `INSERT` / `UPDATE` / `DELETE`: Spalte `rows affected`
  - Befehle ohne Ergebnis, z. B. `CREATE TABLE`: Spalte `status` mit `OK`
  - Fehler: Spalte `error` mit der Meldung
- Zeilenzahl und Dauer erscheinen als Neovim-Meldung, nicht im Dokument.
- Vor und nach jeder Tabelle steht eine Leerzeile, sonst würde nachfolgender Text als Tabellenzeile gelesen.
- In Zellen werden `|`, `\`, `` ` ``, `*` und `<` maskiert, Zeilenumbrüche werden zu `<br>`. Daten können so die Tabelle nicht zerstören.
- `NULL` erscheint als `NULL`, Binärdaten als `12 bytes`.
- Bei mehr als `max_rows` Zeilen ist die letzte Tabellenzeile mit `…` gefüllt, dazu kommt eine Meldung.
- Alle Ergebnisse eines Laufs sollen sich möglichst mit einem einzigen Undo zurücknehmen lassen. Wurde dazwischen getippt, sind es mehrere Schritte.

## 5. Ausführung

**Zerlegen.** Jeder Block wird für sich in Befehle zerlegt. Ein Trennen an jedem `;` reicht nicht. Der Splitter berücksichtigt:

- Strings, quotierte Bezeichner und Kommentare
- Postgres: Dollar-Quoting (`$$ ... $$`), `E'...'`, verschachtelte Kommentare
- SQLite: `CREATE TRIGGER ... BEGIN ... END`, geprüft mit `sqlite3.complete_statement`
- einen letzten Befehl ohne `;`

**Auswahl.** Ausgeführt wird genau der markierte Text, soweit er in ` ```sql `-Blöcken liegt. Die Auswahl darf über mehrere Blöcke gehen, Text und Zäune dazwischen werden übersprungen. Das Ergebnis ersetzt alle Ergebnistabellen des jeweiligen Blocks, auch wenn nur ein Teil des Blocks lief.

**Transaktionen.** Autocommit ist Standard, `BEGIN` / `COMMIT` im Dokument funktionieren.

**Fehler.** Standardmäßig stoppt der Lauf beim ersten Fehler, auch für alle folgenden Blöcke. Bereits ausgeführte Befehle bleiben wirksam.

**Parallele Läufe.** Pro Buffer läuft nur eine Ausführung, ein zweiter Start wird mit Hinweis abgelehnt.

## 6. Treiber

```python
class Driver(ABC):
    name: str
    dialect: str                       # Regeln für den Splitter

    def connect(self, options: dict) -> None: ...
    def execute(self, sql: str, max_rows: int) -> Result: ...
    def cancel(self) -> None: ...      # wird aus einem anderen Thread aufgerufen
    def close(self) -> None: ...

@dataclass
class Result:
    columns: list[str] | None          # None: keine Ergebnismenge
    rows: list[tuple]
    affected: int | None
    truncated: bool
```

| Datenbank | Modul | Abbruch |
|---|---|---|
| SQLite | `sqlite3` (Standardbibliothek) | `Connection.interrupt()` |
| Postgres | `psycopg` 3 | `Connection.cancel_safe()` |

Eine neue Datenbank braucht ein Modul in `drivers/` und einen Eintrag in der Registry, dazu Splitter-Regeln, falls ihr Dialekt abweicht. Module werden erst bei Bedarf geladen: Wer nur SQLite nutzt, braucht `psycopg` nicht. Treiber aus fremden Paketen (Python Entry Points) sind später möglich.

**Postgres mit Zertifikaten (vorgemerkt).** Der Treiber reicht die SSL-Optionen aus der Config unverändert an `psycopg` weiter:

```lua
shop = {
  driver = "postgres",
  -- host, dbname, user ...
  sslmode = "verify-full",
  sslrootcert = "~/certs/ca.crt",      -- prüft den Server
  sslcert = "~/certs/client.crt",      -- Anmeldung per Client-Zertifikat
  sslkey = "~/certs/client.key",
}
```

`~` in Pfaden löst das Plugin selbst auf. Der private Schlüssel darf nur für den eigenen Benutzer lesbar sein (`chmod 600`), sonst lehnt Postgres ihn ab. Zertifikate liegen nie im Dokument.

`max_rows` begrenzt die Ausgabe, nicht die Abfrage. `psycopg` lädt das Ergebnis standardmäßig vollständig in den Speicher, bei großen Tabellen hilft vorerst `LIMIT`.

## 7. Installation und Umgebung

### Installation mit lazy.nvim

```lua
{
  "<github-name>/nvimsql",
  ft = "markdown",
  opts = {
    default_connection = "dev",
    connections = { dev = { driver = "sqlite", path = "~/data/dev.db" } },
  },
}
```

- lazy.nvim klont das Repo und startet nach Installation und Update automatisch `build.lua`. Bei anderen Plugin-Managern übernimmt das `:SqlInstall`.
- `build.lua` legt eine venv in `stdpath("data")/nvimsql/venv` an und installiert dort `requirements.txt` (`psycopg[binary]`). Das System-Python bleibt unverändert.
- Der Python-Code des Plugins wird nicht installiert, sondern direkt aus dem Plugin-Ordner gestartet. Er passt dadurch immer zur Lua-Version.
- Wahl des Interpreters: `python` aus der Config, sonst die venv, sonst `python3`.
- Schlägt die Einrichtung fehl, z. B. ohne Internet, funktioniert SQLite trotzdem. Bei Postgres verweist die Fehlermeldung auf `:SqlInstall`.
- Voraussetzungen: `git`, `python3` und das venv-Modul (unter Debian/Ubuntu das Paket `python3-venv`).
- Nach einem Update des System-Pythons kann die venv unbrauchbar werden. `:checkhealth` erkennt das, `:SqlInstall` legt sie neu an.

Während der Entwicklung reicht `dir = "~/workspace/nvimsql"` statt des Repo-Namens.

### Umgebung

Auf diesem Rechner geprüft: Neovim 0.11.6, Python 3.14.4, SQLite 3.46.1. `psycopg` fehlt im System-Python.

- Mindestversionen (Vorschlag): Neovim 0.10, Python 3.10
- `psycopg[binary]` 3.3.11 ließ sich testweise in einer venv unter Python 3.14 installieren und importieren, ohne Compiler. Gegen eine echte Datenbank ist es noch nicht getestet.
- SQL-Highlighting in den Blöcken: über Treesitter (Parser `markdown` und `sql`) oder `vim.g.markdown_fenced_languages = { "sql" }`. Das Plugin bringt selbst kein Highlighting mit.
- `:checkhealth nvimsql` prüft Python, Module und Konfiguration.

## 8. Umsetzungsschritte

1. **Python-Kern mit SQLite:** Markdown-Leser, Splitter, Formatter, Treiber, Protokoll.
   Fertig, wenn sich der Prozess per JSON auf stdin bedienen lässt und die Tests laufen.
2. **Neovim-Anbindung:** `setup()`, `:SqlRun`, Ergebnistabellen einfügen und ersetzen.
   Fertig, wenn zweimaliges Ausführen eines Dokuments keine doppelten Ergebnisse erzeugt.
3. **Visuelle Auswahl und Mappings:** zeichen- und zeilenweise Auswahl, `keymaps`.
   Fertig, wenn nur die markierten Befehle laufen.
4. **Postgres und Installation:** Treiber, Passwörter, Dialektregeln, `build.lua`, `:SqlInstall`.
   Fertig, wenn lazy.nvim das Plugin samt venv einrichtet und Tests gegen eine lokale Postgres-Instanz laufen.
5. **Komfort und Doku:** `:SqlCancel`, `:SqlConnection`, `:SqlClear`, `:checkhealth`, Hilfe, README.

Tests: `pytest` für Python, Neovim headless für Lua. Die Postgres-Tests werden übersprungen, wenn keine Testdatenbank konfiguriert ist.

## 9. Entscheidungen

**Entschieden:** Das Dokument ist Markdown, SQL steht in ` ```sql `-Blöcken, Ergebnisse sind echte Markdown-Tabellen. Die Tabelle unter einem Block gehört zu diesem Block, ohne Marker.

**Ideen für nach Version 1:**

- Verbindung pro Block, z. B. ` ```sql shop `
- Mapping für den Block unter dem Cursor
- Rückfrage bei `DELETE` / `UPDATE` ohne `WHERE`, `DROP`, `TRUNCATE`, pro Verbindung einschaltbar (`confirm = true`)
