#!/usr/bin/env python3
"""How fast and how right is a small local model as Jarvis' decision model (Phase 12 E)?

Asks the model the same question DecisionModel.swift asks (system prompt below, kept in step with
`DecisionModel.system`) for 30 German sentences with a known route, through Ollama's OpenAI-compatible
endpoint (as AIClient does, reasoning off), warm, one at a time. Prints latency and hit rate.

  python3 scripts/decision-bench.py [model ...]        (default: qwen3.5:2b)
  python3 scripts/decision-bench.py --json docs/voice-e2e/p12-decision.json qwen3.5:0.8b qwen3.5:2b
"""

from __future__ import annotations

import json
import statistics
import sys
import time
import urllib.request

SYSTEM = """You route requests for a voice assistant inside a web browser. Reply with one line of JSON and nothing else:
{"route": "wissen"|"web"|"browser"|"media"|"brain", "tools": true|false, "cloud": true|false}
"media": play, pause, stop or show full screen a video or music (also "the first video" of a list).
"browser": open or operate a web page, a tab, mail or calendar.
"web": needs current facts from the internet (news, weather, prices, results, opening hours).
"brain": the user's own notes, files or bookmarks.
"wissen": general knowledge, explanations or conversation are enough.
"tools" is true for every route except "wissen". "cloud" is true only for long, hard requests that need deep reasoning or code.
Examples:
"Spiel den dritten Clip ab" -> {"route":"media","tools":true,"cloud":false}
"Pausier mal" -> {"route":"media","tools":true,"cloud":false}
"Geh auf heise.de" -> {"route":"browser","tools":true,"cloud":false}
"Such auf Amazon nach Kopfhörern" -> {"route":"browser","tools":true,"cloud":false}
"Wer hat gestern in der Bundesliga gewonnen?" -> {"route":"web","tools":true,"cloud":false}
"Gibt es Neuigkeiten von OpenAI?" -> {"route":"web","tools":true,"cloud":false}
"Was steht in meiner Notiz zum Umzug?" -> {"route":"brain","tools":true,"cloud":false}
"Danke, super" -> {"route":"wissen","tools":false,"cloud":false}
"Wie funktioniert Fotosynthese?" -> {"route":"wissen","tools":false,"cloud":false}
"Magst du Musik?" -> {"route":"wissen","tools":false,"cloud":false}"""

CASES = [
    ("Spiel bitte das erste Video ab.", "media"),
    ("Nein, spiel das ab, das erste Video.", "media"),
    ("Kannst du das Video kurz anhalten?", "media"),
    ("Mach das mal im Vollbild.", "media"),
    ("Spiel das zweite Ergebnis.", "media"),
    ("Mach die Musik aus.", "media"),
    ("Starte das Video von Fabian.", "media"),
    ("Öffne bitte YouTube.", "browser"),
    ("Geh auf spiegel.de.", "browser"),
    ("Klick auf den zweiten Link.", "browser"),
    ("Öffne meinen Posteingang.", "browser"),
    ("Such auf YouTube nach Ich bin Fabian.", "browser"),
    ("Mach einen neuen Tab auf.", "browser"),
    ("Wie wird das Wetter morgen in Hamburg?", "web"),
    ("Was gibt es Neues bei Apple?", "web"),
    ("Wie steht es gerade beim Spiel Bayern gegen Dortmund?", "web"),
    ("Was kostet ein Bitcoin gerade?", "web"),
    ("Wann hat der Baumarkt heute offen?", "web"),
    ("Was habe ich mir zu Qwen notiert?", "brain"),
    ("Such in meinen Notizen nach dem Vertrag.", "brain"),
    ("Welche Lesezeichen habe ich zu Swift?", "brain"),
    ("Was ist die Hauptstadt von Frankreich?", "wissen"),
    ("Erklär mir, wie ein Transformer funktioniert.", "wissen"),
    ("Danke dir.", "wissen"),
    ("Wie geht es dir?", "wissen"),
    ("Erzähl mir einen Witz.", "wissen"),
    ("Was ist der Unterschied zwischen RAM und VRAM?", "wissen"),
    ("Wie spielt man Schach?", "wissen"),
    ("Was bedeutet Latenz?", "wissen"),
    ("Spielst du gerne Fußball?", "wissen"),
]


def ask(model: str, text: str) -> tuple[str, float]:
    body = json.dumps({"model": model, "stream": False, "max_tokens": 60, "reasoning_effort": "none", "temperature": 0,
                       "messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": "Request: " + text}]}).encode()
    req = urllib.request.Request("http://localhost:11434/v1/chat/completions", data=body, headers={"Content-Type": "application/json"})
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=60) as r:
        out = json.load(r)
    return out["choices"][0]["message"]["content"], (time.perf_counter() - t0) * 1000


def route_of(said: str) -> str:
    try:
        return json.loads(said[said.index("{"): said.rindex("}") + 1]).get("route", "?")
    except Exception:
        return "?"


def bench(model: str) -> dict:
    ask(model, "Hallo.")  # warm: loaded and the system prompt cached
    rows, ms = [], []
    for text, want in CASES:
        said, took = ask(model, text)
        got = route_of(said)
        ms.append(took)
        rows.append({"text": text, "want": want, "got": got, "ms": round(took)})
    hits = sum(r["want"] == r["got"] for r in rows)
    # "tools or not" is what changes the answer most: a media/browser request answered without tools is the bug.
    tool_hits = sum((r["want"] == "wissen") == (r["got"] == "wissen") for r in rows)
    return {"model": model, "hits": hits, "tool_hits": tool_hits, "n": len(rows), "median_ms": round(statistics.median(ms)),
            "p90_ms": round(sorted(ms)[int(len(ms) * 0.9) - 1]), "rows": rows}


def main() -> int:
    args = sys.argv[1:]
    dump = None
    if args[:1] == ["--json"]:
        dump, args = args[1], args[2:]
    results = [bench(m) for m in (args or ["qwen3.5:2b"])]
    for r in results:
        print(f"{r['model']}: route {r['hits']}/{r['n']}, tools yes/no {r['tool_hits']}/{r['n']}, median {r['median_ms']} ms, p90 {r['p90_ms']} ms")
        for row in r["rows"]:
            if row["want"] != row["got"]:
                print(f"   miss: {row['text']!r} want {row['want']} got {row['got']}")
    if dump:
        with open(dump, "w") as f:
            json.dump(results, f, indent=2, ensure_ascii=False)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
