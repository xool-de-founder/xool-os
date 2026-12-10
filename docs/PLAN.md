# Xool OS – Bauplan

Ein schneller, nativer macOS-Browser mit KI-Agents (lokal zuerst, Cloud per API-Key optional), Second Brain, Sprachsteuerung mit Duplex-Mechanik und einer Design-Fläche mit Notion-artigen `/`-Blöcken.

Stand: 2026-11-26 · Status: Phasen 0–9 umgesetzt.

---

## 1. Entscheidung: Fork von `driceroland/Search` als Fundament

**Empfehlung: Search mit Git-Historie ins Repo importieren und als Basis umbauen**, nicht neu schreiben.

Warum:

- Search ist ein fertiger, schneller WebKit-Browser (AppKit, Swift 6 Toolchain, macOS 14+, ~14 MB, MIT-Lizenz). Tabs links/oben, `⌘K`-Tab-Switcher, Split View, Adblock vor dem Laden, Reader, Passwörter im Keychain, Bookmarks, History, Spaces.
- Es bringt bereits genau die Bausteine mit, die wir sonst selbst bauen müssten:
  - `AI.swift` / `AIClient.swift`: Provider **Anthropic, OpenAI, Gemini, OpenRouter, Ollama, LM Studio** und ein eingebautes Modell, Keys im Keychain, Streaming per SSE, Key wird nur an den eigenen Host geschickt.
  - `AgentControl.swift` / `AgentBanner.swift` / `AgentTrust.swift`: Ein Agent steuert **eigene Tabs** des offenen Fensters (read_page, click, type, wait_for), mit Erlaubnis-Dialog, sichtbarem Banner und Stop-Knopf. Das ist die Grundlage für „man sieht live, wie der Agent im Web sucht“.
  - `search-mcp`: MCP-Server, damit Claude Code/Codex den Browser benutzen können.

Vorgehen:

```bash
git remote add upstream https://github.com/driceroland/Search.git
git fetch upstream
git merge upstream/main --allow-unrelated-histories
```

Danach umbenennen (Target `Search` → `XoolOS`, Bundle-ID, App-Support-Ordner `~/Library/Application Support/Xool/`), `LICENSE` + `THIRD_PARTY_NOTICES.md` behalten und um einen Abschnitt „Basiert auf Search von Office Commun (MIT)“ ergänzen. `upstream` bleibt als Remote, damit Fixes aus Search übernommen werden können.

### Was aus Search bleibt / rausfliegt

| Bleibt | Fliegt raus (vorerst) |
|---|---|
| Browser, Tab, TabBar, Side, TabSwitcher, Omnibox, Address, Split, Spaces, Pins | `DevToolsFull`, `DevToolsLite`, `DevToolsShared` (großer Ballast) |
| Shield (Adblock), Reader, Hidden, Float/PiP | `Updater`, `UpdateNotice`, `publish.sh`, `tap.sh` (signiert auf Office Commun) |
| Passwords, Passkeys, Keychain-Vault | `ICloudSync`, `Sync*`, `Handoff` (später neu, eigener Container) |
| Bookmarks, History, Downloads | `Welcome`, `WhatsNew`, `IPhoneAsk`, alles, was an searchbrowser.app sendet |
| AI*, Agent* | `HomeStickers`, `HomeWalls`, `Import*` für Arc/Zen (später optional) |
| Settings, Prefs, Store, Shortcuts | Tests, die rausgeflogene Teile prüfen |

Ziel von Phase 0: `./build.sh` baut `Xool OS.app`, startet, lädt Seiten, keine Netzwerkanfrage an Office-Commun-Server.

---

## 2. Was aus `Paulito12209/jarvis-on-nod` übernommen wird

Jarvis besteht aus zwei Teilen: einer **Einrichtungs-Anleitung** (Ollama + Modell + 64k Kontext + Nod) und **Jarvis Stimme** (Python, ~2.700 Zeilen): Whisper (mlx) → Ollama (Streaming) → Piper TTS, mit Silero-VAD, Barge-in, Brückenphrasen, kleinem Entscheidungsmodell und Vorausdenken.

Übernommen wird nur, was die Fähigkeiten **mit einem Befehl** in Xool OS bringt:

| Jarvis-Teil | In Xool OS |
|---|---|
| `scripts/jarvis-mac.sh` (RAM prüfen, Modell wählen, Ollama installieren, `OLLAMA_CONTEXT_LENGTH=65536`, Modell laden, Tool-Test) | `scripts/xool-setup.sh`, angepasst. Zusätzlich in der App: **Einstellungen › Modelle › „Lokale KI einrichten“** startet dasselbe Skript mit sichtbarem Fortschritt. |
| `stimme/jarvis_stimme/*` (Stimme, Duplex) | **Phase A:** als Sidecar im App-Bundle (`Resources/voice/`), per `uv` in eine venv unter `~/Library/Application Support/Xool/voice` installiert, spricht mit der App über einen lokalen WebSocket. **Phase B:** nativ in Swift ersetzt (siehe 6.4). |
| `llm.py` `MODEL_PREFERENCE` (schnelle MoE-Modelle zuerst) | Standard-Reihenfolge im `ModelRouter`. |
| `app.py` „winziges Modell entscheidet, ob du Jarvis meinst“ | `DecisionModel` (siehe 6.3). |
| `bruecken.py` (Brückenphrasen, vorab vertont) | Duplex: Antwort-Lücke füllen. |
| `vorausdenken.py` (Thinker) | Hintergrund-Notizen pro Thread, „Übrigens …“-Vorschlag. |
| `werkzeuge.py` `web_suche` (DDGS / SearXNG) | Agent-Tool `web_search`, zusätzlich echter Browser-Tab statt nur API. |
| Nod (Browser, Dateien, Mail, Kalender, Erinnerungen) | Nod wird **nicht** eingebettet. Die Werkzeuge werden nativ: Browser = Xool selbst, Dateien = Second Brain + FileManager, Kalender/Erinnerungen = EventKit, Mail = `mailto:`/Mail.app per AppleScript. Optional: Nod über MCP anbinden. |

Ein-Befehl-Weg für Nutzer:

```bash
curl -fsSL https://raw.githubusercontent.com/<owner>/xool-os/main/scripts/xool-setup.sh | bash
```

Prüft den Mac, installiert/konfiguriert Ollama, lädt das passende Modell (48 GB+ → `qwen3.6:35b`, darunter `gpt-oss:20b`), richtet die Stimme ein und testet Tool-Calling. Löscht nichts, kein Admin-Passwort.

---

## 3. Design-System „Xool“ (Linear-clean)

Grundlage: Frontend-Design-Skill (eigene Haltung statt Template) + UI/UX-Pro-Max-Skill (`--design-system`, Dichte 8, Varianz 3, Motion 3).

**Abgleich mit UI/UX Pro Max:** Das Tool empfahl *Minimalism & Swiss Style* und *Inter* (passt), aber eine helle Teal/Orange-Palette. Die verwerfen wir, weil der Auftrag ausdrücklich das ruhige, dunkle Linear-Bild verlangt und Orange als zweite Akzentfarbe mit den Agent-Farben konkurrieren würde. Übernommen werden die Prüfliste (Kontrast 4.5:1, sichtbarer Fokus, `reduce motion`, SVG/SF-Symbol-Icons statt Emoji, Hover 150–250 ms) und die dichte Abstandsskala.

### Die eine mutige Stelle

Alles am Fenster ist grau, leise und gleichmäßig. **Farbe gibt es nur an den Agents**: jeder Agent hat eine eigene Farbe und ein kleines Gesicht (Blob mit zwei Augen, wie im Referenzbild). Diese Farbe taucht überall auf, wo der Agent etwas tut: in der Agent-Leiste unten, als Ring um „seinen“ Tab, als Rand seines Threads, als Cursor auf der Webseite, die er gerade bedient. So sieht man auf einen Blick, *wer* gerade *was* macht.

### Tokens

Farben (Dark, Standard):

| Token | Hex | Rolle |
|---|---|---|
| `canvas` | `#0E0F11` | Fensterhintergrund, Sidebar |
| `surface` | `#16171A` | Inhaltsfläche, Listen |
| `raised` | `#1E1F23` | Popover, Thread-Fenster, Hover-Zeilen |
| `line` | `#2A2B30` | Haarlinien 1 px |
| `text` | `#E8E8EA` | Primärtext (Kontrast > 12:1) |
| `text-muted` | `#8D919A` | Sekundärtext, Metadaten (≥ 4.6:1 auf `surface`) |
| `focus` | `#7C86E8` | Fokusring, Auswahl, Links in der Chrome |

Light-Modus spiegelt die Stufen (`canvas #F7F7F8`, `surface #FFFFFF`, `raised #F1F1F3`, `line #E4E4E7`, `text #1B1C1F`, `text-muted #6B6F78`). Die Seitenfarbe folgt dem Mac.

Agent-Farben (Startset, frei wählbar): Grün `#7BC47F`, Orange `#E07B45`, Blau `#5B7FE6`, Violett `#8B6CEB`, Teal `#6FB8A6`, Rosa `#D9719A`. Jede Farbe hat eine 12%-Fläche (`agent.bg`) und volle Farbe für Ring/Avatar.

Typografie: **Inter Variable** (im Bundle, wie Linear), eine Familie. Skala 11 / 12 / 13 (Basis) / 15 / 20 px; Gewichte 450 Text, 550 Labels/Navigation, 650 Überschriften. Ziffern tabellarisch (`tnum`) in Listen. Keine Großbuchstaben-Labels, keine Mono-Schrift für Metadaten.

Form: Radien nach Hierarchie: 4 px Chips/Pills, 6 px Zeilen und Buttons, 10 px Popover und Thread-Fenster, 14 px Agent-Avatare (Squircle). Schatten nur bei schwebenden Elementen (Thread-Fenster, Command-Palette), sonst Haarlinien. Abstände: 4 / 8 / 12 / 16 / 24 / 32.

Bewegung: nur als Antwort auf eine Aktion. Thread-Fenster wächst aus der angeklickten Agent-Pill (180 ms, ease-out); Wechsel Schwebefenster ↔ Seitenleiste als ein Morph (220 ms). Ein „denkt“-Zustand: Augen des Avatars blinzeln. Bei `reduce motion` alles sofort.

Klickflächen: mindestens 28×28 pt (macOS-Zeiger), Pills 28 pt hoch.

---

## 4. Fenster-Layout

```
┌───────────────┬─────────────────────────────────────────────────────────────┐
│ ● ● ●  Xool ▾ │  ‹  ›  ⟳   [ Adresse oder Frage an einen Agent …      ]  ⌘K │
│               ├─────────────────────────────────────────────────────────────┤
│  ⌕ Suchen     │                                                             │
│  ◫ Inbox    1 │                                                             │
│  ◉ Brain      │                  Webseite / Brain / Canvas                  │
│  ▢ Canvas     │                                                             │
│               │                                           ┌───────────────┐ │
│ Gepinnt       │                                           │ ● Launch Bot ⤢×│ │
│  ▣ ▣ ▣ ▣      │                                           │ Öffnet hn…  ↗ │ │
│ Agents        │                                           │ Liest Artikel │ │
│  ● Launch: hn │                                           │               │ │
│  ● Inbox: gm… │                                           │ [Nachricht…] 🎙│ │
│ Heute         │                                           └───────────────┘ │
│  ▢ linear.app │                                                             │
│  ▢ github.com │                                                             │
├───────────────┴─────────────────────────────────────────────────────────────┤
│ ◐ qwen3.6:35b · lokal ▾      ● Launch  ● Inbox  ● Mktg  ● Chief  +   ⌂ Agents│
└─────────────────────────────────────────────────────────────────────────────┘
```

Links ausgerichtet, eine durchgehende Grundlinie für Sidebar und Inhalt. Die untere Leiste gehört dem ganzen Fenster, nicht nur dem Inhalt.

### 4.1 Untere Leiste: „Agent-Leiste“

- **Links: Modell-Chip.** Zeigt das aktive Modell und ob es lokal (gefüllter Punkt) oder in der Cloud (Ring) läuft. Klick öffnet den Modell-Picker (4.4).
- **Mitte/rechts: Agent-Pills.** Jeder erstellte Agent als Pill in seiner Farbe: Mini-Avatar + Name. Reihenfolge per Drag änderbar, max. 7 sichtbar, Rest unter `…`. `⌥1`–`⌥9` ruft Agent 1–9.
  - **Klick auf eine Pill → öffnet sofort einen Thread mit diesem Agent** (neuer Thread oder letzter offener, einstellbar). Der Agent bringt seine Skills, sein Modell und seinen System-Prompt mit.
  - Zustand an der Pill: ruhig / denkt (blinzelt) / arbeitet im Browser (kleiner Tab-Zähler) / wartet auf dich (Punkt).
  - Rechtsklick: Neuer Thread, Letzte Threads, Agent bearbeiten, Aus Leiste entfernen.
- **`+`**: neuen Agent anlegen (Name, Farbe, Modell, Skills, Anweisungen).
- **Ganz rechts: „Agents“-Knopf.** Öffnet die Übersicht aller Agents (4.3).
- Gedrückt halten von `fn` (oder `⌥Leertaste`, einstellbar): Push-to-Talk an den zuletzt benutzten Agent.

### 4.2 Thread-Fenster

- **Standard: kleines Schwebefenster unten rechts** (380 × 520 pt, über dem Inhalt, verschiebbar, mehrere stapelbar als Tabs im Fensterkopf).
- Kopf: Avatar + Agent-Name, Modell-Chip, `–` minimieren (zurück in die Pill), `⤢` als Seitenleiste andocken, `⛶` groß, `×` schließen.
- **Einstellungen › Agents › „Threads öffnen als“: Schwebefenster unten rechts (Standard) / Seitenleiste rechts.** Seitenleiste: 400 pt, in der Breite ziehbar, schiebt die Webseite zur Seite statt sie zu verdecken.
- Inhalt: Nachrichten, darunter **Schritt-Protokoll** des Agents („Öffnet booking.com“, „Füllt Suche aus“, „Liest 3 Ergebnisse“). Jeder Browser-Schritt ist anklickbar und springt in den Tab, in dem er passiert.
- Eingabe: Textfeld mit `@` (Tab, Brain-Eintrag, Datei erwähnen), `/` (Skill aufrufen), Mikrofon-Knopf, Dateien per Drag.
- Leerer Thread: drei Skill-Vorschläge des Agents als Knöpfe, sonst nichts.

### 4.3 Agents-Übersicht (Knopf ganz rechts)

Wie der rechte Bereich im Referenzbild, als Panel von rechts (oder eigenes Fenster per `⇧⌘A`):

```
┌──────────────────────────────────────┐
│  Agents                     ⌕   +    │
│                                      │
│  ( •• )    ( •• )    ( •• )          │
│  Launch    Inbox     Mktg            │
│  Bot       Manager   Data            │
│                                      │
│  ( •• ) New Hires                    │
│         3 Intros in deinem Ton …     │
│  ( •• ) Expense Manager              │
│         Bericht eingereicht, 9 Bel…  │
│  ( •• ) Chief of Staff               │
│         Flug auf Freitag verschoben  │
│                                      │
│  ◐ Du · lokal: qwen3.6:35b           │
└──────────────────────────────────────┘
```

Oben: angepinnte Agents groß. Darunter: alle Agents nach letzter Aktivität, mit letzter Nachricht. Klick öffnet den Thread (gleiches Verhalten wie die Pill). Unten: eigenes Profil und aktives Standardmodell.

### 4.4 Modell-Auswahl und -Übersicht

- **Picker (Klick auf Modell-Chip):** Liste gruppiert nach *Lokal* (Ollama, LM Studio, eingebautes Modell; mit Größe und RAM-Ampel aus Jarvis) und *Cloud* (Anthropic, OpenAI, Gemini, OpenRouter; nur wenn ein Key hinterlegt ist). Suchfeld. Haken am aktiven Modell.
- **Einstellungen › Modelle:** pro Anbieter eine Zeile mit Status (verbunden / kein Key / läuft nicht), **API-Key-Feld** (Keychain, wird nur an den Host des Anbieters gesendet), „Verbindung testen“. Darunter Rollen-Zuordnung:
  - Chat (Standard), Agent & Werkzeuge, Entscheidung (klein, schnell), Embeddings (Brain), Stimme.
- Pro Agent kann das Modell überschrieben werden.
- Knopf „Lokale KI einrichten“ (startet `xool-setup.sh`, Fortschritt im Panel).

### 4.5 Tabs-Übersicht

- **Sidebar (Standard links):** Abschnitte *Gepinnt* (Icons), *Agents* (Tabs, die ein Agent gerade bedient, mit Ring in seiner Farbe und seinem Avatar), *Heute*, *Früher* (eingeklappt). Ziehen zwischen Abschnitten. `⌘S` blendet die Sidebar aus.
- **`⌘K` Tab-Switcher** (aus Search) erweitert um Agents, Threads, Brain-Einträge und Befehle.
- **Übersicht `⇧⌘\`:** Rasteransicht aller Tabs mit Vorschaubild, gruppiert nach Space und Agent; tippen filtert; Mehrfachauswahl zum Schließen/Verschieben.
- Agent-Tabs zeigen live, was passiert: Ring in Agent-Farbe, farbiger Zeiger auf der Seite, Banner oben mit „Stop“ (AgentBanner aus Search).

---

## 5. Architektur

```
Sources/
  XoolOS/                (bisher Sources/Search – Browser-Kern, umbenannt)
  XoolUI/                Design-Tokens, Agent-Leiste, Thread-Fenster, Übersichten
    Theme.swift          Tokens (Farben, Typo, Radien) – einzige Quelle für Werte
    AgentDock.swift      untere Leiste
    ThreadWindow.swift   Schwebefenster / Seitenleiste
    AgentsOverview.swift
    ModelPicker.swift
    TabsOverview.swift
  XoolAgents/
    Agent.swift          Name, Farbe, Avatar, Modell, Anweisungen, Skills
    AgentStore.swift     JSON in Application Support/Xool/agents
    Thread.swift         Nachrichten + Schritte, persistiert
    AgentRuntime.swift   Tool-Loop (streaming), Abbruch, Erlaubnisse
    Tools/               browser.*, web_search, brain.*, calendar.*, reminders.*, files.*
    Skills.swift         SKILL.md-Format (kompatibel zu Claude-Skills)
  XoolModels/
    ModelRouter.swift    Rollen → Provider/Modell, Fallback lokal → Cloud
    DecisionModel.swift  kleines Modell: Absicht, Tool ja/nein, lokal/Cloud
    OllamaCatalog.swift  /api/tags, /api/ps, Pull mit Fortschritt
  XoolVoice/
    VoiceBridge.swift    Phase A: WebSocket zum Python-Sidecar
    Duplex/              Phase B: nativ (VAD, STT, TTS, Barge-in, Brücken)
  XoolBrain/
    BrainStore.swift     SQLite (System-SQLite3) + FTS5, Dateien im Ordner
    Ingest.swift         PDFKit, Vision-OCR, QuickLook-Vorschau, Text
    Embeddings.swift     über Ollama (z. B. nomic-embed-text)
  XoolCanvas/            WKWebView-Host für die Design-Fläche
web/canvas/              Canvas + Block-Editor (TypeScript, gebündelt ins App-Bundle)
scripts/xool-setup.sh    Ein-Befehl-Einrichtung (aus jarvis-mac.sh)
Resources/voice/         jarvis_stimme (Phase A)
```

Keine neuen Swift-Abhängigkeiten (wie Search: nur Systemframeworks). UI in AppKit, wo Search AppKit nutzt; neue Panels dürfen SwiftUI in `NSHostingView` sein.

### 5.1 Agent-Runtime

1. Eingabe (Text oder Sprache) → `DecisionModel` (lokal, <300 ms): Ist das an den Agent gerichtet? Braucht es Werkzeuge? Reicht lokal oder Cloud (nur wenn erlaubt und Key da)?
2. `AgentRuntime` streamt die Antwort vom gewählten Modell, führt Tool-Calls aus, schreibt jeden Schritt ins Thread-Protokoll.
3. Browser-Tools rufen **intern** dieselben Funktionen wie `AgentControl` (eigene Agent-Tabs, Erlaubnis pro Agent und Domain, keine Passwörter/Karten/Codes, nie private Tabs). Kein Socket-Umweg innerhalb der App.
4. Agent-Tabs sind sichtbar und jederzeit mit „Stop“ beendbar.

### 5.2 Duplex-Mechanik

Aus Jarvis übernommen, auf Agents erweitert: Mikrofon hört weiter, während der Agent spricht (Barge-in stoppt Sprache und Generierung sofort); Brückenphrase nur, wenn die erste Antwort-Satz noch nicht da ist; Satz-für-Satz-TTS, während das Modell weiterschreibt; in Pausen bereitet der Thinker Notizen vor. Sprachbefehle können auch Browser-Aktionen sein („öffne meine Mails“, „such günstige Flüge nach Lissabon“), die man dann live im Agent-Tab sieht.

### 5.3 Second Brain

Ein Ort für alles: Dokumente, beliebige Dateien (Original bleibt als Datei, Text/OCR wird indiziert), Skills, Lesezeichen (verknüpft mit Search-Bookmarks), Notizen, gespeicherte Seiten (Reader-Text). Volltextsuche (FTS5) + semantische Suche (Embeddings lokal). Agents lesen/schreiben über `brain.search`, `brain.save`, `brain.read`. Alles unter `~/Library/Application Support/Xool/Brain`, nichts in einer Cloud.

### 5.4 Design-Fläche (Canvas + Blöcke)

Unendliche Fläche (Rahmen, Formen, Text, Bilder, Verbindungen, Zoom/Pan) wie Figma; jedes Text-Element ist ein Block-Dokument mit `/`-Menü wie Notion (Überschrift, Liste, Todo, Bild, Code, Tabelle, Brain-Verweis, Agent fragen). Umsetzung als lokale Web-App im WKWebView: Block-Editor auf **TipTap** (MIT) mit eigenem Slash-Menü, Canvas als eigene schlanke Engine (Canvas2D/SVG). Speichert in den Brain-Store. Agents können Blöcke und Frames erzeugen.

---

## 6. Phasen mit Abnahmekriterien

### Phase 0 – Fundament
- Search mit Historie importieren, `upstream`-Remote, umbenennen zu Xool OS, Streichliste aus Abschnitt 1 umsetzen.
- **Fertig, wenn:** `./build.sh` baut, App startet, Tabs/Seiten/`⌘K` funktionieren, `swift test` grün für verbleibende Tests, keine Anfragen an Office-Commun-Hosts (per `grep` und Netzwerk-Log geprüft).

### Phase 1 – UI-Hülle (Fokus dieses Plans)
- `Theme.swift` mit allen Tokens aus Abschnitt 3; Sidebar, Adressfeld und Settings auf Tokens umstellen; Inter einbinden.
- Agent-Leiste mit Modell-Chip, Pills, `+`, Agents-Knopf.
- Thread-Fenster (Schwebefenster + Seitenleiste) inkl. Einstellung „Threads öffnen als“.
- Agents-Übersicht, Modell-Picker, Tabs-Übersicht (`⇧⌘\`), Sidebar-Abschnitt „Agents“.
- Zunächst mit echtem Chat über `AIClient` (noch ohne Tools), damit die UI von Anfang an funktioniert.
- **Fertig, wenn:** Agent anlegen → erscheint als Pill → Klick öffnet Thread unten rechts → Nachricht bekommt gestreamte Antwort vom gewählten Modell; Umschalten auf Seitenleiste in den Einstellungen wirkt sofort; Modellwechsel im Chip wirkt auf den nächsten Turn; Fokus per Tastatur überall sichtbar; Light und Dark geprüft per Screenshot.

### Phase 2 – Modelle & API-Keys
- Settings › Modelle wie 4.4; Anthropic/OpenAI/Gemini/OpenRouter per Key, Ollama/LM Studio automatisch erkannt; Rollen; `OllamaCatalog` mit Pull-Fortschritt; `DecisionModel`.
- **Fertig, wenn:** Mit einem Claude-Key antwortet ein Agent über Anthropic; ohne Key und mit Ollama komplett lokal; Key liegt nur im Keychain.

### Phase 3 – Agents mit Werkzeugen, live im Browser
- AgentRuntime + Tool-Loop; Browser-Tools intern über AgentControl; `web_search`; Skills (SKILL.md); Schritt-Protokoll mit Sprung zum Tab; Ring/Zeiger in Agent-Farbe.
- **Fertig, wenn:** „Suche die drei neuesten Artikel zu X und fasse sie zusammen“ öffnet sichtbar einen Agent-Tab, man sieht Klicks und Navigation, Stop bricht sofort ab.

### Phase 4 – Jarvis: Ein-Befehl-Einrichtung & Stimme
- `scripts/xool-setup.sh` aus `jarvis-mac.sh`; Knopf in den Einstellungen; Voice-Sidecar (Phase A) mit Push-to-Talk und Duplex; danach nativer Ersatz (SpeechAnalyzer/SFSpeechRecognizer, AVSpeechSynthesizer oder Piper, VAD, Barge-in).
- **Fertig, wenn:** Ein Befehl richtet auf einem frischen Mac Ollama + Modell + Stimme ein; man kann einem Agent per Sprache einen Browser-Auftrag geben und ihn unterbrechen.

### Phase 5 – Second Brain
- BrainStore, Ingest aller Dateitypen, Bookmarks/Skills/Docs, Brain-Ansicht in der Sidebar, Brain-Tools für Agents.
- **Fertig, wenn:** PDF/Bild/Markdown reinziehen → in Sekunden über Volltext und Bedeutung auffindbar, Agent zitiert daraus.

### Phase 6 – UI-Korrekturen nach Review (vor allem anderen)

Feedback aus dem ersten echten Test (Screenshots hell/dunkel, 2026-11-26). Diese Phase **ersetzt** die Abschnitte 4.1, 4.3 und 4.5 dort, wo sie widersprechen. Was hier steht, ist ab jetzt der **Layout-Vertrag** (siehe 6.1) und gilt für alle späteren Phasen.

**A. Kontrast in der Sidebar**
- Zurück / Vor / Neu laden oben neben den Ampeln sind kaum sichtbar. Aktiv: `text-muted` (≥ 4.5:1 gegen `canvas`), Hover: `text`, deaktiviert: `text-muted` mit 45 % Deckkraft (nicht unsichtbar). Hell und dunkel prüfen.
- Die Zeile „+ New tab“ unter dem aktiven Tab ist zu schwach: auch `text-muted`, Hover `text` mit `raised`-Fläche.

**B. Untere Leiste neu: nur Agents, rechts ausgerichtet**
- Die durchgehende Fensterleiste unten (über Sidebar und Inhalt) entfällt. Die Sidebar reicht bis ganz nach unten.
- Unter der Inhaltsfläche bleibt ein schmaler Streifen (gleiche Höhe wie heute, **ohne** Trennlinie und ohne eigene Fläche, `canvas`-Hintergrund). Er enthält **nur** die Agent-Pills und den „Agents“-Knopf, **rechts ausgerichtet**:
  `…  [● Chief] [● Mktg] [● Inbox] [● Launch Bot]  [⌗ Agents]|` – der Agents-Knopf liegt bündig am rechten Rand (gleicher Abstand wie die Inhaltsfläche), der **erste Agent sitzt direkt links daneben**, weitere Agents reihen sich nach links an. `+` (Agent anlegen) steht ganz links in der Pill-Reihe.
- Der Modell-Chip zieht aus der Leiste ins Eingabefeld (siehe D) und in den Kopf des Thread-Fensters (gibt es schon).
- Thread-Schwebefenster sitzt weiterhin unten rechts, jetzt direkt über diesem Streifen.

**C. Agents-Übersicht rechts statt Sidebar-Abschnitt**
- Den Sidebar-Abschnitt „Agents“ entfernen. Agent-Tabs bleiben in der normalen Tab-Liste, erkennbar am Ring in Agent-Farbe.
- Der Agents-Knopf öffnet die Übersicht als **rechtes Seitenpanel** (schiebt den Inhalt, verdeckt ihn nicht), genau wie Referenz-Screenshot: oben angepinnte Agents groß als Blob-Avatar mit Namen darunter (der aktive mit `raised`-Fläche hinterlegt), darunter Liste aller Agents mit Blob, Name und letzter Nachricht (eine Zeile, abgeschnitten). **Keine** Profilzeile unten. Esc oder erneuter Klick schließt.

**D. Eingabefeld (Neuer Tab und Adressfeld) überarbeiten**
- Höher und ruhiger: 52 pt, Radius 12, `surface`-Fläche mit 1 px `line`, kein Schlagschatten, im Dunkeln keine sichtbare Kastenkante außer der Haarlinie. Platzhalter: „Adresse eingeben oder Agent fragen“.
- Rechts im Feld: **Modell-Chip** (klein, `text-muted`), dann **Diktat-Knopf** mit Wellenform-Icon (`waveform`). Klick startet Diktat über die VoiceBridge aus Phase 4 (Text landet im Feld, Wellenform animiert während der Aufnahme, Esc bricht ab). Gleiches Diktat auch im Thread-Eingabefeld (das Mikrofon dort wird auf `waveform` vereinheitlicht).
- Kein Composer mit Anhängen/Werkzeugen in diesem Feld.

**E. Neuer-Tab-Visual (nur Code, dezent)**
- Referenz: Logo in der Mitte, dahinter Lichtstreifen, unten flüssiges Metall. Umsetzung **zurückhaltender**:
  - Mitte: das Xool-Zeichen (geschwungenes „Λ“, als Vektorpfad nachgezeichnet, metallischer Verlauf `text` → `text-muted`), ~56 pt, über dem Eingabefeld.
  - Dahinter **Sternschnuppen / Warp**: wenige (12–20) feine Lichtstriche, die aus der Mitte hinter dem Logo nach außen beschleunigen und verblassen, wie ein Sprung auf Lichtgeschwindigkeit. Farbe kühles Weiß/Blau mit niedriger Deckkraft (≤ 35 %). Kein Bokeh-Teppich.
  - Unten: **sehr flache, langsame Metallwelle** (eine Fläche, ein Glanzlicht), maximal unteres Fünftel, Deckkraft niedrig, keine klassischen Sinuswellen-Linien.
  - Hell-Modus: dieselbe Szene mit grauem Metall auf `canvas`, Striche in Grau.
  - Technik: Core Animation oder Metal-Layer, kein Video, kein Bild. Läuft nur, solange der Neue Tab sichtbar ist (pausiert sonst), < 3 % CPU. Bei `reduce motion` statisches Standbild.
  - Abschaltbar in Einstellungen › Erscheinungsbild („Bewegter Hintergrund im neuen Tab“).

**F. Sidebar-Gruppen neu**
- Gruppe **„Ressourcen“** (Abschnittstitel wie heute „Agents“, Satzschreibung) mit drei Einträgen, alle mit Icon **und** ausgeschriebenem Namen:
  - **Brain** – alles Schriftliche: Docs, Notizen, Skills, gespeicherte Seiten, Dateien mit Text.
  - **Lesezeichen** – die Bookmarks (heute nur ein Icon ohne Text).
  - **Medien** – Bilder, Videos, Audio (Brain-Einträge mit Bild/Video/Audio-Typ, eigene Rasteransicht mit Vorschaubildern).
- Brain-Ansicht filtert Medien künftig aus; Medien-Ansicht zeigt nur diese. Gleicher BrainStore, nur ein anderer Filter.

**G. Sidebar-Fuß**
- Ganz unten in der Sidebar **eine** Zeile: links `⚙ Einstellungen` (Icon + Text, `text-muted`, Hover `text`), rechts zwei Icon-Knöpfe ohne Text: **Tastatur** (`keyboard`) und **Hell/Dunkel-Umschalter** (`sun.max` / `moon`, schaltet zwischen hell, dunkel; Rechtsklick „Wie der Mac“). Kein Profilbild.
- Icon-Hierarchie: Navigationseinträge `text` (aktiv) / `text-muted` (ruhig); Fuß-Icons `text-muted`, Hover `text` auf `raised`; nichts davon in Akzent- oder Agent-Farbe.
- Tastatur-Knopf öffnet ein **Popover innerhalb der Sidebar direkt über der Einstellungen-Zeile** (gleiche Breite wie die Sidebar minus Rand, Radius 10, `raised`): Titel „Tastenkürzel“, gruppierte Liste (Navigation, Tabs, Agents, Brain, Stimme) mit den echten Kürzeln aus `ShortcutsPage`/Menüs, Kürzel rechts als Tastenkappen. Esc oder Klick daneben schließt. Später (nicht jetzt) kann hier ein Kennenlern-Rundgang dazukommen.

**Fertig, wenn:** alle Punkte A–G in hell und dunkel per Screenshot belegt sind (Neuer Tab mit Visual, Thread offen, Agents-Panel offen, Tastenkürzel-Popover offen, Medien-Ansicht); Kontraste der Sidebar-Icons gemessen ≥ 4.5:1 (aktiv) bzw. ≥ 3:1 (Icons); Visual pausiert im Hintergrund und respektiert `reduce motion`; Release-Build grün; committet und gepusht.

#### 6.1 Layout-Vertrag (gilt für Phase 6–7, ersetzt durch 8.1)
- Sidebar von oben nach unten: Ampeln + Zurück/Vor/Neu laden · Tabs (Gepinnt, Heute …) · Gruppe „Ressourcen“ (Brain, Lesezeichen, Medien) · Fuß (Einstellungen | Tastatur, Hell/Dunkel). Keine Agents-Liste in der Sidebar.
- Unten rechts unter dem Inhalt: Agent-Pills + Agents-Knopf, rechtsbündig. Sonst nichts in dieser Zeile.
- Agents-Übersicht und Threads (als Seitenleiste) erscheinen **rechts**.
- Modell-Wahl lebt im Eingabefeld und im Thread-Kopf.
- Neue Funktionen (z. B. Canvas) bekommen einen Eintrag in der Sidebar (Tabs-Bereich oder „Ressourcen“) und öffnen im Inhaltsbereich; sie ändern diese Struktur nicht. Abweichungen nur nach Rückfrage.

### Phase 7 – Canvas + Blöcke
- `web/canvas` (TipTap + Slash-Menü + Canvas-Engine), Host in WKWebView, Speichern im Brain, Agent-Befehle.
- Einstieg: Canvas-Dokumente erscheinen als eigene Einträge in der Tab-Liste bzw. unter „Ressourcen › Brain“; der Layout-Vertrag 6.1 bleibt unverändert, Design-Tokens aus `Theme.swift`.
- **Fertig, wenn:** Frame anlegen, Text mit `/` in Blöcke verwandeln, Bild einfügen, speichern, nach Neustart wieder da; Screenshots zeigen, dass Sidebar, untere Agent-Zeile und Eingabefeld exakt wie nach Phase 6 aussehen.

### Phase 8 – Zweites Review: Logo, Jarvis-Hierarchie, Panel aus der Inhaltsfläche

Feedback aus dem Test nach Phase 7 (2026-11-26). Referenzbilder: `docs/review/p8-*`. Diese Phase **ändert den Layout-Vertrag** (vom Nutzer so gewünscht). Die neue Fassung steht unter 8.1 und ersetzt 6.1.

**A. Neues Xool-Zeichen (ersetzt das „Λ“)**
- Form (siehe `p8-logo-skizze.png`): ein abgerundetes Quadrat, aufgeteilt in **vier abgerundete Dreiecke** (oben, rechts, unten, links). Die Grundseiten liegen an den Außenkanten, die Spitzen zeigen zur Mitte. Die **Zwischenräume bilden ein X**. Alle Ecken stark gerundet, die Spitzen weich.
- Dreiecke: hellsilber/grau, leicht weichgezeichnet (feiner innerer Verlauf, minimaler Blur am Rand), matt-metallisch, kein harter Glanz.
- **Hinter den Dreiecken, sichtbar nur im X-Zwischenraum:** ein Liquid-Glass-Hintergrund, also ein lebendiger, sanft vibrierender Verlauf mit Welle. Er wirkt wie Licht hinter Glas und hat einen hellen Lichtsaum an den Kanten der Dreiecke (siehe `p8-liquid-glass-kante.png`). **Radiale Deckkraft:** 100 % in der Mitte, zu den vier Ausgängen des X hin auf 0 %.
- Technik: Core Animation (CAShapeLayer-Maske für die Dreiecke, CAGradientLayer/CAEmitter oder ein kleiner Metal-Shader für die Glas-Welle). Ruhig: Welle mit ≤ 0.3 Hz, Pause im Hintergrund, `reduce motion` = Standbild. Hell- und Dunkel-Variante.
- Das Zeichen ersetzt das „Λ“ überall: Neuer Tab (die Warp-Sternschnuppen bleiben dahinter), App-Icon (`Icon/`), Jarvis-Avatar (siehe C) und About.

**B. Sidebar-Feinschliff**
- Gruppe „Resources“ heißt jetzt **„Sources“**.
- Der Gruppentitel ist **ruhiger** als seine Einträge: 11 pt, Gewicht 550, Farbe `text-muted` mit 70 % Deckkraft. Brain, Bookmarks und Media bleiben 13 pt in `text-muted` (aktiv `text`). „Settings“ bleibt, wie es ist.
- **Abstand** zwischen dem letzten Eintrag (Media) und der Settings-Zeile: 20 pt (zwischen 16 und 24), damit der Fuß als eigener Bereich erkennbar ist.

**C. Jarvis als Haupt-Agent, Hierarchie**
- Es gibt immer einen **Haupt-Agent „Jarvis“** (nicht löschbar, umbenennbar). Farbe: „Jarvis-Silber“, also der Liquid-Glass-Look des neuen Zeichens. Sein Avatar ist das animierte Zeichen in klein, nicht ein Blob.
- Jarvis hat **drei Assistenten** („rechte Hände“, frei wählbar aus den vorhandenen Agents, Standard: die ersten drei). Alle übrigen sind **weitere Agents**.
- Jarvis delegiert: AgentRuntime bekommt ein Tool `delegate(agent, task)`, mit dem Jarvis Aufgaben an einen Assistenten oder Agent gibt. Der Schritt erscheint im Protokoll und öffnet auf Wunsch dessen Thread.
- **Agents-Panel (rechts), neu gegliedert:**
  1. Oben **Jarvis' „Büro“**: als Einziger in einem eigenen Container (`raised`-Fläche, Radius 12). Darin großes animiertes Zeichen, Name, letzte Nachricht und eine Zeile „Mit Jarvis sprechen“ (Diktat-Knopf + Eingabe).
  2. Darunter die **drei Assistenten** groß nebeneinander (Blob-Avatar, Name).
  3. Darunter die **Liste der weiteren Agents** (Blob, Name, letzte Nachricht).
  Keine Profilzeile.

**D. Untere Agent-Zeile**
- Rechtsbündig von rechts nach links: `[Agents]` · **Jarvis** · Assistent 1 · Assistent 2 · Assistent 3 · **Mehr-Chip** · `+`.
- **Mehr-Chip** (z. B. „+4“ bzw. `ellipsis` mit Zahl, gleiche Pill-Form, neutral grau): Klick öffnet ein Popover nach oben mit der Liste der weiteren Agents (Blob, Name). Klick auf einen öffnet seinen Thread. Ohne weitere Agents ist der Chip ausgeblendet.

**E. Panel wächst aus der Inhaltsfläche (ohne Trennlinie)**
- Die senkrechte Trennlinie zwischen Inhalt und rechtem Panel entfällt (`p8-panel-ohne-trennlinie.png`, rot).
- Inhalt und Panel liegen in **einer gemeinsamen abgerundeten Inhaltskarte** (grüne Markierung). Beim Öffnen wächst die Karte nach rechts und das Panel erscheint im Hintergrund der Karte, rechts neben der Seite. Abgegrenzt wird es nur durch eine minimal andere Fläche (`surface` vs. `canvas`-nahe Tönung) und Abstand, nicht durch eine Linie. Die untere Agent-Zeile bleibt unter der Karte. Der Agents-Knopf liegt bündig mit der rechten Kartenkante.
- Gilt genauso für den Thread als Seitenleiste.

**F. Animation: Agents-Knopf → Panel**
- Klick auf „Agents“: Das Panel entsteht aus der unteren Zeile. Die Pills (Jarvis, Assistenten) **fliegen in das Panel und steigen an ihre Plätze** (Jarvis ins Büro, Assistenten in die Dreierreihe). Gleichzeitig wächst die Karte nach rechts. Matched-Geometry-Übergang, ca. 320 ms, ease-out, leichte Staffelung (30 ms pro Pill). Schließen spielt das Ganze rückwärts.
- `reduce motion`: einfaches Überblenden ohne Flug.

**G. Kürzel und Sprache auslösen**
- **`⌘T` öffnet zuverlässig einen Neuen Tab** (mit Fokus im Eingabefeld). Prüfen, ob ein Agent-, Canvas- oder Brain-Kürzel `⌘T` überlagert, und das beheben.
- **Sprache direkt auslösen, nativ.** Vorschlag, alle drei umsetzen:
  1. **Globales Kürzel** (Standard `⌥⌘J`, einstellbar über `HotKey.swift`, funktioniert auch, wenn Xool im Hintergrund ist): startet sofort Zuhören bei Jarvis. Halten = Push-to-Talk, kurz drücken = bis Stille.
  2. **Menüleisten-Symbol** (NSStatusItem mit dem neuen Zeichen): Klick startet Zuhören, das Symbol pulsiert dabei. Rechtsklick öffnet Menü (Letzte Threads, Xool öffnen, Stimme aus).
  3. **App Intent „Mit Jarvis sprechen“** (AppIntents-Framework): erscheint in Kurzbefehlen und Spotlight, lässt sich auf die Action-Taste, per Siri oder als Tastaturkurzbefehl in Systemeinstellungen legen.
  In der App selbst bleibt der Wellenform-Knopf im Eingabefeld. Zusätzlich startet ein Klick auf Jarvis' Pill mit gedrückter `⌥`-Taste sofort das Zuhören.

**Fertig, wenn:** neues Zeichen im Neuen Tab, Agents-Panel und Menüleiste in hell und dunkel per Screenshot belegt; Animation Agents-Knopf → Panel als kurze Bildschirmaufnahme oder Bildfolge (`docs/shots/p8-*`); `⌘T` öffnet einen Tab; globales Kürzel und Menüleisten-Symbol starten das Zuhören (mit WAV-Eingabe testbar); App Intent erscheint in Kurzbefehlen; Release-Build grün; committet und gepusht.

#### 8.1 Layout-Vertrag (ersetzt 6.1, gilt ab Phase 8)
- Sidebar von oben nach unten: Ampeln + Zurück/Vor/Neu laden · Tabs · Gruppe „Sources“ (Brain, Bookmarks, Media) · 20 pt Abstand · Fuß (Settings | Tastatur, Hell/Dunkel). Keine Agents-Liste in der Sidebar.
- Inhalt und rechte Panels (Agents-Übersicht, Thread als Seitenleiste) teilen sich **eine** abgerundete Inhaltskarte, ohne Trennlinie.
- Unter der Karte, rechtsbündig: `+` · Mehr-Chip · Assistenten 3–1 · Jarvis · Agents-Knopf (bündig mit der Kartenkante). Sonst nichts in dieser Zeile.
- Agents-Panel: Jarvis-Büro oben, drei Assistenten, Liste weiterer Agents.
- Modell-Wahl lebt im Eingabefeld und im Thread-Kopf. **Ab Phase 11 gilt für den Thread (Schwebefenster und Seitenleiste) der Messenger-Stil:** oben mittig das Gesicht des Agents mit dem Namen in einer Kapsel (die Kapsel zeigt einen Punkt, wenn Live an ist; das Modell steht im Tooltip), links oben ein runder Menü-Knopf (neuer Thread, letzte Threads, alle Agents, Modell wählen), rechts die vier Fensterknöpfe (minimieren, andocken, größer, schließen) in einer kleinen Kapsel. Keine Tab-Leiste, kein „Einladen“. Nachrichten als Blasen (eigene rechts in Akzentfarbe mit weißer Schrift, Agent links in `raised`, Radius 22), Zeitstempel als zentrierter Trenner nach mehr als 10 Minuten Pause, Antwort-Chips mit gestricheltem Rand in der Agent-Blase, unten eine Kapsel-Eingabe mit `+` (Anhänge), „Message“ und Mikrofon (Live) bzw. Senden-Pfeil. Die Modell-Wahl im Thread-Kopf wandert in das Menü (Tooltip am Namen).
- Neue Funktionen bekommen einen Eintrag in der Sidebar und öffnen im Inhaltsbereich. Sie ändern diese Struktur nicht. Abweichungen nur nach Rückfrage.

### Phase 9 – Jarvis spricht: echte Duplex-Stimme, einsatzbereit

Anlass: Test nach Phase 8. Diktat kommt als Text im Jarvis-Thread an, Jarvis antwortet aber nur schriftlich und behauptet sogar, er könne keine Sprache empfangen. Ursachen laut Befund: Der Voice-Sidecar ist im echten Profil **nicht installiert** (`~/Library/Application Support/Xool/voice` fehlt), deshalb läuft nur Apple-Diktat ohne Sprachausgabe. Außerdem weiß Jarvis' System-Prompt nicht, dass er ein Sprachassistent ist. Ziel: Man spricht mit Jarvis wie mit `jarvis_stimme` im Terminal (jarvis-on-nod), nur in der App.

**A. Einsatzbereit ohne Handarbeit**
- Beim ersten Gespräch mit Jarvis, falls die Stimme fehlt: Karte im Jarvis-Büro „Stimme einrichten (ca. X GB)“. Ein Klick startet `xool-setup.sh --only-voice` mit Fortschritt (venv, mlx-whisper, Silero-VAD, Piper-Stimme `de_DE` hoher Qualität). Danach startet der Sidecar automatisch mit der App und bleibt warm (Modelle vorgeladen).
- Statusanzeige im Büro und in der Menüleiste: bereit / hört zu / denkt / spricht / Stimme fehlt (mit Knopf).
- Fallback, wenn der Sidecar nicht läuft: **native Kette** (SpeechAnalyzer bzw. SFSpeechRecognizer + AVSpeechSynthesizer mit der besten deutschen Premium-Stimme), aber **immer mit Sprachausgabe**. Jarvis antwortet nie stumm auf gesprochene Eingaben.

**B. Jarvis weiß, dass er spricht**
- System-Prompt für Sprach-Turns: „Du bist Jarvis, ein Sprachassistent. Der Nutzer spricht mit dir, deine Antwort wird vorgelesen.“ Kurze, natürliche Sätze, kein Markdown, keine Listen, Zahlen und Links sprechbar (`clean_for_speech`). Im Thread steht der Text trotzdem formatiert.
- Antwort im Thread und gleichzeitig gesprochen. Satz für Satz, während das Modell weiterschreibt.

**C. Duplex wie im Terminal**
- **Gesprächsmodus** (Knopf im Büro, Menüleiste, `⌥⌘J` kurz drücken): Mikrofon bleibt offen, VAD erkennt Satzende (Silero, Pausenlänge einstellbar), kein Knopfdrücken pro Satz. Halten von `⌥⌘J` bzw. `fn` = Push-to-Talk wie bisher.
- **Barge-in:** Spricht man dazwischen, verstummt Jarvis sofort und die Generierung bricht ab. **Echo-Unterdrückung** über `AVAudioEngine` Voice Processing (`setVoiceProcessingEnabled(true)`) bzw. im Sidecar, damit Jarvis sich nicht selbst unterbricht.
- **Vorausdenken** (`vorausdenken.py`/Thinker): In Pausen bereitet Jarvis Notizen vor, optional ein kurzes „Übrigens …“.

**D. Weiß, dass ich ihn meine (Session-Modell)**
- **Gesprächssitzung:** Nach „Jarvis …“ oder nach einer Antwort bleibt eine Sitzung offen (Standard 20 s, einstellbar). Folgefragen gehen ohne Weckwort an ihn.
- **Adressaten-Entscheidung:** Das kleine `DecisionModel` bekommt den Satz plus die letzten Turns und entscheidet: „an Jarvis“ / „nicht an Jarvis“ (Gespräch mit jemand anderem, Selbstgespräch, Fernseher). Nicht gemeint → ignorieren, nichts sagen.
- Optional **Weckwort „Jarvis“** lokal (openWakeWord, Apache-2.0, eigenes Modell oder generisch), standardmäßig aus, in den Einstellungen an.

**E. Brückenphrasen-Bibliothek (200–300) und Sofort-Einschätzung**
- `bruecken.py` auf **250+ deutsche Gesprächsanfänge** ausbauen, nach Situation gruppiert. Zum Beispiel: Verstanden („Okay, verstehe.“, „Alles klar.“), Nachdenken („Hm, lass mich kurz überlegen.“), Lob/Idee („Das ist eine richtig gute Idee.“, „Spannender Punkt.“, „Großartiger Gedanke.“), Überraschung („Oh, das hatte ich nicht bedacht.“), Befehl („Mach ich.“, „Bin dran.“), **Websuche** („Moment, ich schau kurz im Netz nach.“), **Browser** („Ich öffne das mal.“), **Brain** („Ich schau in deine Notizen.“), Rückfrage, Entschuldigung, Abschied. Alle beim Start einmal vertont und auf Platte gecacht, Abspielen kostet 0 ms. Keine Wiederholung derselben Phrase in kurzer Folge.
- Das `DecisionModel` schätzt **sofort** (< 300 ms) ein: Reicht das Wissen des Modells, oder braucht es `web_search`, Browser oder Brain? Daraus folgen die Kategorie der Brückenphrase (z. B. „Ich schau kurz nach“) und die Tools für den Lauf. Die Phrase wird nur gespielt, wenn der erste echte Satz nicht schneller da ist.
- Ziel-Latenzen: Brückenphrase < 300 ms nach Sprechende, erster echter Satz < 1.5 s (schnelles MoE-Modell zuerst, `MODEL_PREFERENCE` aus jarvis-on-nod), Abbruch bei Barge-in < 150 ms.

**F. Open-Source-Stack** (alles lokal): mlx-whisper (Apple Silicon) bzw. whisper.cpp, Silero-VAD, Piper (de_DE, hohe Qualität), openWakeWord (optional), Ollama für LLM und Entscheider. Lizenzen in `THIRD_PARTY_NOTICES.md`. Später prüfen (nicht in dieser Phase): ein echtes Full-Duplex-Sprachmodell (z. B. Kyutai Moshi) als Alternative.

**Fertig, wenn:** auf dem echten Profil einmal „Stimme einrichten“ durchläuft und der Sidecar danach mit der App startet. Jarvis antwortet auf gesprochene Fragen hörbar auf Deutsch, Satz für Satz, ohne Markdown-Vorlesen. Gesprächsmodus ohne Knopf pro Satz. Barge-in stoppt ihn. Nicht an ihn gerichtete Sätze ignoriert er. Brückenphrasen passen zur Situation (Websuche angekündigt). Latenzen gemessen und in der Status-Notiz. Automatisiert belegt mit WAV-Eingaben (inkl. Barge-in und „nicht gemeint“), **echter Mikrofon-Test als Checkliste für den Nutzer** in der Status-Notiz. Release-Build grün, committet und gepusht. Layout-Vertrag 8.1 bleibt unverändert.

---

### Phase 10 – Live-Gespräch wie im Terminal, Jarvis hörbar, Browser macht es wirklich

Nutzer-Feedback nach Phase 9 (2026-11-27, Bilder `docs/review/p10-jarvis-thread-1.webp`, `p10-jarvis-thread-2.webp`):

- Push-to-Talk und der Wellenform-Knopf, der Text ins Eingabefeld diktiert, sind **nicht** gewollt. Er musste den Text danach selbst abschicken.
- Er hat **keine Stimme gehört**. Gewollt ist die deutsche Piper-Stimme wie bei jarvis-on-nod.
- Vorbild ist das Terminal von jarvis-on-nod (`bash <(curl -fsSL https://raw.githubusercontent.com/Paulito12209/jarvis-on-nod/main/scripts/jarvis-stimme.sh)`): Er startet es, Jarvis hört sofort zu, man unterhält sich wie im echten Leben. Das soll hier im Chat passieren, und er sieht live, was Jarvis von ihm hört.
- Aus den Bildern:
  - Antworten zeigen rohes Markdown (`**…**`, `[YouTube](https://…)`) und Emojis.
  - Jarvis sagt, er könne ein Video nicht abspielen oder auf Vollbild stellen. Er kündigt „Ich öffne es jetzt“ an, öffnet youtube.com mehrfach neu und spielt nichts ab.

**A. Live-Modus statt Push-to-Talk.**
- Ein Schalter „Live“ (im Jarvis-Thread-Kopf und im Büro, `⌥⌘J` kurz) öffnet das Mikrofon dauerhaft.
- Ist der Jarvis-Thread offen und die Stimme eingerichtet, startet Live von selbst (Einstellung, Standard an).
- Während er spricht, steht unten im Thread eine **Live-Blase mit dem laufenden Teiltext** (Streaming-Transkript, alle ~300–500 ms aktualisiert). Am Satzende wird sie zur normalen Nutzer-Nachricht und geht **ohne Klick** an Jarvis.
- Kein Absenden, keine Taste pro Satz. Das Eingabefeld bleibt fürs Tippen.
- Der Wellenform-Knopf im Eingabefeld schaltet Live an und aus. Er diktiert nicht mehr ins Feld.
- Push-to-Talk bleibt nur als versteckte Option (fn halten), nicht als Hauptweg.
- Sitzung, „gemeint?“-Entscheidung, Barge-in und Brücken aus Phase 9 bleiben.
- Vorher `jarvis-stimme.sh` und den Ablauf in jarvis-on-nod lesen (Repo klonen, nicht ausführen) und das Verhalten nachbauen: Zuhören, Teiltext, Pausenlänge, Unterbrechen.

**B. Jarvis ist hörbar.**
- Diagnose zuerst, warum im echten Profil nichts zu hören war: Läuft der Sidecar? Startet die Ausgabe? Richtiges Ausgabegerät? Gibt es Fehler im Log?
- Ein Log nach `~/Library/Logs/Xool/voice.log` schreiben, im Büro „Show voice log“.
- Ist Live an, wird **jede** Jarvis-Antwort mit der deutschen Piper-Stimme gesprochen, auch getippte Fragen. Einstellung „Read replies aloud“, Standard an.
- Sprechen ist Satz für Satz. Der gesprochene Text ist ohne Markdown, URLs und Emojis.
- Im Büro ein Knopf „Test voice“, der einen Satz spricht.

**C. Mikrofon-Rechte verlässlich.**
- Die App ist ad-hoc signiert, macOS vergisst die Freigabe nach jedem Build.
- Prüfen, ob der Sidecar als Kindprozess das Mikrofon bekommt.
- Klare Meldung im Büro mit „Open Settings“ und dem Hinweis, dass nach einem neuen Build einmal neu erlaubt werden muss. `build.sh` sagt das beim Kopieren nach /Applications.
- Optional: stabile Signatur mit einem selbst erzeugten lokalen Zertifikat, wenn eins im Schlüsselbund liegt (`XOOL_SIGN_ID`). Sonst ad-hoc wie bisher.

**D. Browser-Steuerung, die es wirklich tut.**
- Agent-Tools:
  - `media_play` / `media_pause`: erstes sichtbares `<video>`/`<audio>`, YouTube-Player;
  - `media_fullscreen`: Vollbild des Videos bzw. Fenster-Vollbild;
  - `click(text|selector)`, falls noch nicht vorhanden.
- Autoplay erlauben, wenn ein Agent die Wiedergabe auslöst (`mediaTypesRequiringUserActionForPlayback` für Agent-Tabs bzw. Wiedergabe per JS mit Nutzer-Geste der App).
- Den bestehenden Tab wiederverwenden statt youtube.com neu zu öffnen.
- Prompt: Jarvis behauptet nie, etwas nicht zu können, was ein Tool kann. Er tut es, statt es anzukündigen. Der Schutz „nur angekündigt“ aus Phase 9 gilt auch im Text-Chat.
- Beleg: „Spiel das erste Video ab und mach Vollbild“ → Video läuft, Vollbild.

**E. Antworten sauber anzeigen.**
- Der Thread rendert Markdown: fett, Listen, Links als klickbarer Titel statt roher URL.
- Kein rohes `**` oder `[..](..)` mehr sichtbar.
- Jarvis' Stil: kurz, keine Emojis, Links nur als Titel.

**Fertig, wenn:**
- Im echten Profil: Jarvis-Thread öffnen → Live läuft → Sprechen erscheint live als Teiltext → Satzende → Antwort ohne Klick → Antwort hörbar mit der Piper-Stimme.
- „Spiel das erste Video ab und mach Vollbild“ funktioniert im Agent-Tab.
- Markdown ist gerendert.
- Automatisiert belegt (WAV als Mikrofon, Ausgangs-WAV aufgenommen, Screenshots `docs/shots/p10-*`).
- Neue Mikrofon-Checkliste in der Status-Notiz.
- Release-Build grün, nach `/Applications` kopiert und gestartet, committet und gepusht.
- Layout-Vertrag 8.1 bleibt (Live-Blase und Schalter nur im Thread und im Büro).

---

### Phase 11 – Gespräch ohne Abbrüche, Thread wie ein Messenger, Bilder und Dateien

Anlass: Test am 2026-12-09 (Voice-Log `~/Library/Logs/Xool/voice.log`, 20:47–20:53). Jarvis bricht beim Sprechen immer wieder ab, ein Gespräch entsteht nicht. Befund aus dem Log:

- **Falsches Barge-in.** Mehrmals `barge_in` (ms_total 400) mitten in Jarvis' Antwort. Danach folgt `speechStart`, aber **kein** `partial` und kein `transcript`: Es hat niemand gesprochen. Wahrscheinlich hat das Mikrofon Jarvis' eigene Stimme aus dem Lautsprecher (Echo) oder ein Geräusch gehört. Die Regel „5 von 12 Blöcken lauter als das Echo“ (`server.py`, `_echo_ok`) reicht nicht.
- **Zu kurze Pause am Satzende.** 0,5 s (`--pause`, `set_mode`). Wer kurz überlegt („Also ich habe … äh …“), wird mitten im Gedanken abgeschnitten.
- **Langsam bis zum ersten Satz.** Adressaten-Prüfung 1830 ms über `gemma4:12b`, obwohl Live in Jarvis' eigenem Thread läuft. Erster Satz nach 7719 ms.
- **Rätselhaft.** Etwa alle 45 s `speaking(true)` mit wachsendem `sound ms` (59695, 108346, 154352 …), aber ohne `say:`-Zeile. Ursache finden: Phrase „Ich bin noch dran“, Thinker oder eine hängende Wiedergabe? Danach beheben.

Referenzbild für den Thread: `docs/review/p11-thread-referenz.webp` (Messenger-Thread aus einer anderen App). Nur das Muster übernehmen, keine Marke, kein Logo, keine Texte.

**A. Barge-in nur bei echten Worten**
- Zweistufig: Erkennt der VAD eine Stimme über Jarvis, wird die Ausgabe zuerst **leiser** (Ducking auf ca. 30 %), nicht gestoppt. Erst wenn innerhalb von ca. 0,7 s ein `partial` mit mindestens zwei Wörtern kommt, das **nicht** zu dem passt, was Jarvis gerade sagt (Textvergleich mit dem laufenden Satz, fuzzy), wird gestoppt und die Generierung abgebrochen. Sonst geht es in voller Lautstärke weiter, ohne Wiederholung und ohne Lücke.
- Rückmeldelaute („mhm“, „ja“, „okay“, „genau“) während Jarvis spricht unterbrechen nicht und werden nicht zur neuen Frage.
- Echtes Echo-Löschen: Prüfen und, wenn machbar, umsetzen, dass das Mikrofon in Swift über `AVAudioEngine` mit `setVoiceProcessingEnabled(true)` (Apple-AEC) aufgenommen und als PCM an den Sidecar gegeben wird, statt `sounddevice` im Sidecar. Wenn das in dieser Phase zu groß ist: begründen, in 8. Offene Punkte lassen und A ohne AEC fertig machen.

**B. Ausreden lassen**
- Pause am Satzende adaptiv: Grundwert 0,9 s. Endet der Teiltext offen (auf „und“, „also“, „äh“, „ähm“, „weil“, „dass“, Komma, ohne Satzzeichen), bis 1,8 s warten. Klar abgeschlossene Frage („…?“): 0,7 s. Wert in Einstellungen › Voice („Wait before answering“: Short / Normal / Long).
- Spricht man innerhalb der Wartezeit weiter, wird der Teiltext fortgesetzt, nicht als zweite Nachricht abgeschickt.

**C. Schneller zum ersten Satz**
- Live in Jarvis' eigenem Thread: keine Adressaten-Prüfung (alles ist an ihn gerichtet). Nur außerhalb (Weckwort, Gesprächsmodus ohne offenen Thread) prüfen, dann mit dem schnellsten lokalen Modell (z. B. `qwen3.5:2b`), Ziel unter 400 ms.
- Sprachmodell für gesprochene Antworten: Standard auf `qwen4:35b-a3b-nvfp4` (MoE, 3B aktiv, multimodal, Tools), falls installiert. Erster Satz messen und im Log ausgeben. Ziel: Brücke unter 300 ms, erster echter Satz unter 2,5 s.

**D. Thread wie ein Messenger** (gilt für alle Agent-Threads, Layout-Vertrag 8.1 wird dafür geändert, vom Nutzer so gewünscht)
- Oben mittig bleibt das **Gesicht des Agents** (AgentAvatar), darunter der Name in einer kleinen Kapsel, wie im Referenzbild. Links oben ein runder Menü-Knopf (Threads/Agents). Kein „Einladen“-Knopf.
- Nachrichten als Blasen: eigene rechts (Akzentfarbe, weiße Schrift), Agent links (dunkelgraue Fläche, großer Radius ca. 22 pt). Aufeinanderfolgende Blasen desselben Absenders mit kleinem Abstand.
- Zeitstempel als zentrierte, gedämpfte Trenner, wenn zwischen Nachrichten mehr als ca. 10 Minuten liegen.
- Fragen des Agents mit Auswahl: Antwort-Chips mit gestricheltem Rand in der Agent-Blase (Klick schickt den Text als eigene Nachricht). Dafür ein kleines Format im Modell-Output (z. B. eine Zeile `[[Ja, beides korrigieren | Nein, später]]`) und Prompt-Hinweis.
- Werkzeug-Schritte und Live-Blase passen sich dem Stil an (dezent, gedämpft, keine Kästen).
- Eingabe als Kapsel unten: links „+“ (Anhänge), Mitte „Message“, rechts Mikrofon/Wellenform (Live). Keine Tab-Leiste.
- Markdown (ChatText aus Phase 10) bleibt in den Blasen.

**E. Bilder und Dateien**
- „+“ öffnet: Foto/Bild, Datei, Bildschirmfoto der aktuellen Seite. Außerdem Drag & Drop in den Thread und Einfügen mit ⌘V.
- Vorschau über der Eingabe (Miniaturen mit ×), nach dem Senden in der eigenen Blase (Bild als Miniatur, Datei als Zeile mit Symbol, Name, Größe; Klick öffnet QuickLook).
- Bilder gehen bei einem Modell mit `vision`-Fähigkeit (Ollama `/api/show` → `capabilities`) als Bild an das Modell (Ollama `images`, Cloud-Anbieter in ihrem Format). Ohne Vision: Hinweis in der Blase und Text per Vision-OCR.
- Dateien: Text/PDF/Code per vorhandenem Ingest (PDFKit, OCR) als Kontext anhängen, mit Längengrenze und Hinweis bei Kürzung. Anhänge werden im Thread gespeichert (Application Support/Xool), nichts verlässt den Mac außer an ein gewähltes Cloud-Modell.
- Im Live-Modus: „Was siehst du auf dem Bild?“ funktioniert mit dem zuletzt angehängten Bild.

**Fertig, wenn:**
- Automatisiert (WAV-Mikrofon, `scripts/voice-e2e.py`, `--echo-gain`): (1) Jarvis spricht eine lange Antwort bei Echo-Stärke 0,3 und 0,6 → **kein** Barge-in, Antwort komplett. (2) Echte Unterbrechung mit Worten → Stopp unter 1 s, das Gesagte wird die nächste Frage. (3) „mhm“ während der Antwort → kein Stopp. (4) Satz mit 1,2 s Denkpause nach „und“ → **eine** Nachricht, nicht zwei. Protokolle in `docs/voice-e2e/p11-*`.
- Das 45-s-Rätsel ist erklärt und behoben (Log-Beleg).
- Latenzen (Brücke, erster Satz) gemessen und in der Status-Notiz.
- Bilder des Threads im neuen Stil (Profil „shots“): Gesicht oben mittig, Blasen, Zeitstempel, Chips, Kapsel-Eingabe, Bild-Anhang mit Antwort von Qwen 4, die den Bildinhalt beschreibt. In `docs/shots/p11-*`.
- XCTest für Pausenlogik, Echo-Textvergleich, Chip-Parser, Anhang-Kodierung.
- Release-Build grün, `docs/PLAN.md` mit „Stand Phase 11“ und Mikrofon-Checkliste, committet und gepusht.

---

### Phase 12 – Jarvis hört sich nicht mehr selbst, Live per Tastenkürzel, Videos auf Zuruf

Anlass: Test am 2026-12-09 mit echtem Mikrofon neben den Lautsprechern (Thread im Bildschirmfoto des Nutzers). Befund:

- **Jarvis hört sich selbst.** Teile dessen, was Jarvis gesagt hat, landeten als Eingabe des Nutzers im Thread. Ursache im Code: Es gibt kein echtes Echo-Löschen, nur ein Lautstärke-Gate (`server.py`, `_echo_ok`), den Wortvergleich beim Barge-in (`dialog.classify_overlap`) und 0,4 s Sperre nach dem Sprechen (`_mic_loop`, `last_voice`). Normale Transkripte nach dem Sprechen werden **nicht** gegen das Gesagte geprüft. Raumhall und Bluetooth-Latenz sind länger als 0,4 s, also rutscht der Schluss von Jarvis' Satz als neue Äußerung durch.
- **„Spiel das erste Video ab“ scheitert.** Auf der YouTube-Ergebnisseite antwortete Jarvis „Ich kann das Video leider nicht direkt abspielen“. `media_play` startet „das erste Video auf der Seite“. Auf einer Ergebnisseite gibt es aber kein laufendes `<video>`, nur Links (und höchstens die Hover-Vorschau). Dazu kommt, dass die gesprochene Antwort vermutlich ohne Werkzeuge lief (Route `wissen`).
- **Live nur per Maus.** Live-Modus geht nur über den Wellenform-Knopf.

Grundsatz Duplex: Ohren, Mund und Kopf laufen schon getrennt (Mikrofon-Thread, Sprech-Thread, Agent und Thinker in der App). Das eigentliche Problem ist nur, dass die Ohren den Mund hören. Mit echtem Echo-Löschen bleiben die Ohren offen, während Jarvis spricht. Dann braucht es kein Abschalten des Mikrofons und keine zweite „Instanz“.

**A. Echtes Echo-Löschen im Sidecar (mit Referenzsignal)**
- Nicht über Apples Voice Processing (geht nur, wenn dieselbe Engine abspielt, siehe 8. Offene Punkte), sondern im Sidecar selbst. Der `Player` weiß genau, was er an die Lautsprecher schickt. Diese Ausgabe als Referenz (auf 16 kHz resampelt, mit Zeitstempeln aus `outputBufferDacTime`/`inputBufferAdcTime` von sounddevice) zusammen mit dem Mikrofon in einen echten AEC geben, also WebRTC AEC3 mit Delay-Schätzung, Rauschunterdrückung und AGC.
- Bibliothek: zuerst `livekit` (`livekit.rtc.AudioProcessingModule(echo_cancellation=True, noise_suppression=True, high_pass_filter=True)`, fertige macOS-arm64-Wheels, Rahmen von 10 ms: `process_reverse_stream` für die Lautsprecher, `process_stream` für das Mikrofon). Falls das nicht installierbar ist oder nicht trägt: eine andere WebRTC-APM-Bindung oder `speexdsp`. Entscheidung und Messung in die Status-Notiz. In `requirements.txt` und `scripts/xool-setup.sh` aufnehmen. Fehlt die Bibliothek, gilt der bisherige Weg (Gate plus Wortvergleich) weiter, mit Log-Zeile.
- Umbau: Mikrofonblöcke (512 Samples) in 10-ms-Rahmen (160) puffern, durch den AEC, dann wieder zu 512 für VAD und Whisper. Die Referenz kommt aus dem Player-Callback in einen Ringpuffer (auch Brücken-Phrasen und geduckte Ausgabe, also nach der Gain-Rampe).
- Mit AEC: Barge-in-Schwelle senken (das Gate misst das bereinigte Signal), Ducken bleibt als zweite Sicherung, die 0,4-s-Sperre wird zur gemessenen Hallzeit (Rest-Echo nach AEC).
- `FakeMic` realistisch machen: Echo mit Verzögerung (60–150 ms) und kurzem Hall (einfaches Faltungs-Impulsmodell), damit der Test nicht trivial linear ist.

**B. Echo-Filter auf Textebene (auch mit AEC)**
- Jedes Transkript, das während Jarvis' Sprechen oder bis 2 s danach **begonnen** hat, wird mit dem verglichen, was Jarvis in den letzten 30 s gesagt hat (`dialog.strip_echo`, neue reine Funktion, unscharf wie `novel_tokens`). Steckt es zu ≥ 70 % als zusammenhängendes Stück in Jarvis' Text und bleiben weniger als 2 eigene Inhaltswörter übrig, wird es verworfen (Log `echo dropped: …`, Ereignis `echo{text}`). Sonst geht nur der eigene Teil weiter, wenn der Echo-Teil am Anfang steht.
- Absichtlich nicht verwerfen: Antworten, die Jarvis' Worte aufgreifen („ja, spiel das erste Video ab“ nach „Soll ich das Video abspielen?“). Deshalb zählt „zusammenhängendes Stück“ und der Zeitbezug, nicht einzelne gleiche Wörter. Tests mit genau solchen Paaren.
- Whisper-Halluzinationen bleiben über `looks_like_hallucination` gefiltert.

**C. Tastenkürzel für Live**
- Globales Kürzel aus zwei Tasten, Standard **⌥J** (J wie Jarvis), funktioniert auch, wenn eine andere App vorn ist. Es schaltet Live in Jarvis' Thread ein und aus (`VoiceBridge.toggleLive`, öffnet den Thread, wenn er zu ist). Gehalten länger als 0,4 s: Push-to-Talk, solange gedrückt.
- `HotKey.swift` kann heute nur eine Taste (feste ID 1, Launcher). Verallgemeinern auf mehrere benannte Kürzel (Launcher, Live), gleiche Signatur, eigene IDs, ein Handler.
- Einstellungen › Voice: „Live shortcut“ mit demselben Aufnahmefeld wie beim Launcher (`LauncherKeyBox`-Muster), Konfliktprüfung mit `HotKey.usedByMacOS` und mit dem Launcher-Kürzel. Eintrag in `SettingsIndex` (Suchwörter: shortcut, hotkey, live, voice, jarvis).
- Tooltip am Wellenform-Knopf nennt das Kürzel („Live (⌥J)“).

**D. Videos auf Zuruf abspielen**
- Neues Werkzeug `media_play_result` (oder `media_play` mit `index`): Auf einer Ergebnis- oder Übersichtsseite (YouTube-Suche, Kanal, Startseite, auch andere Seiten mit Video-Kacheln) das n-te Video (`index`, 1 = erstes, Werbung und Shorts-Regale überspringen) öffnen, dann im selben Tab abspielen und warten, bis es wirklich läuft (`currentTime` steigt). Rückgabe: Titel und ob es läuft.
- Ist schon ein Video-Tab offen und angepinnt, wird dieser benutzt (Tab-Wiederverwendung aus Phase 10). „Das erste Video“ bezieht sich auf die zuletzt gezeigte Ergebnisseite.
- Ausweichweg über die Tastatur, wie vom Nutzer gewünscht: neues Werkzeug `browser_key` (Tab, Shift-Tab, Enter, Leertaste, Pfeile, `k`/`f` für YouTube) im fixierten bzw. aktiven Tab. Auf einer Ergebnisseite setzt es den Fokus vor das erste Video, sodass Tab bei den Videos anfängt (erst Fokus auf den ersten Ergebnis-Link, dann Tab/Enter). So kommt auch der Nutzer selbst mit Tab sofort zu den Videos.
- Werkzeug-Pflicht: Wörter wie „abspielen“, „spiel“, „starte“, „play“, „Video“, „Pause“, „Vollbild“ im Live-Modus erzwingen die Werkzeug-Route (Sidecar `urteil.py`: `browser`; App: `needsTools`), auch wenn das kleine Modell `wissen` sagt. Die Sperre gegen „kann ich nicht“ (`AgentRuntime`) greift auch im Sprachweg (`VoiceBridge`).

**E. Kleines lokales Entscheidungsmodell im Hintergrund**
- Die Rolle gibt es schon (`DecisionModel`, nimmt sonst das kleinste Ollama-Modell). Neu: ein ausdrücklich **sehr kleines** Modell als Standard empfehlen und in der Einrichtung anbieten (z. B. Qwen ≤ 1 B oder Gemma ≤ 1 B in Ollama, lokal heruntergeladen, < 1 GB). Welches genau, misst die Session (Ziel: Entscheidung < 150 ms warm, JSON zuverlässig auf 30 deutschen Beispielsätzen). Das Modell bleibt geladen (`keep_alive`), wird beim Live-Start angewärmt.
- Erweitern: Die Entscheidung liefert zusätzlich `route` (`wissen`/`web`/`browser`/`brain`/`media`) und ob die Äußerung an Jarvis gerichtet ist. Damit ersetzt sie im Live-Modus die langsameren Prüfungen. `useful` darf im Live-Modus immer wahr sein. Weiterhin gilt: Fehler, Zeitüberschreitung (Live: 400 ms) oder kein Modell heißt Standardroute, nie eine Sperre.
- Modelle › Rollen: „Decision“ zeigt das empfohlene kleine Modell mit „Download“, wenn es fehlt (vorhandener Ollama-Pull-Weg).

**Fertig, wenn:**
- Automatisiert (`scripts/voice-e2e.py --p12`, WAV-Mikrofon, Echo mit Verzögerung und Hall bei 0,3 / 0,6 / 0,9): (1) lange Antwort: kein Barge-in, **kein** Transkript aus Jarvis' Stimme im Thread. (2) Echte Unterbrechung: Stopp unter 1 s auch bei 0,6, erstes Wort bleibt erhalten. (3) „mhm“ stoppt nicht. (4) Antwort, die Jarvis' Worte aufgreift, wird **nicht** verworfen. Messung: Restecho in dB mit und ohne AEC. Protokolle `docs/voice-e2e/p12-*`.
- Python-Tests für `strip_echo` und das Rahmen-Puffern, XCTest für mehrere Hotkeys, Kürzel-Konflikt, Medien-Werkzeug-Route, `DecisionModel.parse` mit `route`.
- In der echten App: YouTube-Suche „Ich bin Fabian“, dann gesprochen „Spiel das erste Video ab“: Das Video läuft (Bildschirmfoto `docs/shots/p12-video-plays.png` mit laufender Zeit, Log mit `media_play_result`). Tab nach `browser_key` landet auf dem ersten Video.
- ⌥J schaltet Live aus einer anderen App heraus an und aus (Log-Beleg), Einstellung sichtbar (`docs/shots/p12-settings-shortcut.png`).
- Entscheidungsmodell: Name, Größe, gemessene Latenz und Trefferquote in der Status-Notiz.
- Release-Build grün, „Stand Phase 12“ mit Mikrofon-Checkliste (Lautsprecher laut, Jarvis spricht lange, nichts davon landet im Thread), committet und gepusht.

## 7. Qualitätsboden (gilt für jede Phase)

- Kontrast ≥ 4.5:1 für Text, Fokusring immer sichtbar, alle Icon-Knöpfe mit Accessibility-Label.
- `reduce motion` und `increase contrast` respektiert.
- Keine Emojis als Icons, nur SF Symbols bzw. eigene SVG-Avatare.
- Fehlertexte sagen, was passiert ist und was man tun kann („Ollama läuft nicht. Ollama starten“), Leerzustände laden zum Handeln ein.
- Nichts verlässt den Mac außer Seiten, die man öffnet, Suchanfragen von `web_search` und Anfragen an einen Cloud-Anbieter, für den man selbst einen Key hinterlegt hat.

## 8. Offene Punkte

- Name/Bundle-ID final (`com.xool.os`?) und Signier-Team.
- Ob Search-Sync (iCloud) später mit eigenem Container zurückkommt.
- Lizenz der Voice-Modelle (Piper-Stimmen) für die Weitergabe im Bundle prüfen. Piper selbst ist GPL-3.0 (siehe `THIRD_PARTY_NOTICES.md`), das Weckwort-Modell `hey_jarvis` nur nichtkommerziell.
- Echtes Echo-Löschen (Voice Processing) für den Gesprächsmodus mit Lautsprechern (Stand Phase 9). In Phase 11 geprüft und bewusst nicht umgesetzt: Apples AEC (`AVAudioEngine`, `setVoiceProcessingEnabled(true)`) löscht nur, was **dieselbe** Engine abspielt. Jarvis' Stimme spielt aber der Python-Sidecar über `sounddevice` ab. Nur das Mikrofon nach Swift zu holen, brächte also nichts. Es müssten Aufnahme **und** Wiedergabe nach Swift (PCM-Kanal neben dem JSON-Protokoll in beide Richtungen, Resampling 16/22,05 kHz, Barge-in-Rampe und Aufnahme für die Tests neu). Das ist eine eigene Phase. Bis dahin: zweistufiges Barge-in (Phase 11 A). Phase 12 A löst es stattdessen im Sidecar mit einem eigenen adaptiven Filter (numpy, WebRTC über livekit optional und ungetestet) und der Player-Ausgabe als Referenz, siehe Stand Phase 12. Folge: Bei starkem Echo (0,6) stoppt eine echte Unterbrechung erst nach 1–2,5 s statt unter 1 s, mit Kopfhörern oder leisem Lautsprecher (≤ 0,3) unter 1 s.
- Das XCTest-Target kompiliert als Ganzes nicht: fünf Testdateien aus der Search-Zeit (`PairSeparateTests`, `PeekReloadTests`, `NotificationTabTests`, `PDFExportTests`, `PageSaveTests`, vielleicht weitere) benutzen noch `Search.Tab` und Ähnliches (Stand Phase 0: „XCTest needs Xcode, not run here“). Phase-11-Tests laufen deshalb in einem Paket nur mit ihrer Datei. Aufräumen (`XoolOS.Tab`) ist eine eigene Aufgabe.

---

## Stand Phase 3 (2026-11-26)

Umgesetzt: `AgentRuntime` (Tool-Loop, Streaming, Stop), Tool-Calls im OpenAI-Format (Ollama, LM Studio, OpenAI, OpenRouter) und als Anthropic `tool_use`; Browser-Tools intern über `AgentControl` (`AgentControl.call`, kein Socket); `web_search` (DuckDuckGo-HTML oder `XOOL_SEARXNG`); Skills (`~/Library/Application Support/Xool/skills/<name>/SKILL.md`, `/` im Thread); Schritt-Protokoll mit Sprung zum Tab; Ring und Sidebar-Abschnitt „Agents“; Domain-Erlaubnis pro Agent (`AgentDomainTrust`); Pill-Zustände. Belege: `docs/shots/p3-*.png` (echter Lauf gegen Ollama).

Nicht getestet: Anthropic-/OpenAI-Tools ohne echten Key, LM Studio, Gemini (läuft als Chat ohne Tools), XCTest. Offen: farbiger Zeiger auf der Webseite, Tool-Calls für Gemini.

---

## Stand Phase 4 (2026-11-26)

Umgesetzt: `scripts/xool-setup.sh` (aus `jarvis-mac.sh`; `--check`, `--model`, `--yes`, `--no-voice`; kein Admin-Passwort, löscht nichts); Knopf „Set up local AI“ in Einstellungen › Modelle (`LocalSetup`: Schritte, Download-Balken, Fehler mit „Next:“); Voice-Sidecar `Resources/voice/xool_voice` (VAD, Whisper/mlx, Piper, Brückenphrasen; JSON-Zeilen über stdin/stdout statt WebSocket) mit `VoiceBridge` (Sprache → aktiver Agent-Thread über `ChatRuntime`/`AgentRuntime`, Antwort satzweise gesprochen, Barge-in, Brückenphrase nur ohne ersten Satz, Thinker in Pausen mit Notizen und „Übrigens“ im Freisprech-Modus); Push-to-Talk `fn` oder `⌥Leertaste`, Mikrofon-Knopf im Thread (Rechtsklick: Freisprechen), Pill „listening“, Avatar blinzelt beim Verstehen; Mikrofon-Anfrage über `AVCaptureDevice`; Fallback `NativeEngine` (SFSpeechRecognizer + AVSpeechSynthesizer, nur Push-to-Talk).

Geprüft (ohne echtes Mikrofon): `--check`; Sidecar-Installation per `uv` in frischer venv; Piper → WAV → Whisper (Rundlauf); Server mit `--null-audio` (Bridge, Sprechen, Stop, WAV als Eingabe); ganze Kette mit WAV als Eingabe im echten Lauf (`XOOL_UI=voicewav:…`): Whisper → Thread → Agent öffnet `example.com` im Agent-Tab, liest, antwortet auf Deutsch → Sätze beim Sidecar; Stimme per `voiceinterrupt` zum Schweigen gebracht.

Nicht geprüft: echtes Mikrofon und Lautsprecher (fn halten, Barge-in per Stimme, Echo), die Mikrofon-/Spracherkennungs-Abfragen von macOS, Input-Monitoring für `fn` bei anderer App im Vordergrund, `NativeEngine`, das Skript als frischer Lauf mit Installation von Ollama und Modell-Download (der Lauf auf dieser Maschine wurde nicht freigegeben; nur `--check`, die Stimm-Installation und die Schritte einzeln), Screenshots (Fenster war nicht abgreifbar), XCTest. Piper hat auf macOS Mühe mit langen Pfaden zu `espeak-ng-data` (über ~160 Zeichen): `tts.py` legt dann einen kurzen Symlink an.

Offen: Englisch spricht Piper mit der deutschen Stimme (Sprachwahl pro Satz nur im nativen Weg); Phase B (alles in Swift); Lizenz der Piper-Stimmen für die Weitergabe im Bundle.


---

## Stand Phase 5 (2026-11-26)

Umgesetzt: `Xool/Brain/` — `BrainDB` (System-SQLite3, FTS5, Vektoren als BLOB), `BrainStore` (Daten unter `Xool/Brain`: `files/<id>/<Original>`, `thumbs/`, `brain.sqlite`; Typen Notiz, Datei, gespeicherte Seite, Lesezeichen, Skill — Lesezeichen und Skills werden aus Search-Bookmarks bzw. `Xool/skills` gelistet, nicht kopiert), `Ingest` (Text/Code, PDF über PDFKit mit OCR für Scans, Bilder über Vision, docx/xlsx/pptx/odt aus dem XML, rtf/doc über NSAttributedString, sonst QuickLook-Vorschau + OCR; Vorschaubilder per QuickLookThumbnailing; alles im Hintergrund), `BrainEmbedder` (Rolle „Embeddings“, Ollama `/api/embed`, Standard `nomic-embed-text`; fehlt das Modell: Hinweis + Download-Knopf über `OllamaCatalog`), kombinierte Suche (FTS5 + Cosinus in Swift, Rangfusion). Brain-Ansicht (Sidebar-Eintrag „Brain“, ⌥⌘B; Typ-Filter, Suche, Vorschau, Drag & Drop auf Ansicht und Sidebar-Eintrag, Leerzustand, neue Notiz, Bearbeiten). „Save Page to Brain“ (Rechtsklick auf der Seite, Menü Ansicht, ⌥⇧⌘S, ⌘K-Befehlsleiste). Agent-Tools `brain_search`, `brain_read`, `brain_save` (Unterstriche statt Punkte, wie die anderen Tools); `@` im Thread-Eingabefeld erwähnt Einträge; Antworten zitieren als Link `xool-brain://<id>`, der den Eintrag im Brain öffnet; Schritte im Protokoll springen dorthin; ⌘K zeigt Brain-Treffer (Volltext). Belege: `docs/shots/p5-*.png`, `scripts/snap-state.sh` (Fenster zeichnet sich selbst, geht auch bei gesperrtem Bildschirm).

Geprüft (echter Lauf, Debug- und Release-Build): Markdown, PDF, PNG (OCR) und docx hineingezogen → Volltext in 0 ms, Bedeutungssuche mit `nomic-embed-text` in ca. 10 ms, Treffer zeigen Vorschau und Text; Agent (qwen3.5:27b) ruft `brain_search` und `brain_read` und zitiert die Notiz mit Link. Erste OCR nach App-Start braucht ca. 30 s (ANE-Kompilierung), danach schnell; Text ist sofort suchbar.

Nicht geprüft / bekannt: XCTest; Drag & Drop mit der Maus (nur per Startverb `brainadd` und Code-Pfad `onDrop`); Download-Knopf: Fehler „lädt kurz und springt zurück“ behoben (Status wurde nach dem Pull nicht neu gelesen), aber nicht mit frischem Download wiederholt (Modell war schon da); Speichern einer Webseite und Rechtsklick-Eintrag nur gebaut, nicht per Klick getestet; ⌘K-Treffer nicht im Bild geprüft; Lesezeichen-Sync und Skill-Einträge nicht im Bild. Qualität der Bedeutungssuche: `nomic-embed-text` trennt deutsche Kurztexte schwach (Kosinus 0.5–0.7 für alles); ein mehrsprachiges Modell (z. B. `bge-m3`) in Einstellungen › Modelle › Embeddings ist besser — Wechsel verwirft und erneuert die Vektoren. Spracheingabe liest Markdown-Links als Text vor.

Referenzbilder zu Phase 6: `docs/review/p6-*.png|jpg` (annotierter Screenshot, Sidebar-Fuß, Agents-Panel, Neuer-Tab-Referenz).


---

## Stand Phase 6 (2026-11-26)

Umgesetzt (A–G, Layout-Vertrag 6.1 eingehalten): **A** Zurück/Vor/Neu laden, „+ New tab“ und alle Sidebar-Knöpfe in `text-muted` (Hover `text` auf `raised`, deaktiviert 45 %). **B** Keine Fensterleiste mehr; die Sidebar läuft bis unten. Unter der Seite nur `+`, Agent-Pills, Agents-Knopf, rechtsbündig (Knopf bündig mit dem Seitenrand, erster Agent daneben, weitere nach links); die Seite lässt dafür 40 pt (`AgentDock.height`, `ContentView.dockRoom`). Modell-Chip ist im Eingabefeld und im Thread-Kopf. **C** Sidebar-Abschnitt „Agents“ entfernt (Dateien gelöscht); Agents-Knopf öffnet das Panel rechts neben der Seite (schiebt sie, Esc/Knopf schließt, keine Profilzeile, aktiver Agent auf `raised`). **D** Eingabefeld 52 pt, Radius 12, `surface` + 1 px `line`, kein Schatten/Atem; rechts Modell-Chip und Diktat-Knopf (`waveform`) über `VoiceBridge.toggleDictation` (Klick start/Klick fertig/Esc verwirft; Text landet im Feld); im Thread-Feld dasselbe (Rechtsklick: freisprechen). **E** `NewTabScene` (nur Core-Animation-Ebenen): Xool-Zeichen, 16 Streifen, flache Metallwelle, Hell-Variante; pausiert bei verdecktem Fenster/inaktiver App/Mini/Hide, Standbild bei Reduce Motion oder Schalter aus (Einstellungen › Erscheinungsbild › „Moving background on a new tab“). **F** Gruppe „Resources“: Brain (nur Schriftliches), Bookmarks (Popover wie bisher), Media (Rasteransicht, Typfilter Bilder/Video/Audio, Vorschau rechts); gleicher `BrainStore`, `BrainItem.mediaType` per UTType. **G** Fußzeile `⚙ Settings` links, rechts Tastatur und Hell/Dunkel (Rechtsklick „Like the Mac“); Tastenkürzel-Popover in der Sidebar über dem Fuß, Kürzel aus `ShortcutStore`/Commands (Navigation, Tabs, Agents, Brain, Voice).

Entscheidungen (ruhigere Variante gewählt): UI-Texte bleiben englisch wie die App (Resources, Bookmarks, Media, Settings, Keyboard shortcuts). Brain/Media/Tabs-Ansichten liegen jetzt genau auf der Seitenkarte (`XoolUI.page`, `PageFrame`) statt über dem ganzen Fenster; Sidebar und Agent-Zeile bleiben bedienbar. Das Agents-Panel schließt Brain/Media nicht mehr. Schalter aus = Standbild (nicht leer). Die Option „Türen oben“ und die alten Fuß-Türen (Erweiterungen, Spaces, Profil) sind in der Spalte mit Titeln nicht mehr sichtbar, nur der Download-Knopf erscheint im Fuß, solange geladen wird; Icon-Spalte (nur Symbole) unverändert. Platzhalter im Feld jetzt `text-muted` (vorher 2,5:1).

Belege: `docs/shots/p6-*.png` (Neuer Tab, Thread, Agents-Panel, Tastenkürzel, Medien je hell und dunkel, Brain ohne Medien, Einstellungen-Schalter). Kontraste gemessen (WCAG, Token gegen Hintergrund): `text-muted` auf `canvas` 4,70:1 hell / 6,07:1 dunkel, auf `surface` 5,04 / 5,68, auf `raised` 4,46 / 5,21 (dort wird beim Hover `text` 15,1 / 13,5 gezeigt); `text` auf `canvas` 15,9 / 15,7; deaktiviert (45 %) 1,8 / 2,1 laut Plan; Icons ≥ 3:1 erfüllt. Szene: Prozess 0,0–0,1 % CPU im Dauerlauf (Release, `XOOL_SCENE=force`), WindowServer +≈0,3 %; ohne Aktivierung 0 %.

Nicht geprüft: Klick-Bedienung mit Maus (Bildschirm war schlafend/gesperrt, nur Selbst-Schnappschüsse): Hell/Dunkel-Umschalter, Diktat mit echtem Mikrofon, Esc im Panel/Popover, Bookmarks-Popover aus der Sidebar, Drag & Drop in Media; Pause/`reduce motion` der Szene nur über Code-Pfad und Log, nicht live im Bild; Video/Audio in Media (nur Bilder getestet); Sidebar rechts (`sidePosition == .right`): Agent-Zeile bleibt rechts unter der Seite, aber die Karte reserviert dort die Spalte rechts — nicht angesehen; mehrere Fenster teilen `XoolUI.page` (zuletzt geändertes Fenster gewinnt); XCTest. Offen: AddressLine (optionale Zeile in der Sidebar) hat weiter ihr altes Feld ohne Chip/Diktat; Logo ist von Hand als Pfad nachgezeichnet, kein Original-Vektor; Erweiterungs-Puzzle nur noch über das Menü erreichbar.


---

## Stand Phase 7 (2026-11-26)

Umgesetzt: **`web/canvas`** (TypeScript, esbuild; TipTap 3 mit eigenem `/`-Menü: Text, Überschrift 1–3, Listen, Todo, Zitat, Code, Trenner, Bild, Tabelle, Brain-Verweis mit Suche, „Ask agent“; Flächen-Engine in HTML/SVG: Frames, Rechteck, Ellipse, Linie, Pfeil, Text-Elemente = Block-Dokumente, Bilder per Drag & Drop/Einfügen/Auswahl, Verbinder, Zoom/Pan (Pinch, ⌘±, ⇧1), Auswahl/Marquee, Verschieben (Frames nehmen ihre Inhalte mit), Größe ändern, ⌘D, Reihenfolge, Pfeiltasten, Rückgängig/Wiederholen). **Bundle ist eingecheckt** (`Resources/canvas`, ~500 kB), `./build.sh` kopiert es und braucht kein Node; neu erzeugen mit `web/canvas/build.sh` (Node 20+, `package-lock.json` pinnt alles; Lizenzen in `THIRD_PARTY_NOTICES.md`). **Host** `Xool/Canvas/`: eigener WKWebView pro Dokument mit Schema `xool-canvas://` (Bundle und Bilder; CSP ohne Netz, Links öffnen als Browser-Tab), Brücke `xool` (ready/save/asset/title/ask/brainSearch/openBrain/openURL), Design-Tokens aus `Theme.NS` als CSS-Variablen, Hell/Dunkel live per KVO. **Speichern**: BrainStore-Typ „Canvas“ (`Brain/files/<id>/canvas.json`, Bilder in `assets/`), Text (Titel, Frame-Namen, Blöcke) in FTS5 und Embeddings; Autosave 0,5 s, Flush beim Verlassen. **Einstieg im Layout-Vertrag**: Canvas ist eine `InternalPage` (Tab pro Dokument, Neustart stellt ihn wieder her), Brain-Eintrag „Open“, ⌘K-Treffer, ⌘K „New Canvas“ und Datei › New Canvas; keine neue Struktur. **Agent-Tools** `canvas_create`, `canvas_add_frame` (optional mit Markdown-Blöcken), `canvas_add_block`, `canvas_read` (Unterstriche wie die anderen Tools); Änderungen gehen auch in eine offene Seite (Undo bleibt). „Ask agent“ öffnet einen neuen Thread mit Kontext (Canvas-Id, Blocktext) und stellt die Frage.

Geprüft (echter Lauf, Debug-Build, Profil „shots“): Agent-Pfad (`canvasagent`: Frame mit Überschrift, To-dos, Zitat, Code, Tabelle) → Seite zeigt es; Skript erzeugt Frame, Text-Block und Bild, speichert; nach App-Neustart per `canvasopen` wieder da (Bild lädt, 120 px), Text steht in der Brain-Datenbank. `/`-Menü, Frame-/Text-Werkzeug, Todo-Umwandlung per echter Tipp-Eingabe im eingebauten Browser (Seite ohne App). Screenshots `docs/shots/p7-canvas-{light,dark}.png`; `p7-newtab-*` sind **bytegleich** zu `p6-newtab-*` (Sidebar, Agent-Zeile, Eingabefeld unverändert, `cmp`).

Nicht geprüft / bekannt: Maus-Bedienung in der App (Bildschirm gesperrt; Interaktion nur im eingebauten Browser und per Skript); Bild-Drop aus dem Finder in den WKWebView; Verbinder, Größen-Griffe und Marquee nur Code-Pfad; „Ask agent“ und Brain-Verweis-Suche nur gebaut, nicht ausgelöst; Agent-Tools nicht mit einem echten Modell-Lauf, nur über dieselben Funktionen; Brain-Liste mit Canvas-Eintrag nicht im Bild (Selbst-Schnappschuss legt den WebView über Overlays); ob das Brain-/Media-Overlay über der Canvas-Seite liegt (NSView über SwiftUI) nicht gesehen; ⌘Z im Canvas hängt am Menü-/Responder-Verhalten des WKWebView (Taste kommt als keydown an, wenn das Menü sie nicht schluckt); XCTest. Offen: Farben/Füllung der Formen, Gruppieren, Ausrichten/Raster-Einrasten, Ebenen-Liste, Export als Bild/PDF, Mehrfach-Größenänderung, Textformat-Leiste (Fett/Kursiv nur per Tastenkürzel von TipTap), Canvas-Vorschaubild im Brain.


---

## Stand Phase 8 (2026-11-26)

Umgesetzt (A–G, Layout-Vertrag 8.1 eingehalten): **A** `XoolMark.swift`: vier abgerundete Dreiecke (Pfad per CGPath-Boolesche Operationen aus Platte ∩ Dreieck, Ecken durch Erosion/Aufweitung gerundet), mattes Silber, feiner Lichtsaum innen am Rand; dahinter nur im X sichtbar ein Liquid-Glass-Verlauf (radiale Deckkraft 100 % Mitte → 0 % Ausgänge, Konus-Welle dreht in 18 s = 0,055 Hz, Atmen ≈ 0,16 Hz, Anschwellen ≈ 0,11 Hz), Hell- und Dunkel-Variante, Standbild bei Reduce Motion oder verdecktem Fenster. Ersetzt das „Λ“ im Neuen Tab (Warp-Streifen bleiben), im App-Icon (`Icon/icon.swift`, gleiche Geometrie; auch das Icon-Composer-Dokument), im Jarvis-Avatar, in Einstellungen › About und in der Menüleiste (Template-Bild der Dreiecke). **B** „Sources“, Titel 11 pt / 550 / `text-muted` 70 %, 20 pt zur Settings-Zeile. **C** `Agent.main`/`assistantIDs`: Jarvis (Jarvis-Silber, animiertes Zeichen, nicht löschbar, umbenennbar) wird beim Start angelegt, drei Assistenten frei wählbar (Rechtsklick „Make assistant of Jarvis“ / „Remove from assistants“, Standard die ersten drei), Tool `delegate(agent, task)` nur für Jarvis (neuer Thread beim Ziel-Agent, wartet auf dessen Antwort, Schritt im Protokoll öffnet den Thread); Agents-Panel: Jarvis-Büro in eigenem `raised`-Container (großes Zeichen, Name, letzte Zeile, Diktat + Eingabe), drei Assistenten, Liste weiterer Agents, keine Profilzeile. **D** Zeile unter der Karte: `+` · Mehr-Chip (Popover mit weiteren Agents) · Assistenten 3–1 · Jarvis · Agents, bündig mit der Kartenkante; ⌥1–⌥9 = Jarvis, Assistenten, übrige. **E** `PanelShell.swift`: Seite und rechtes Panel (Agents, Thread-Seitenleiste) in einer Karte, ohne Trennlinie: Kartenboden (`surface`) hinter beiden, `CardJoin` füllt die Kerben an den runden Ecken der Seitenkarte, das Panel steht fest an der rechten Kartenkante und wird von der weichenden Seite freigelegt. **F** Flug: Jarvis und die Assistenten fliegen als Avatare aus der Zeile an ihre Plätze (320 ms, ease-out, 30 ms Staffel), Karte wächst gleichzeitig; Schließen rückwärts; Reduce Motion = Überblenden. Solange das Panel offen ist, sind diese Pills im Panel, nicht in der Zeile (Zeile: `+`, Mehr-Chip, Agents). **G** `⌘T`: Brain/Media/Tabs-Ansicht liegen über der Seitenkarte, ein Tab dahinter sah aus wie „tut nichts“, jetzt schließt `launch()` diese Ansichten; mit einem leeren Tab vorne bleibt es beim Wiederverwenden (Fokus im Feld), sonst neuer Tab. Globales Kürzel `⌥⌘J` (`VoiceHotKey` in `HotKey.swift`, Carbon, drückt/loslassen, einstellbar in Einstellungen › Models › Voice, aus mit ⌫): halten = Push-to-Talk, kurz = Zuhören bis zum nächsten Druck. Menüleisten-Symbol (NSStatusItem, pulsiert beim Zuhören; Rechtsklick: Zuhören, letzte Threads, Xool öffnen, Kürzel aus/an; Schalter in den Einstellungen). App Intent „Talk to Jarvis“ (`JarvisIntent.swift`) samt App-Shortcut-Phrasen; `build.sh` erzeugt `Metadata.appintents` mit `appintentsmetadataprocessor` aus den vom Build geschriebenen `*.swiftconstvalues`. ⌥-Klick auf Jarvis' Pill startet das Zuhören.

Geprüft (echter Lauf, Debug- und Release-Build): Screenshots hell und dunkel (`docs/shots/p8-newtab-*`, `p8-agents-*`, `p8-thread-sidebar-*`; Mehr-Chip `p8-more-popover-dark.png` und Menüleisten-Menü `p8-menubar-menu.png` nur dunkel, das Menüleisten-Symbol ist ein Template-Bild und folgt dem System, das ich nicht umgeschaltet habe), Bildfolge der Panel-Animation aus dem echten Fenster mit 8-fach verlangsamtem Flug (`p8-flight-open.png`/`p8-flight-close.png` als Bogen, Einzelbilder `p8-flight-open-NN.png`; `scripts/shoot-seq.sh`, `XOOL_FLIGHT_SLOW`; die Bilder zeigen den Flug verlangsamt, in echter Geschwindigkeit dauert er 320 ms und wurde nicht mit einer Aufnahme belegt). `⌘T` über den Menüpfad (`XOOL_UI=keyevent`). Globales Kürzel: ein echtes `⌥⌘J` (per CGEvent) bei Finder im Vordergrund erreicht `VoiceBridge.jarvisKey` und startet das Zuhören bei Jarvis (Log `XOOL_VOICE_LOG`). Menüleiste: echter Mausklick auf das Symbol startet das Zuhören bei Jarvis. Zuhören mit WAV: `jarvisfeed:<wav>` → Whisper → Jarvis-Thread → Antwort. `Metadata.appintents` im Bundle, Eintrag `TalkToJarvisIntent` und die drei Phrasen darin geprüft.

Nicht geprüft / bekannt: Die Kurzbefehle-App selbst (ob die Aktion dort in der Liste steht, brauchte Klicks in einer fremden App; die Metadaten sind erzeugt und gültig, die Registrierung beim System nicht gesehen); echtes Mikrofon und Lautsprecher bei Taste/Symbol (die Mikrofon-Erlaubnis und der Rundlauf mit gesprochener Stimme); Halten ≥ 0,4 s als Push-to-Talk und das „kurz drücken, bis zum nächsten Druck“ nur im Code und im Log, nicht mit Stimme; Verhalten der Taste, wenn eine andere App ⌥⌘J belegt (Meldung in den Einstellungen, nicht ausgelöst); Jarvis delegiert mit einem echten Modell (nur der Code-Pfad und die Tool-Beschreibung, kein Lauf); Seitenleiste rechts (`sidePosition == .right`) mit offenem Panel; mehrere Fenster teilen `PanelFlight`/`XoolUI` (zuletzt geändertes gewinnt); XCTest. Entscheidungen: Der Flug lässt die Pills im Panel „wohnen“ (Zeile ohne Jarvis/Assistenten, solange es offen ist). Kerbenfüllung statt eckiger Seitenkarte, damit die Webseite ihre Rundung behält. Das alte `Logomark` (Search) steht noch in `Design.swift`, ungenutzt.


---

## Stand Phase 9 (2026-11-26)

**Befund bestätigt.** Im echten Profil fehlte `~/Library/Application Support/Xool/voice`. Das „Diktat“ im Jarvis-Büro war ein Text-Diktat in ein Eingabefeld (also eine getippte Nachricht), und Jarvis' Prompt kannte weder Ohren noch Stimme. Jetzt: Stimme per `scripts/xool-setup.sh --only-voice` im echten Profil installiert (1,4 GB venv, Piper `de_DE-thorsten-high`, Whisper-Cache, 323 vertonte Phrasen unter `voice/cache/bridges`). Der Büro-Knopf ist ein Gesprächsknopf, kein Text-Diktat mehr.

Umgesetzt (A–F, Layout-Vertrag 8.1 unverändert; UI-Texte englisch wie die App):

- **A Einsatzbereit.** `VoiceOffice.swift`: Statuszeile im Büro (Ready / Listening / Thinking / Speaking / Installing / Waking up / Voice not set up) und Karte „Set up the voice (about 3 GB)“ mit Fortschritt, Stop und „Try again“ (`xool-setup.sh --only-voice`; das Skript holt jetzt auch Whisper und macht die 323 Phrasen: `python -m xool_voice --prepare`). Nach der Einrichtung startet der Sidecar sofort. Er startet auch mit der App (`VoiceBridge.install → autostart`), lädt Ohren und Phrasen vor und bleibt warm; bei Absturz bis zu drei Neustarts in fünf Minuten; die Ollama-Modelle werden warm gehalten (`keep_alive 60m`). Menüleiste: Statuszeile und „Set up the voice…“. Native Kette: ohne Sidecar `NativeEngine` (SFSpeechRecognizer + `AVSpeechSynthesizer` mit der besten installierten deutschen Stimme, Premium vor Enhanced) und Sofort-Urteil (`QuickJudge.swift`). Scheitert eine Antwort, wird eine Entschuldigung gesprochen, nie Stille. Nur ein vom Nutzer gestoppter Lauf bleibt still.
- **B Sprach-Prompt.** Jarvis' System-Prompt sagt jetzt immer, dass er hört und spricht und was installiert ist (`VoiceBridge.abilities`). Sprach-Turns bekommen `spokenStyle`: Sprachassistent, kurze natürliche Sätze, kein Markdown, keine Listen, keine Links, sprechbare Zahlen, Datum und Uhrzeit, „Werkzeuge sofort aufrufen, nie nur ankündigen“. `clean_for_speech` spricht Zahlen und Einheiten („3 Komma 5 Grad Celsius“, „12 Euro“, „beziehungsweise“). Satz für Satz, während das Modell schreibt (`SpeechChunker`, unverändert). Schutz im `AgentRuntime`: kündigt ein Modell nur an („Ich suche jetzt …“) und ruft nichts auf, obwohl das Urteil Werkzeuge verlangte, wird es einmal angestoßen.
- **C Duplex.** Gesprächsmodus (Wellenform im Büro, `⌥⌘J` kurz, Menüleisten-Symbol, Einstellungen › Models › Voice › Conversation): Das Mikrofon bleibt offen, Silero-VAD, Pause einstellbar (0,35 / 0,5 / 0,8 s, Standard 0,5). Halten von `⌥⌘J` oder `fn` bleibt Push-to-Talk. **Frühes Verstehen:** Whisper startet schon in den ersten 220 ms der Pause. Bleibt die Pause bestehen, steht der Text 0–1 ms nach dem Satzende da, sonst wird er verworfen. **Barge-in:** 5 von 12 Blöcken (0,4 s) klar lauter als das eigene Echo → Wiedergabe sofort stumm, Generierung abgebrochen, das Gesagte wird als nächster Satz verstanden. **Echo-Unterdrückung im Sidecar:** Er führt den Pegel der eigenen Ausgabe mit, lernt in den ersten 0,45 s jeder Sprechphase, wie viel davon das Mikrofon hört (Lautsprecher oder Kopfhörer), und verlangt danach eine Stimme deutlich über diesem Echo. Das ist ein Tor, kein echtes Echo-Löschen. `AVAudioEngine` Voice Processing ist **nicht** eingebaut (siehe unten). Vorausdenken (Thinker, „Übrigens …“) ist unverändert aus Phase 4 und läuft in den Pausen des Gesprächsmodus.
- **D Gemeint?** Sitzung (Standard 20 s; 10, 20 oder 40 s in den Einstellungen). Sie öffnet mit dem Start des Gesprächs, mit „Jarvis …“ (Name unscharf erkannt: Jarvis, Jarwis, Travis …), mit „Hey Jarvis“ und nach jeder Antwort. „Tschüss“ schließt sie. Ohne Taste und ohne Namen entscheidet das schnelle lokale Modell (`DecisionModel.addressed`, bevorzugt `gemma4:12b`, sonst das kleinste installierte; JSON `to_assistant`, mit Beispielen im Prompt), in der Sitzung und außerhalb. Ohne Modell gilt: in der Sitzung ja, sonst nein. Nicht gemeint → nichts gesagt, nichts im Thread (Log „ignored“). **Weckwort** „Hey Jarvis“ (openWakeWord, lokal, Standard aus, Schalter in den Einstellungen; das Modell wird beim Einrichten mitgeladen).
- **E Brücken und Sofort-Urteil.** `phrasen.py`: **323 Phrasen in 21 Situationen** (Frage, Befehl, Erzählung, Gefühl, Freude, Meinung, **Websuche (30), Browser (25), Brain (20)**, Delegieren, Rechnen, Erklären, Lob, Überraschung, Rückfrage, Entschuldigung, Abschied, Hallo, Warten, Unklar, Danke). Alle werden beim ersten Start vertont und als `.npy` gecacht (Start danach: 323 aus dem Cache). Keine Wiederholung: nicht in den letzten 60 Wahlen und nicht innerhalb von 4 Minuten. `urteil.py` (kein Modell, Mikrosekunden) liefert mit jedem Transkript `route` (wissen / web / browser / brain / delegate / calc), `kind` (Phrasengruppe), `tools` und `named`. „Wissen“ → Lauf ohne Werkzeuge über das schnelle Sprachmodell (Rolle Voice, sonst `OllamaCatalog.quickVoice`, Reihenfolge aus jarvis-on-nod). Alles andere → Agent mit Werkzeugen. Die Brücke läuft sofort. Bei „wissen“ und einem Modell, das im Schnitt unter 0,6 s zum ersten Satz braucht, kommt sie nach 250 ms Karenz und nur, wenn dann noch kein Satz da ist. Nach 9 s und 21 s ohne Satz kommt eine „Warten“-Phrase.
- **F Lizenzen** in `THIRD_PARTY_NOTICES.md`. Wichtig: **Piper (`piper-tts` 1.x) ist GPL-3.0**, läuft als getrennter Prozess im venv und wird nicht gebündelt. Das **`hey_jarvis`-Modell von openWakeWord ist nur nichtkommerziell** (CC BY-NC-SA 4.0), das Weckwort ist deshalb standardmäßig aus.

**Belege, automatisiert** (WAV statt Mikrofon und Lautsprecher; Eingaben mit macOS-Stimmen wie „Anna“, nicht mit Piper):

1. `scripts/voice-e2e.py` (Sidecar mit `--fake-mic --record`, ein lokales Ollama antwortet im Sprachstil): 11 von 11 Prüfungen grün. Bericht und Ausgangs-WAVs liegen in `docs/voice-e2e/` (`report.json`, `1-wissen-out.wav`, `2-web-out.wav`, `3b-bargein-out.wav`).
   - Normale Frage → verstanden, Antwort als WAV-Aufnahme des Ausgangs, die Whisper wieder als „… Hauptstadt von Frankreich ist Paris …“ versteht, kein Markdown gesprochen.
   - Websuche-Frage → Route `web`, Brücke aus der Websuche-Gruppe („Ich schau schnell nach.“).
   - Lange Antwort mit 15 % Echo im Mikrofon → keine Selbstunterbrechung.
   - Barge-in → erkannt, Jarvis verstummt, „… ich habe eine andere Frage.“ wird verstanden.
   - Satz an jemand anderen → `named: false`.
2. Ganze App (Release-Build, Profil „shots“; `jarvisfeed`, `jarvisfree`, `voicemic` aus `XOOL_UI`; Protokolle `docs/voice-e2e/app-*.log`, Ausgangs-WAVs `app-wissen-out.wav` und `app-barge-out.wav`):
   - Wissensfrage → Brücke, erster Satz nach 0,67 s, gesprochen.
   - Websuche-Frage → Brücke („Moment, ich such das raus.“), der Agent ruft `web_search`, die Antwort wird gesprochen.
   - Gesprächsmodus mit offenem (simuliertem) Mikrofon → Frage per VAD erkannt, Antwort gesprochen, Zwischenruf → `barge_in` → Wiedergabe und Lauf abgebrochen, Zwischenruf verstanden und beantwortet.
   - „Schatz, kannst du bitte den Tisch decken …“ ohne Namen → **ignoriert** (nichts im Thread, nichts gesagt). Eine Folgefrage ohne Namen in offener Sitzung → beantwortet.
   - Native Kette (Sidecar-Ordner absichtlich leer): Apple-Erkennung versteht die WAV, Jarvis antwortet, `AVSpeechSynthesizer` spricht (Ereignisse speaking an und aus).
   - Einrichtungs-Karte: frische Installation in einen leeren Ordner über den Knopf-Pfad (`voicesetup`), Fortschritt im Büro, danach startet der Sidecar von selbst und meldet „warm“.
   - Screenshots: `docs/shots/p9-office-{ready-dark,ready-light,missing-dark,installing-light}.png`.

**Latenzen** (M5 Pro, 64 GB, Whisper large-v3-turbo über MLX, `gemma4:12b` warm). „Satzende“ ist der Endpunkt nach der Pause. Die Pause selbst kommt dazu (Standard 0,5 s).

| Messung | Ergebnis | Ziel |
|---|---|---|
| Satzende → Text da (frühes Verstehen) | 0–1 ms (Whisper selbst 200–220 ms, läuft in der Pause) | – |
| Satzende → Brückenphrase hörbar | 0–16 ms (App 11–33 ms) | < 300 ms ✓ |
| Modell: erster Satz fertig (Wissensfrage) | 195–290 ms im Sidecar-Test, 0,24–0,70 s in der App | < 1,5 s ✓ |
| Satzende → erster echter Satz **hörbar** (nach der Brücke, die erst ausgespielt wird) | 1,1–1,3 s | < 1,5 s ✓ |
| Adressaten-Entscheidung (warm / erster Aufruf) | 160–360 ms / ≈ 730 ms | – |
| Barge-in: Stimme setzt ein → Jarvis still | ≈ 160 ms (5 Blöcke); bei lautem Echo und leiser Stimme bis ≈ 700 ms | – |
| Barge-in: Entscheidung → Wiedergabe stumm | 0,1 ms (App-Abbruch im selben Ereignis) | < 150 ms ✓ |
| **Werkzeug-Route** (Websuche) mit Jarvis' `qwen3.5:27b` | erster Satz nach ≈ 7 s (der dichte 27B liest den Werkzeug-Prompt; in der Zeit spricht die Brücke) | < 1,5 s **nicht erreicht** |

Das Tool-Ziel scheitert am gewählten Modell, nicht an der Stimme. Ein schnelles MoE (z. B. `qwen3.6:35b-a3b`, in `voicePreference` vorn) als Jarvis- oder Agent-Modell bringt es in die Nähe. Jarvis' eigenes Modell überschreibe ich nicht (das Wort des Nutzers).

**Nicht geprüft / bekannt:**
- Echtes Mikrofon und echte Lautsprecher: die Mikrofon-Abfrage von macOS für den Sidecar (er läuft als Kindprozess der App), Echo im echten Raum, Wirkung des Echo-Tors bei lauten Lautsprechern, Kopfhörer, Stimmen echter Menschen, Dialekt, Hintergrundgeräusche. Die Eingaben waren synthetische macOS-Stimmen.
- **Kein echtes Echo-Löschen** (`setVoiceProcessingEnabled`, Voice Processing). Es bräuchte Mikrofon **und** Ausgabe in derselben `AVAudioEngine`, der Sidecar spielt aber selbst ab. Nächster Schritt wäre, die Audio-Ein- und -Ausgabe nach Swift zu holen und PCM zwischen App und Sidecar zu schicken. Bis dahin sind Kopfhörer sicher. Mit Lautsprechern kann die Stimme bei sehr lautem Echo nicht oder zu spät unterbrechen, selten auch sich selbst. Gegenmittel: „Talk over the voice“ aus.
- Weckwort nur in Python mit synthetischem „Hey Jarvis“ geprüft (erkannt), nicht in der App mit echtem Mikrofon. Das Modell ist nichtkommerziell.
- SpeechAnalyzer (macOS 26) nicht benutzt. Die native Kette ist `SFSpeechRecognizer` (nur Push-to-Talk, kein Gesprächsmodus ohne Sidecar).
- Menüleisten-Statuszeile und Menüeintrag nur gebaut, nicht im Bild. Schalter „Hey Jarvis“ sowie Sitzungs- und Pausen-Auswahl nur gebaut.
- Der Thread zeigt den gesprochenen Text so, wie das Modell ihn schreibt (ohne Markdown, weil der Sprach-Prompt es verbietet). Eine formatierte Fassung neben der gesprochenen gibt es nicht.
- Der Zweitversuch „kündigt nur an“ kostet bei Tool-Fragen eine zusätzliche Modellrunde (≈ 3 s mit dem 27B).
- Die erste Einrichtung dauert je nach Leitung ein bis vier Minuten (Whisper 1,6 GB). Die Karte sagt „about 3 GB“ (venv 1,4 + Whisper 1,6 + Phrasen 0,1).
- XCTest.

### Checkliste für den echten Mikrofon-Test (Nutzer)

Vorher: ältere Kopie aus `/Applications` beenden und die App aus `build/Xool OS.app` starten. Beim ersten Sprechen fragt macOS nach dem Mikrofon: **Erlauben**. Fragt macOS nach Spracherkennung (nur der Apple-Weg), ebenfalls erlauben.

1. **Bereit?** Agents-Knopf → das Jarvis-Büro zeigt neben dem Namen „Ready“ (nach 5–10 s, vorher „Waking up“). Kein Kasten „Set up the voice“. Menüleiste: oben „Voice: Ready“.
2. **Push-to-Talk:** `⌥⌘J` halten, „Wie heißt die Hauptstadt von Frankreich?“, loslassen. Erwartet: kurze Brückenphrase (unter einer halben Sekunde), dann die Antwort auf Deutsch, Satz für Satz, kein „Sternchen“, kein vorgelesener Link. Der Thread zeigt dasselbe als Text.
3. **Gesprächsmodus:** `⌥⌘J` kurz drücken (oder die Wellenform im Büro). Das Symbol pulsiert, kein Tastendruck pro Satz. Frage stellen, kurz Pause machen, Antwort abwarten.
4. **Folgefrage ohne Namen** innerhalb von 20 s („Und wie viele Einwohner hat sie?“) → er antwortet. Nach über 20 s Stille und ohne „Jarvis“ antwortet er nur, wenn es klar an ihn geht.
5. **Nicht gemeint:** mit jemandem im Raum sprechen, laut zu dir selbst reden, den Fernseher laufen lassen → er sagt nichts, im Thread entsteht nichts. Dann „Jarvis, …“ → er antwortet.
6. **Websuche:** „Jarvis, such im Internet die neuesten Nachrichten zu Apple.“ → passende Brückenphrase („ich schau kurz im Netz nach“), der Agent-Tab öffnet sich sichtbar, die Antwort wird gesprochen. Dauert es lange, kommt nach etwa 9 s eine „Ich bin noch dran“-Phrase. Mit einem langsamen Modell kann der erste echte Satz einige Sekunden brauchen.
7. **Browser und Brain:** „Öffne github.com“ → „Ich öffne das mal“-Phrase. „Was steht in meinen Notizen zu …?“ → „Ich schau in deine Notizen“.
8. **Barge-in:** Jarvis eine lange Antwort geben lassen („Erzähl mir ausführlich von Paris“) und dazwischenreden → er verstummt sofort, das Gesagte wird als nächste Frage verstanden. **Zweimal prüfen: mit Kopfhörern und mit den Lautsprechern.** Unterbricht er sich bei Lautsprechern selbst, oder lässt er sich nicht unterbrechen: Lautstärke senken oder Kopfhörer; Einstellungen › Models › Voice › „Talk over the voice“ aus. Bitte notieren, wie laut es war.
9. **Weckwort:** Einstellungen › Voice › „Say Hey Jarvis“ an, den Gesprächsmodus aus lassen, „Hey Jarvis, wie spät ist es?“ → er antwortet. Das Modell ist nur nichtkommerziell.
10. **Abschied:** „Tschüss“ → kurze Abschiedsphrase, die Sitzung schließt (danach braucht er wieder seinen Namen).
11. **Stimme fehlt (optional):** `~/Library/Application Support/Xool/voice` umbenennen, App neu starten → das Büro zeigt „Voice not set up“ und die Karte. Jarvis antwortet auf Sprache trotzdem hörbar mit der Mac-Stimme (Push-to-Talk). Danach den Ordner zurückbenennen.
12. **Gefühl:** Die Brücke wirkt sofort, Antworten brechen nicht mitten im Wort ab, nichts wird doppelt gesagt, keine Phrase wiederholt sich in kurzer Folge. Auffälliges bitte mit Uhrzeit notieren.

## Stand Phase 10 (2026-11-27)

**Ursache B (nichts zu hören).** Der Sidecar lief und konnte sprechen (Piper-Test über `sounddevice` auf dem Mac-Lautsprecher: Stream aktiv, kein Fehler). Gesprochen wurde aber nur bei einem *gesprochenen* Turn (`VoiceBridge.accept`). Der Wellenform-Knopf im Thread diktierte Text ins Eingabefeld, der Nutzer schickte ihn als getippte Nachricht ab, und getippte Nachrichten gingen an `ChatRuntime.send` ohne Sprech-Sitzung: **die Antwort wurde nie an den Sidecar gegeben.** Zweiter Faktor: es gab kein Log, und das Ausgabegerät ist beim Start des Sidecars festgelegt (hier waren `CMF Buds Pro 2` und ein LG-Monitor als Geräte da; PortAudio nimmt das Standardgerät des Starts). Jetzt: jede Antwort wird gesprochen, solange Live an ist (auch getippte Fragen), und `~/Library/Logs/Xool/voice.log` nennt Sprecher und Mikrofon beim Start. Einen Fehler im echten Profil konnte ich nicht nachstellen: das alte Profil hatte kein Log.

Umgesetzt (Layout-Vertrag 8.1 unverändert, UI-Texte englisch):

- **A Live.** Schalter „Live“ im Thread-Kopf, Wellenform im Eingabefeld (schaltet Live, diktiert nicht mehr), Wellenform im Büro, `⌥⌘J` kurz. Öffnet man Jarvis' Thread und ist die Stimme eingerichtet, startet Live von selbst (Einstellung „Live starts with Jarvis' thread“, Standard an); verlässt man den Thread, schließt das Mikrofon. Von Hand beendetes Live startet erst beim nächsten Öffnen wieder. Der Sidecar schickt alle ~0,45 s `partial` (Whisper über die Sprache bis dahin), der Thread zeigt eine gestrichelte **Live-Blase** mit dem Teiltext. Am Satzende (Pause 0,5 s) wird daraus die Nutzer-Nachricht und geht ohne Klick an Jarvis. „Gemeint?“-Entscheidung, Sitzung, Barge-in und Brücken unverändert. Push-to-Talk (`fn` halten) bleibt versteckt. Ohne Stimme bleibt im Eingabefeld das alte Diktat.
- **B Hörbar.** „Read replies aloud“ (Standard an): bei Live wird jede Jarvis-Antwort gesprochen, auch auf getippte Fragen (sprachtauglich geschrieben, `clean_for_speech` entfernt Markdown, URLs und Emoji). Büro: „Test voice“ und „Show voice log“ (auch in den Einstellungen). Log: Sidecar-Start, Geräte, Ereignisse, Sätze, Medien-Tools, Fehler; Rotation bei 1,5 MB.
- **C Mikrofon.** Sidecar zeigt Stille an: liefert macOS einem Kindprozess ohne Freigabe Nullen statt eines Fehlers, meldet er nach 2 s „only delivers silence“ mit „Open Settings“. Meldung bei Ablehnung nennt das neue Fragen nach einem Update. `build.sh` sagt am Ende, dass die Freigabe nach jedem ad-hoc-Build neu gilt (`tccutil reset Microphone com.xool.os`); `XOOL_SIGN_ID="<Zertifikat>"` signiert stabil statt ad hoc.
- **D Browser macht es.** `media_play`, `media_pause`, `media_fullscreen`, `browser_click` per `text` oder `selector`; `browser_open` benutzt einen vorhandenen Agent-Tab derselben Seite (`go`); Prompt: nie „kann ich nicht“, nie nur ankündigen; der „nur angekündigt“-Schutz gilt auch im Text-Chat und fängt auch „kann ich nicht / musst du selbst klicken“ ab (einmal). Wiedergabe kommt aus der App (zählt für Autoplay als Nutzeraktion). Vollbild: erst der Aufruf im Seitenkontext, dann echter Klick auf YouTubes Vollbild-Knopf, dann die Taste F, zuletzt das Fenster-Vollbild; das Tool meldet ehrlich „nicht Vollbild“, wenn nichts davon klappt.
- **E Markdown.** `ChatText`: fett, kursiv, Listen, Überschriften, Code, Zitate; Links als klickbarer Titel (nackte Adresse → Domainname), öffnen im Browser; keine Emojis bei Jarvis; Prompt: kurz, keine Emojis, Links nur als `[Titel](Adresse)`.

**Belege** (Release-Build, Profil „shots“, WAV als Mikrofon, Ausgang als WAV aufgenommen; Protokolle in `docs/voice-e2e/p10-*`):

1. Live mit WAV: Teiltext erscheint beim Sprechen (`partial` 8× im Log, Bild `docs/shots/p10-live-hearing.png`), Satzende → Nachricht → Antwort ohne Klick (`p10-live-answer.png`), Brücke nach 23 ms, Antwort gesprochen (`p10-live-out.wav`, 24 s).
2. Getippte Frage bei Live → gesprochen: Ausgangs-WAV, von Whisper zurückgelesen: „Die Hauptstadt von Italien ist Rom.“ (`p10-typed-out.wav`, `p10-typed.log`).
3. Echtes YouTube im Agent-Tab (Big Buck Bunny): „Öffne … spiel das Video ab und mach Vollbild.“ → Schritte „Plays the video“, „Shows the video full screen“, Log `It plays and is full screen (at 5 s of 635 s)`; Bild `p10-youtube-fullscreen.png` (Element-Vollbild, Video läuft). Ein erster Lauf scheiterte, weil nur der Seitenaufruf versucht wurde (Tool meldete ehrlich „not full screen“, das Modell behauptete trotzdem Erfolg): danach die Klick-/Tasten-/Fenster-Kette.
4. Markdown: `p10-markdown.png` (fette Namen als Liste, kein rohes `**`).

**Nicht geprüft.** Echtes Mikrofon (auch ob die Freigabe der App an den Sidecar als Kindprozess vererbt wird), echter Lautsprecher (nur WAV-Aufnahme des Ausgangs und ein Piper-Test ohne Hörprobe), Bluetooth-Geräte (Wechsel des Ausgabegeräts nach dem Start des Sidecars wird nicht verfolgt: Sidecar neu starten), Links im Thread in der echten Anzeige (Parser gebaut, im Bild nur fette Liste), Weg über Siri/Intent mit Live.

### Checkliste für den echten Mikrofon-Test (Nutzer)

Vorher: App aus `/Applications` starten; beim ersten Live fragt macOS nach dem Mikrofon: **Erlauben**. Fragt es nicht und Jarvis hört nichts: Büro → „Show voice log“ ansehen („only silence“ = Freigabe fehlt, dann `tccutil reset Microphone com.xool.os`, App neu starten).

1. **Büro:** „Test voice“ drücken → Jarvis spricht einen Satz. Nichts zu hören? „Show voice log“: Zeile `sidecar ready … speaker …` nennt das Gerät. Ist es nicht das gewünschte, Ausgabegerät in macOS ändern und die App neu starten.
2. **Live startet allein:** Jarvis' Thread öffnen → Kopf zeigt „Live“ mit Punkt, unten „Live. Just talk“.
3. **Teiltext:** „Jarvis, wie heißt die Hauptstadt von Frankreich?“ sagen → gestrichelte Blase wächst mit, am Satzende wird sie zur Nachricht, Antwort kommt ohne Klick und wird gesprochen.
4. **Getippt:** Frage ins Feld tippen, Return → Antwort wird trotzdem gesprochen.
5. **Unterbrechen:** langen Text anfordern, dazwischenreden (mit Kopfhörern und Lautsprechern prüfen).
6. **Video:** „Such auf YouTube Lionel Messi Highlights, spiel das erste Video ab und mach Vollbild.“ → ein Agent-Tab, Video läuft, Vollbild; kein „kann ich nicht“.
7. **Anzeige:** Antworten mit fetten Wörtern/Listen/Links ohne `**`, Links als Titel, keine Emojis.
8. **Ausschalten:** Wellenform oder „Live“ klicken → Mikrofon zu; Thread schließen → Mikrofon zu. Einstellungen › Voice: „Live starts with Jarvis' thread“, „Read replies aloud“.

---

## Stand Phase 11 (2026-12-09)

**Das 45-s-Rätsel (erklärt und behoben).** Nach jeder Antwort startet `VoiceBridge.afterAnswer()` den Thinker: 3 s warten, Notizen und einen Vorschlag schreiben lassen, dann 40 s Ruhe abwarten und den Vorschlag von sich aus sagen (`engine.say`, ohne `say:`-Zeile im Log). Ist dieser Vorschlag gesprochen, meldet der Sidecar `idle`, und der `.idle`-Zweig rief **wieder** `afterAnswer()` auf, auch wenn gar keine Antwort gesprochen wurde. Das ergab eine Schleife: etwa alle 45 s (3 s + Thinker + 40 s) `speaking(true)` ohne `say:`, und `sound ms` wuchs, weil es ab der letzten Frage zählt (59695, 108346, 154352 …). Jetzt: `afterAnswer()` nur nach einer echten Antwort (`done.sentAny`), der Vorschlag steht im Log (`offering (after a quiet): …`), ebenso die Entschuldigung bei einer gescheiterten Antwort (`say (the answer failed: …)`). **Beleg** `docs/voice-e2e/p11-app-live.log` (Release-Build, Profil „shots“, WAV-Mikrofon, 5 min): Antwort fertig 22:03:29, ein Angebot 22:04:15, danach 3 min 40 s bis zum Ende kein weiteres `speaking(true)` (vorher wären es vier gewesen). Nebenbei behoben: der Thinker schrieb das Angebot auf Englisch und mit `**` davor (das Modell schrieb `**SUGGESTION:**`). Jetzt wird die Sprache beim Namen genannt („in German“), Markdown wird entfernt (`Thinker.spokenLine`, Test).

Umgesetzt (UI-Texte englisch; Layout-Vertrag 8.1 um den Messenger-Stil ergänzt, wie gewünscht):

- **A Barge-in nur bei Worten.** Zweistufig im Sidecar (`server.py`, neue reine Logik in `dialog.py`). Hört der VAD über Jarvis eine Stimme (3 von 8 Blöcken über dem Echo, `ECHO_MARGIN` 1,25), wird die Wiedergabe auf 30 % geduckt (Rampe in `audio.Player.set_gain`, Ereignis `duck`). Whisper liest das Gehörte ab dem Ducken, `dialog.classify_overlap` vergleicht es mit dem, was Jarvis gerade sagt (Tokens, unscharf). **interrupt** (≥ 2 eigene Wörter, die nicht in Jarvis' Text stehen) stoppt, und das Gesagte wird die nächste Frage (`barge_in{text}`, der Detektor behält den Anfang). **backchannel** („mhm“, „ja“, „okay“, „genau“, „ja genau“ …), **echo** (passt zu Jarvis' Satz, dann wird die Echo-Schätzung um ×1,3 angehoben) und **short** heben das Ducken auf: nach 0,7 s ohne Stimme, spätestens nach 2,5 s. Bewusste kleine Erweiterung der „≥ 2 Wörter“-Regel: ein einzelnes „Stopp“/„Halt“/„Moment“ unterbricht, wenn Jarvis es nicht selbst sagt. **AEC** geprüft und nicht umgesetzt, siehe 8. Offene Punkte.
- **B Ausreden lassen.** `dialog.end_wait`: Grundwert 0,9 s, offenes Ende (und, also, äh, ähm, weil, dass, oder, aber …, Komma, ohne Satzzeichen) ×2,0 = 1,8 s, Frage ×0,78 = 0,7 s. Der Sidecar stellt die Stille-Schwelle des Detektors bei jedem Teiltext neu ein (`_adapt_pause`), das `transcript` nennt die Wartezeit (`wait`). Spricht man in der Wartezeit weiter, läuft dieselbe Äußerung weiter. Einstellungen › Voice: „Wait before answering“ Short / Normal / Long (0,6 / 0,9 / 1,3 s Grundwert, `VoiceWait`).
- **C Schneller.** Live in Jarvis' eigenem Thread: keine Adressaten-Prüfung (Log `addressee check skipped (Live in his own thread)`). Außerhalb mit dem schnellen Entscheidungsmodell (`DecisionModel.model() ?? quickVoice()`). `qwen4:35b-a3b` steht vorn in `voicePreference`, gesprochene Antworten gehen also an `qwen4:35b-a3b-nvfp4`, wenn installiert. Latenzen im Log: `heard (stt … ms, … ms after the end, waited … s)`, `bridge … after … ms`, `first sentence after … ms (route, model)`, `answer finished …`. Nebenbei behoben: Hat ein Agent ein eigenes Modell, sprach er trotzdem mit dem Modell der Leiste (`ModelRouter.choice` für `.voice`, Test). Und eine Minute ohne Antwort heißt jetzt „took too long … may be busy with another app's request“ statt „Ollama isn't running“ (Test).
- **D Thread wie ein Messenger** (`ThreadWindow.swift`). Oben mittig das Gesicht (54 pt) und darunter der Name in einer Kapsel (mit Live-Punkt), links ein runder Menü-Knopf (New thread, die letzten Threads, All agents, Choose a model…), rechts die Fensterknöpfe in einer Kapsel. Blasen: eigene rechts in Akzentfarbe (`bubbleMine`, weiße Schrift, Kontrast ≥ 4,5:1), Agent links auf `raised`, Radius 22. Folgeblasen desselben Absenders mit 3 pt Abstand. Zeitstempel als gedämpfter Trenner bei > 10 min Abstand. Antwort-Chips: letzte Zeile `[[A | B]]` (Prompt-Hinweis, `ChipParser`, höchstens 4, je ≤ 60 Zeichen, werden nicht vorgelesen), gestrichelte Kapseln in der Agent-Blase, Klick schickt den Text. Werkzeug-Schritte gedämpft in der Blase. Eingabe als Kapsel: „+“, „Message“, Senden-Pfeil oder Wellenform (Live). Markdown bleibt.
- **E Bilder und Dateien** (`Attachments.swift`, `AttachmentViews.swift`). „+“: „Photo or image…“, „File…“, „Screenshot of this page“. Dazu Drag & Drop und ⌘V. Vorschau über der Eingabe mit ×, nach dem Senden in der eigenen Blase (Bild als Miniatur, Datei als Zeile mit Symbol, Name, Größe, „read“ / „read in part“). Klick öffnet QuickLook. Gespeichert unter `Application Support/Xool/agents/attachments/<thread>/`. Bilder: Vision über `/api/show` → `capabilities` (`VisionCheck`), dann als JPEG ≤ 1568 px an das Modell (Ollama/OpenAI `image_url`, Anthropic `image`, Gemini `inlineData`, auch im Agent-Wire). Ohne Vision: OCR-Text und ein Hinweis an der Antwort. In der Historie geht nur das letzte Bild mit („Was siehst du auf dem Bild?“ im Live-Modus bezieht sich darauf). Dateien über den vorhandenen Ingest (PDFKit, OCR, Text/Code) als Kontext, gekürzt mit Hinweis.

**Latenzen** (Release-Build, Profil „shots“, WAV-Mikrofon, `qwen4:35b-a3b-nvfp4` warm, Mac mit 64 GB):

| Schritt | gemessen | Ziel |
|---|---|---|
| Whisper (`ms_stt`, Satz ~5 s) | 211–298 ms (App), 206–362 ms (e2e) | – |
| Satzende → Transkript | 0–8 ms nach der Wartezeit (0,7 s bei einer Frage) | – |
| Adressaten-Prüfung in Live | entfällt | < 400 ms |
| Brücke (Phrase hörbar) | 15–143 ms, typisch ~40 ms | < 300 ms |
| erster echter Satz | **1446 ms** (ohne andere Last) | < 2,5 s |
| erster Satz unter Last | 4302 ms und 21664 ms, zweite Frage nach 60 s abgebrochen | – |
| Barge-in (Echo 0,3) | Stopp 637 ms nach dem ersten Wort (leiser nach 125 ms) | < 1 s |
| Barge-in (Echo 0,6) | Stopp 1603 ms nach dem ersten Wort (leiser nach 898 ms) | < 1 s, verfehlt |

Zu „unter Last“: Auf diesem Mac nutzt ein anderes Programm dasselbe Modell (Claude Code über Ollamas Anthropic-Schnittstelle; `claude-*` sind Aliasse mit demselben Digest wie `qwen4:35b-a3b-nvfp4`). Laut Ollama-Server-Log verarbeitete es gerade einen Prompt mit 75.729 Tokens. Xools Anfrage stand in derselben Warteschlange und brach nach 60 s ab. Das liegt nicht an Xool, aber die Meldung war falsch (jetzt „took too long … busy“).

**Belege.**

1. WAV/Echo-Tests, `scripts/voice-e2e.py --p11 --echo-gain 0.3 0.6`, Protokoll `docs/voice-e2e/p11-report.json`, WAVs `p11-*`: **19 von 20 Prüfungen grün.** Echo 0,3 und 0,6: lange Antwort ohne Barge-in und vollständig (bei 0,6 zweimal kurz geduckt, `no words of its own`), „mhm“ und „ja genau“ stoppen nicht und werden keine Frage, eine echte Unterbrechung stoppt (0,3: 637 ms, 0,6: 1603 ms, Grenze dafür 2,5 s) und wird die nächste Frage. 1,2 s Denkpause nach „und“ ergibt **eine** Nachricht mit beiden Hälften. Rot: Bei Echo 0,6 fehlt in der Folgefrage das erste Wort „Stopp“ (das Ducken kommt erst 0,9 s nach dem ersten Wort, behalten werden 0,5 s davor; 1 s davor zu behalten machte die Klassifizierung so langsam, dass die Stopp-Zeiten rissen, also zurückgenommen). Gefunden und behoben dabei: Nach einem Barge-in meldete der Sprech-Monitor noch einige Blöcke „speaking“, und der Anfang des Satzes wurde als Echo-Rest verworfen (bei Echo 0,3 in 1 von 4 Läufen „Kurz, ich habe …“). Jetzt gilt der Sprech-Zweig 1 s nach einem Barge-in nicht mehr (4 von 4 Läufen vollständig).
2. Barge-in in der echten App (Echo 0,15): „Und wie hoch ist das?“ über Jarvis' Antwort → `over us: interrupt`, Stopp, als nächste Frage „Und wie hoch ist der Turm ungefähr?“ (Live-Lauf 21:46, im Text oben; das Log wurde vom nächsten Lauf überschrieben).
3. Bilder `docs/shots/p11-thread-dark.png`, `p11-thread-light.png` (Gesicht, Blasen, Zeitstempel, Chips, Kapsel), `p11-attachment-dark.png`: Bild-Anhang (`p11-input/sailboat.png`, ein für den Test gezeichnetes Bild), `qwen4:35b-a3b-nvfp4` beschreibt Segelboot, rotes Segel, lila Berge, Sonne, drei Vögel. Thread-Datensatz mit Modellname in `p11-attachment-thread.json`. `p11-file-light.png`: Datei-Anhang, Antwort nennt den einzigen offenen Punkt.
4. XCTest `Tests/XoolOSTests/Phase11Tests.swift`: 20 Tests grün (Pausenlogik und Echo-Textvergleich über die Python-Tests `Resources/voice/tests/test_dialog.py` im Voice-venv, Chip-Parser, Zeitstempel, Bild-Kodierung und -Skalierung, Anfrage-Formate je Anbieter, Datei-Prompt, Kürzung, Vision-Erkennung, `VoiceWait`, Qwen-4-Vorzug, Thinker-Zeile, Sprachmodell eines Agents, Timeout-Meldung). Lauf mit `swift test --filter Phase11` in einem Paket nur mit dieser Testdatei: Das ganze Test-Target kompiliert seit Phase 0 nicht (fünf alte Dateien benutzen noch `Search.Tab`), siehe Offene Punkte.
5. `./build.sh` grün (Release, ad hoc signiert).

**Nicht geprüft.** Echtes Mikrofon und echte Lautsprecher (nur WAV-Mikrofon mit simuliertem Echo und aufgenommene Ausgabe). Echo 0,6 stoppt erst nach 1,6 s (ohne AEC muss das Ducken erst bestätigen, dass es nicht Jarvis selbst ist), und das erste Wort der Unterbrechung kann fehlen. ⌘V, Drag & Drop, das „+“-Menü, QuickLook und das Seiten-Bildschirmfoto in der echten Bedienung (gebaut, aber nur über den Testweg `sendfile` belegt). Ein Modell ohne Vision mit Bild (OCR-Weg) nur im Unit-Test. Cloud-Anbieter mit Bild nur als Anfrage-Format im Test, nicht gegen die echte API. Antwort-Chips nur im Demo-Thread, nicht als echte Modellausgabe.

### Checkliste für den echten Mikrofon-Test (Nutzer)

Vorher: App aus `/Applications` starten (nach dem Kopieren `tccutil reset Microphone com.xool.os`), beim ersten Live das Mikrofon **erlauben**. Probleme: Büro → „Show voice log“.

1. **Lange Antwort mit Lautsprechern:** „Erzähl mir ausführlich etwas über Paris.“ Jarvis spricht bis zum Ende. Im Log höchstens `duck` mit `no words of its own`, kein `barge_in`.
2. **Rückmeldung:** Während er spricht „mhm“ oder „ja genau“ sagen. Er wird kurz leiser, spricht weiter, keine neue Frage im Thread.
3. **Unterbrechen:** Während er spricht „Warte mal, ich habe eine andere Frage“. Er stoppt (bei Lautsprechern ggf. bis 2 s), der Satz steht als nächste Frage im Thread. Mit Kopfhörern sollte es unter 1 s sein.
4. **Denkpause:** „Ich möchte morgen nach Hamburg und …“ (1–2 s Pause) „… brauche einen Zug am Vormittag.“ Es entsteht eine Nachricht, nicht zwei. Zu kurz oder zu lang? Einstellungen › Voice › „Wait before answering“.
5. **Tempo:** Im Log `first sentence after … ms` ansehen (Ziel unter 2,5 s, Modell in Klammern). Läuft gleichzeitig ein anderes Programm auf demselben Ollama-Modell, wird es langsamer.
6. **Kein Dauer-Angebot:** Nach einer Antwort 2–3 Minuten schweigen. Höchstens ein `offering (after a quiet): …` auf Deutsch.
7. **Bild:** Im Thread „+“ → „Photo or image…“ (oder Bild hineinziehen, oder ⌘V nach einem Bildschirmfoto in die Zwischenablage), „Was siehst du?“ fragen. Miniatur in der Blase, Klick öffnet die Vorschau, die Antwort beschreibt das Bild.
8. **Datei:** Eine PDF oder Textdatei anhängen und eine Frage dazu stellen. Die Zeile zeigt „read“ oder „read in part“.
9. **Chips:** Eine Frage stellen, auf die Jarvis mit Auswahl antwortet. Gestrichelte Knöpfe erscheinen, ein Klick schickt den Text, vorgelesen werden sie nicht.

## Stand Phase 12 (2026-12-10)

**A Echo-Löschen.** `Resources/voice/xool_voice/aec.py`: ein partitionierter Frequenzbereichs-Filter (PBFDAF/MDF) in numpy mit 256er-Blöcken, 384 ms Hall-Länge, Doppelsprech-Erkennung (laut gegen Raumdämpfung, „Überraschung“ gegen den Restpegel), robuster Schrittweite und einem breitbandigen Rest-Gate. Referenz ist genau das, was der `Player` an die Lautsprecher gibt (nach der Gain-Rampe, also auch Brücken und geduckte Ausgabe), auf 16 kHz in einem Ringpuffer mit den DAC-/ADC-Zeitstempeln von PortAudio. Gelesen wird sie als lückenloser Sample-Strom (genau ein Block pro Mikrofonblock), neu ausgerichtet nur, wenn der geglättete Versatz über 10 ms wandert. Gelernter Raum wird in `cache/aec-room.npz` gemerkt (nur echtes Mikrofon). `XOOL_AEC=off` schaltet ab, `XOOL_AEC=webrtc` nimmt WebRTC AEC3 über `livekit`. **livekit ist nicht installiert und nicht getestet**: die Installation wurde in dieser Session abgelehnt, deshalb der eigene Filter. Mit AEC: Sperre nach dem Sprechen 0,4 s statt 0,6 s. Solange der Filter den Raum noch nicht kennt, braucht eine Unterbrechung drei eigene Inhaltswörter oder ein Stoppwort. Spricht man noch, wenn Jarvis von selbst aufhört, ist das der Anfang des eigenen Satzes und wird nicht verworfen (Befund aus dem App-Lauf: „Spiel das erste Video ab“ ging unter, weil Jarvis gerade ein Angebot sprach). `FakeMic` hat jetzt einen Raum: Verzögerung 90 ms und Hall 120 ms.

**B Text-Echo-Filter.** `dialog.strip_echo`: Jedes Transkript, das während Jarvis' Sprechen oder bis 2 s danach begonnen hat, wird gegen die letzten 60 s Gesagtes geprüft (zusammenhängende Stücke ab 2 Wörtern, Anteil ≥ 0,7, verworfen bzw. vorne abgeschnitten, Ereignis `echo{}`). Fast wortgleich Gehörtes (Ähnlichkeit ≥ 0,85, mindestens 4 Wörter, kein Stoppwort vorn) wird ebenfalls verworfen. Antworten, die Jarvis' Worte aufgreifen („Ja, spiel das erste Video ab“ ≈ 0,7), bleiben. Beim Barge-in gilt verhörtes Echo (`echo_likeness` ≥ 0,45) nicht als Unterbrechung.

**C ⌥J.** `JarvisKeyChoice.standard` ist ⌥J; das alte ⌥⌘J wird beim Start auf ⌥J umgestellt, ein selbst gewähltes Kürzel bleibt. Kurz drücken schaltet Live, halten heißt einmal sprechen (bestehender `JarvisEntry`/`VoiceHotKey`). Einstellungen › Models › Voice: „Live shortcut“, Tooltips nennen das Kürzel.

**D Videos.** `media_play_result` (page, index): n-tes Video einer Ergebnisseite (YouTube-Kacheln, Werbung und Shorts übersprungen, sonst Watch-Links und allgemeine Video-Links) im selben Tab öffnen, abspielen, prüfen, dass es läuft. `browser_key` (keys, focus_video): Tasten wie die Tastatur, mit `focus_video` steht der Fokus vor dem n-ten Video, Tab geht von dort weiter. Sprach- und App-Weg leiten Medien-Wörter auf die Browser-Route (`urteil.py` `_MEDIA`, `QuickJudge.media`), der „kann ich nicht“-Schutz kennt „nicht direkt abspielen“. **Neu dabei:** Die Tabs, die der letzte Lauf eines Threads offen ließ, gehören dem nächsten Lauf (`AgentControl.carry`, `AgentRuntime.keptTabs`). Vorher kannte „Spiel das erste Video ab“ in einer neuen Sprach-Runde den YouTube-Tab nicht, scheiterte und öffnete YouTube neu.

**E Entscheidungsmodell.** `DecisionModel` liefert jetzt auch `route` (wissen/web/browser/brain/media; alles außer wissen heißt Werkzeuge). Im Live-Modus: Vorentscheidung schon am Teiltext (nur wenn die Regeln keine Werkzeuge sehen), endgültig mit 400 ms Grenze, beim Live-Start angewärmt. Empfohlen und Standard ohne Wahl: `qwen3.5:2b` (2,7 GB laut Ollama-Katalog, lokal 3,1 GB). Modelle › Rollen › Decision zeigt „Download“, wenn es fehlt. Das Ziel „≤ 1 GB, < 150 ms“ aus dem Plan ist nicht erreicht: Kleinere Modelle waren nicht installiert, und `qwen3.5:2b` trifft schon sehr gut.

**Messungen**
- Entscheidung (`scripts/decision-bench.py`, 30 deutsche Sätze, `docs/voice-e2e/p12-decision.json`): `qwen3.5:2b` 29/30 Routen, 30/30 Werkzeuge ja/nein, Median 176 ms, p90 266 ms (warm). `gemma4:12b` 30/30, Median 536 ms. In der App, kalt bzw. mit dem Agenten parallel auf Ollama: 250–1150 ms.
- Sprache (`scripts/voice-e2e.py --p12`, Raum mit Hall, `docs/voice-e2e/p12-report.json`, letzter Lauf 28 von 32 Prüfungen):
  - Restecho weg (ERLE während der langen Antwort): 21 dB bei Echo 0,3, 19 dB bei 0,6, 15 dB bei 0,9.
  - Lange Antwort bei 0,3/0,6/0,9: kein Barge-in, Antwort komplett, **nichts** aus Jarvis' Stimme wird zum Satz. Gegenprobe 0,6 ohne AEC: ebenfalls sauber, weil der Text-Filter allein schon greift.
  - „mhm“ und „ja genau“: kein Stopp, keine Frage, bei allen drei Stärken.
  - Antwort, die Jarvis' Worte aufgreift: bleibt bei allen drei Stärken.
  - Echte Unterbrechung: 0,3 stoppt nach 711 ms, erstes Wort erhalten. 0,6 stoppt nach 1151 ms (Ziel 1 s knapp verfehlt), erstes Wort erhalten (vorher fehlte „Stopp“, jetzt bekommt der Satz 0,8 s Vorlauf). 0,9 wackelt: in einem Lauf keine Unterbrechung, im nächsten ja (Stopp über 1 s, erstes Wort erhalten).
- Python 25 Tests grün (`tests/test_aec.py`, `tests/test_dialog.py`), XCTest `Phase12Tests` 8 grün (in einer Paketkopie mit nur dieser Datei und `TestWorld.swift`).

**Belege in der echten App** (Release-Build, Profil „shots“, WAV als Mikrofon, Protokolle `docs/voice-e2e/p12-app/`):
1. Lauf 1: „Öffne bitte YouTube und such nach Ich bin Fabian“ → Agent-Tab mit der Suche (`docs/shots/p12-youtube-search.png`). „Spiel das erste Video ab“ → Entscheidung `media` in 943 ms, `media_play_result 1: … It plays`. Aber in einem **zweiten** Tab auf der Startseite, weil die neue Runde den Such-Tab nicht kannte → `carry` gebaut.
2. Lauf 2: Der Satz kam, während Jarvis ein Angebot sprach, und wurde als Echo verworfen → Satz über Jarvis' Satzende hinaus wird jetzt behalten.
3. Lauf 4 (nach beiden Korrekturen): „Such auf YouTube nach Big Buck Bunny“, dann „Spiel das erste Video ab“ → `media_play_result 1: Opened video 1 of 18: “Big Buck Bunny 60fps 4K …”. It plays (at 1 s of 635 s).` im selben Tab, nur ein YouTube-Tab offen (`docs/shots/p12-video-plays-same-tab.png`).
4. ⌥J ist als globales Kürzel registriert (`hotkey-status.txt`: `hotkey set=true key=⌥J refusal=none`). Ein **echter** Tastendruck aus einer anderen App ist **nicht** belegt: per CGEvent gesendete Tasten kamen hier nicht an, und Finder ließ sich nicht nach vorn holen. Bildschirmfotos per `screencapture` gingen in dieser Session nicht, deshalb nur das app-eigene `snapshot`. Die Decision-Rolle ist zu sehen (`docs/shots/p12-settings-decision.png`), die Zeile „Live shortcut“ weiter unten auf derselben Seite nicht.

**Nicht geprüft / offen**
- Echtes Mikrofon und echte Lautsprecher (alles oben ist WAV-Mikrofon mit nachgebautem Raum). Bluetooth-Latenz über 384 ms Hall-Länge fängt der Filter nicht, dann bleibt nur der Text-Filter.
- WebRTC/livekit-Weg (`XOOL_AEC=webrtc`): Code da, nie gelaufen.
- Unterbrechen bei sehr lautem Echo (0,9) ist unzuverlässig, bei 0,6 knapp über 1 s.
- Gesehen in den App-Läufen, nicht Teil dieser Phase: (a) Das Agent-Modell (qwen4:35b) schrieb in einem durch Testläufe verwirrten Thread seine Überlegungen („Der Nutzer wiederholt die Anfrage …“) als Antwort, Jarvis las sie vor. (b) Es sagte einmal „läuft jetzt“, bevor das Werkzeug fertig war. (c) Auswahl-Chips `[[…]]` mitten in der Antwort erscheinen als Text in der Blase.

### Nachtrag Phase 12: Antworten ohne Überlegungen, ohne verfrühtes „läuft“, Chips überall (2026-12-10)

Die drei Fehler (a)–(c) von oben sind behoben.
- **(a) Überlegungen:** Ursache war `reasoning_effort: "none"` im Agent-Request an Ollama. Mit dieser Einstellung denkt qwen4 trotzdem, schreibt das aber in den normalen Text. Jetzt gilt für Ollama `"low"` (`AIProvider.agentReasoning`): Das Denken kommt im eigenen Feld `delta.reasoning`, das `AIClient.piece` nie liest. Gemessen ist das gleich schnell, der erste Tool-Call kam bei beiden Einstellungen nach 0,5–1,3 s. LM Studio bleibt bei `"none"`, der einfache Chat (`AIClient.request`) bleibt unverändert. Es gibt keine Wort-Heuristik.
- **(b) Verfrühtes „läuft jetzt“:** Gewählt wurde das Zurückhalten statt nur eines strengeren Prompts. Grund: Tool-Calls kommen erst am Ende des Streams, der Sprachweg liest aber jeden Satz sofort, und ein Prompt allein garantiert nichts. In gesprochenen Läufen (`spoken`) hält `AgentRuntime.RoundText` den Text einer Runde zurück, bis die Runde endet. Endet sie mit Tool-Calls oder einem Anstoß (`nudge`), wird der Text verworfen (nicht in der Blase, nicht gesprochen, im Log `not said …`). Nur die Antwort-Runde wird gezeigt und gesprochen. Kosten: Die gesprochene Antwort beginnt erst, wenn ihre Runde fertig geschrieben ist (kurze Antworten, unter 1 s). Im geschriebenen Chat bleibt alles wie bisher. Zusätzlich verlangt der Agent-Prompt, Erfolg erst nach dem Tool-Ergebnis zu melden.
- **(c) Chips:** `ChipParser` findet `[[A | B]]` an jeder Stelle. Alle Sätze werden aus Blase und Sprache entfernt, Knöpfe gibt es nur für den letzten Satz mit gültigen Antworten. `speakable` wächst beim Streamen nur am Ende (Leerzeichen bleiben), damit der Zähler in `VoiceBridge.pump` stimmt. Ein angefangenes `[[` wird weder gezeigt noch gesprochen.

**Belege.**
1. XCTest `Tests/XoolOSTests/AnswerHygieneTests.swift`: 11 Tests grün, dazu `Phase11Tests` (17 grün, Chip-Erwartung angepasst), in einer Paketkopie mit diesen Dateien plus `TestWorld.swift` (und `Tests/NoWindows`, das `Package.swift` verlangt), `swift test --filter "AnswerHygieneTests|Phase11Tests"`.
2. `./build.sh` grün.
3. App-Lauf (Release, `XOOL_PROFILE=shots`, `XOOL_LIVE_AUTO=1`, `XOOL_VOICE_FAKEMIC=1`, WAVs aus `p12-app/`), Protokoll `docs/voice-e2e/p13-fixes/voice.log`, Ausgabe `out.wav`. Ergebnis: „Öffne YouTube und such nach Ich bin Fabian“ ergibt `not said (written before its tools): Ich suche noch einmal …`. Gesprochen wird nur die Antwort nach den Tools. „Spiel das erste Video ab“: `media_play_result 1: … It plays` um 01:00:56, „Läuft: …“ erst danach um 01:00:57. Es gibt keine `say:`-Zeile mit Überlegungen. Alle drei Antworten enthielten echte Chips (`[[Vollbild | …]]` am Ende), keiner davon steht in `say:`. Chips **mitten** im Text hat das Modell in diesem Lauf nicht geschrieben, das ist nur im Unit-Test belegt.
4. Gesehen: Im verwirrten shots-Thread schrieb das Modell einmal „das ist tatsächlich passiert, nicht nur angekündigt“. Das ist keine Überlegung, sondern ein Echo auf frühere Anstöße im Verlauf. Ein frischer Thread wurde nicht gegengeprüft. Der getippte Testsatz wurde an seinem Komma abgeschnitten (`XOOL_UI` trennt an Kommas).

### Checkliste mit Mikrofon (Phase 12)

1. **Echo:** Lautsprecher laut, Mikrofon daneben. Live an und eine Frage stellen, auf die Jarvis lange antwortet (z. B. „Erzähl mir ausführlich etwas über Paris“). Nichts davon darf im Thread als deine Nachricht landen. Im Log (`~/Library/Logs/Xool/voice.log`) nach der Antwort `aec` mit `erle_db` ansehen (gut: über 15). Die ersten ein, zwei Antworten lernt der Filter den Raum, danach wird es besser und bleibt gemerkt.
2. **Unterbrechen:** Während Jarvis spricht, deutlich „Stopp, warte mal“ sagen. Es soll innerhalb von etwa einer Sekunde verstummen, und dein Satz kommt vollständig an. „Mhm“ dagegen darf nicht unterbrechen.
3. **Über das Ende hinaus:** Kurz bevor Jarvis fertig ist, eine neue Bitte anfangen. Sie soll vollständig ankommen.
4. **⌥J:** In einer anderen App (z. B. Finder) ⌥J kurz drücken: Live geht an, Jarvis' Thread erscheint. Nochmal ⌥J: Live aus. ⌥J halten: einmal sprechen. Wer vorher ⌥⌘J hatte, hat jetzt ⌥J. Einstellungen › Models › Voice › „Live shortcut“ zeigt es.
5. **Video:** „Öffne YouTube und such nach Ich bin Fabian“, danach „Spiel das erste Video ab“. Das erste Ergebnis läuft im selben Tab. Auch „Pausier das Video“ und „Mach Vollbild“ probieren.
6. **Entscheidungsmodell:** Einstellungen › Models › Rollen › Decision. Fehlt `qwen3.5:2b`, steht dort „Download“. Im Log stehen pro Satz `decision: <route> in … ms via qwen3.5:2b`.
