#!/usr/bin/env python3
"""Automated proof of the voice, with WAV files instead of microphone and speakers.

Run it with the voice venv's Python:

  ~/Library/Application\\ Support/Xool/voice/venv/bin/python scripts/voice-e2e.py [--out DIR] [--model gemma4:12b]

It starts the sidecar (`--fake-mic --record`), says things to it with macOS's own
German voices (so Whisper hears a voice that is not Piper's), lets a local Ollama
model answer in the app's spoken style, sends the sentences back for speaking and
checks the recording of what would have come out of the speakers:

  1. an ordinary question  -> heard, answered, spoken (the output WAV is transcribed and checked)
  2. a question that needs the web -> a bridge phrase from the web-search group
  3. barge-in while it speaks -> it falls silent; and it does NOT interrupt itself (echo gate)
  4. a sentence not meant for it  -> the judgement says "not named"; the app ignores it
  5. latencies

Results go to DIR/report.json and DIR/*.wav.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import threading
import time
import urllib.request
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "Resources" / "voice"))

from xool_voice.phrasen import PHRASES  # noqa: E402


class Sidecar:
    def __init__(self, extra: list[str] | None = None):
        env = dict(os.environ, PYTHONPATH=str(ROOT / "Resources" / "voice"), PYTHONUNBUFFERED="1")
        self.p = subprocess.Popen(
            [sys.executable, "-m", "xool_voice", "--serve", "--fake-mic", "--record", "--language", "de"] + (extra or []),
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=(None if os.environ.get("XOOL_VOICE_TRACE") else subprocess.DEVNULL), text=True, env=env,
            cwd=str(ROOT / "Resources" / "voice"))
        self.events: list[tuple[float, dict]] = []
        self.cv = threading.Condition()
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.p.stdout:
            try:
                ev = json.loads(line)
            except ValueError:
                continue
            with self.cv:
                self.events.append((time.monotonic(), ev))
                self.cv.notify_all()

    def send(self, **msg):
        self.p.stdin.write(json.dumps(msg) + "\n")
        self.p.stdin.flush()

    def mark(self) -> int:
        with self.cv:
            return len(self.events)

    def wait(self, name: str, since: int = 0, timeout: float = 60, where=None):
        end = time.monotonic() + timeout
        with self.cv:
            while True:
                for i in range(since, len(self.events)):
                    t, ev = self.events[i]
                    if ev.get("ev") == name and (where is None or where(ev)):
                        return t, ev
                left = end - time.monotonic()
                if left <= 0:
                    return None, None
                self.cv.wait(left)

    def find(self, name: str, since: int = 0):
        with self.cv:
            return [(t, e) for t, e in self.events[since:] if e.get("ev") == name]

    def close(self):
        try:
            self.send(cmd="quit")
            self.p.wait(timeout=5)
        except Exception:
            self.p.kill()


def say_wav(text: str, path: Path, voice: str = "Anna") -> Path:
    aiff = path.with_suffix(".aiff")
    subprocess.run(["say", "-v", voice, "-o", str(aiff), text], check=True)
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", str(aiff), str(path)], check=True)
    aiff.unlink()
    return path


def voice_onset(path: Path) -> float:
    """Seconds of near-silence at the start of a WAV (so latency is counted from the first sound)."""
    with wave.open(str(path)) as w:
        rate = w.getframerate()
        a = np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32)
    loud = np.nonzero(np.abs(a) > 0.04 * np.abs(a).max())[0]
    return float(loud[0] / rate) if len(loud) else 0.0


def wav_seconds(path: Path) -> float:
    with wave.open(str(path)) as w:
        return w.getnframes() / w.getframerate()


SPOKEN = (
    "Du bist Jarvis, ein Sprachassistent. Der Nutzer spricht mit dir und deine Antwort wird vorgelesen. "
    "Antworte auf Deutsch in einem bis drei kurzen, natürlichen Sätzen. Kein Markdown, keine Listen, keine Links, "
    "keine Aufzählungszeichen. Zahlen und Namen so schreiben, wie man sie spricht. /no_think"
)


def llm_answer(model: str, question: str, system: str = SPOKEN):
    """Streams the model's answer; yields (text piece, seconds since the request)."""
    body = json.dumps({"model": model, "stream": True, "think": False, "options": {"num_ctx": 4096, "temperature": 0.5},
                       "messages": [{"role": "system", "content": system}, {"role": "user", "content": question}]}).encode()
    req = urllib.request.Request("http://localhost:11434/api/chat", body, {"Content-Type": "application/json"})
    t0 = time.monotonic()
    with urllib.request.urlopen(req, timeout=120) as r:
        for line in r:
            d = json.loads(line)
            piece = d.get("message", {}).get("content", "")
            if piece:
                yield piece, time.monotonic() - t0
            if d.get("done"):
                break


def sentences(stream):
    """The app's SpeechChunker in short: the first piece may end at a comma after four words."""
    buf, first = "", True
    for piece, t in stream:
        buf += piece
        while True:
            m = re.search(r"[.!?…]\s", buf)
            if first and not m:
                m2 = re.search(r"^(\S+\s+){3,}\S+[,;:]\s", buf)
                if m2:
                    m = m2
            if not m:
                break
            cut = m.end()
            yield buf[:cut].strip(), t
            buf, first = buf[cut:], False
    if buf.strip():
        yield buf.strip(), t


def transcribe_wav(path: Path) -> str:
    from xool_voice.server import read_wav16k
    from xool_voice.stt import make_stt

    global _STT
    try:
        _STT
    except NameError:
        _STT = make_stt(None, "de")
    return _STT.transcribe(read_wav16k(str(path)))


def run_turn(sc: Sidecar, wav: Path, model: str, out: Path, tag: str, answer_with: str | None = None) -> dict:
    """Says `wav` into the fake microphone, answers like the app does, saves the output WAV."""
    since = sc.mark()
    sc.send(cmd="feed", path=str(wav), delay=0.2)
    t_feed = time.monotonic() + 0.2
    t_tr, tr = sc.wait("transcript", since, timeout=60, where=lambda e: e.get("text"))
    r: dict = {"tag": tag}
    if tr is None:
        r["error"] = "no transcript"
        return r
    r.update(heard=tr["text"], route=tr.get("route"), kind=tr.get("kind"), tools=tr.get("tools"), named=tr.get("named"),
             ms_stt=tr.get("ms_stt"), ms_after_end=tr.get("ms_after_end"), early=tr.get("early"))
    # The app: a bridge phrase at once, then the answer sentence by sentence.
    sc.send(cmd="bridge", kind=tr.get("kind", "erzaehlung"))
    t0 = time.monotonic()
    first = True
    said: list[str] = []
    for sentence, t_llm in sentences(llm_answer(model, answer_with or tr["text"])):
        if first:
            r["ms_llm_first_sentence"] = round(t_llm * 1000)
        sc.send(cmd="say", text=sentence, first=first)
        said.append(sentence)
        first = False
    r["answer"] = " ".join(said)
    t_s, _ = sc.wait("idle", sc.mark() - 0 if False else since, timeout=60)
    sc.send(cmd="save_out", path=str(out / f"{tag}-out.wav"))
    sc.wait("saved", since, timeout=10)
    br = sc.find("bridge", since)
    if br:
        r["bridge"] = br[0][1]["text"]
        r["bridge_group"] = br[0][1].get("kind")
        r["ms_bridge_after_end"] = br[0][1].get("ms")
    sounds = sc.find("sound", since)
    for _, s in sounds:
        if s.get("kind") == "say" and "ms_first_sound" not in r:
            r["ms_first_sound"] = s.get("ms")
        if s.get("kind") == "bridge" and "ms_bridge_sound" not in r:
            r["ms_bridge_sound"] = s.get("ms")
    return r


def concat_wavs(parts: list, path: Path, gap_after_first: float = 0.0) -> Path:
    """One WAV from several (16 kHz mono) parts, with `gap_after_first` seconds of silence after the first."""
    chunks = []
    for i, part in enumerate(parts):
        with wave.open(str(part)) as w:
            chunks.append(np.frombuffer(w.readframes(w.getnframes()), np.int16))
        if i == 0 and gap_after_first > 0:
            chunks.append(np.zeros(int(gap_after_first * 16000), np.int16))
    audio = np.concatenate(chunks)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(audio.tobytes())
    return path


LONG_ANSWER = [
    "Hier ist eine längere Antwort, damit man hört, dass ich mich nicht selbst unterbreche.",
    "Die Hauptstadt von Frankreich ist Paris, eine Stadt mit über zwei Millionen Einwohnern.",
    "Sie liegt an der Seine und ist bekannt für den Eiffelturm, den Louvre und viele Cafés.",
    "Im Frühling blühen die Kastanien entlang der Boulevards, und im Sommer sitzen die Leute abends draußen am Fluss.",
    "Wer mit der Metro fährt, kommt schnell von einem Viertel ins nächste, und fast überall gibt es eine Bäckerei.",
    "Und zum Schluss noch ein Tipp: Wer früh am Morgen zum Eiffelturm geht, hat ihn fast für sich allein.",
]


def say_all(sc: Sidecar, sentences: list[str]) -> int:
    since = sc.mark()
    for i, t in enumerate(sentences):
        sc.send(cmd="say", text=t, first=i == 0)
    return since


def p11_session(out: Path, echo: float, wavs: dict, report: dict, checks: dict, only: set | None = None,
                phase: str = "p11", aec: str | None = None) -> None:
    """Scenarios 1-3 at one echo strength: a long answer stays whole, a real interruption stops it,
    a "mhm" over it does not. Phase 12 adds: nothing of the voice becomes a transcript, the stop is
    within 1 s at every strength, and (5) an answer that takes up the voice's words is kept."""
    p12 = phase == "p12"
    tag = f"echo{int(echo * 10):02d}" + (f"-aec-{aec}" if aec else "")
    if aec:
        os.environ["XOOL_AEC"] = aec
    else:
        os.environ.pop("XOOL_AEC", None)
    sc = Sidecar(["--echo-gain", str(echo), "--pause", "0.9"])
    r: dict = {"echo_gain": echo}
    report[tag] = r

    def want(n: int) -> bool:
        return only is None or n in only

    def complete(text: str) -> bool:
        return "eiffelturm" in text.lower().replace("eiffeltum", "eiffelturm") and "allein" in text.lower()

    def speak_long() -> int:
        since = say_all(sc, LONG_ANSWER)
        sc.wait("speaking", since, timeout=10, where=lambda e: e.get("on"))
        return since

    def save_and_read(since: int, name: str) -> str:
        sc.send(cmd="save_out", path=str(out / f"{phase}-{tag}-{name}-out.wav"))
        sc.wait("saved", since, timeout=10)
        return transcribe_wav(out / f"{phase}-{tag}-{name}-out.wav")

    try:
        assert sc.wait("warm", timeout=180)[0], "the sidecar didn't get warm"
        sc.wait("bridges", timeout=300)
        sc.send(cmd="listen", mode="vad", barge_in=True, pause=0.9)
        sc.wait("status", timeout=5)

        if want(1):  # nobody talks: the long answer plays to its end, no matter how loud its own echo is
            since = speak_long()
            sc.wait("idle", since, timeout=90)
            r["1_barge_in_events"] = len(sc.find("barge_in", since))
            r["1_duck_events"] = len(sc.find("duck", since))
            r["1_output_heard_by_whisper"] = heard = save_and_read(since, "1-long")
            checks[f"{tag} 1 no barge-in while it talks alone"] = r["1_barge_in_events"] == 0
            checks[f"{tag} 1 the answer is complete (last sentence in the output WAV)"] = complete(heard)
            if p12:
                time.sleep(2.5)  # the echo's tail and anything it would have made of it
                r["1_transcripts_of_its_own_voice"] = [e.get("text") for _, e in sc.find("transcript", since) if e.get("text")]
                r["1_echo_events"] = [{k: e.get(k) for k in ("text", "verdict")} for _, e in sc.find("echo", since)]
                aecs = sc.find("aec", since)
                r["1_erle_db"] = aecs[-1][1].get("erle_db") if aecs else None
                checks[f"{tag} 1 nothing of its own voice becomes your sentence"] = not r["1_transcripts_of_its_own_voice"]
            time.sleep(1.5)

        if want(3):  # "mhm" and "ja, genau" over it: it carries on
            since = speak_long()
            time.sleep(2.5)
            sc.send(cmd="feed", path=str(wavs["mhm"]), delay=0.0)
            time.sleep(4.0)
            sc.send(cmd="feed", path=str(wavs["jagenau"]), delay=0.0)
            sc.wait("idle", since, timeout=90)
            r["3_barge_in_events"] = len(sc.find("barge_in", since))
            r["3_duck_events"] = len(sc.find("duck", since))
            r["3_transcripts_made_of_it"] = [e.get("text") for _, e in sc.find("transcript", since)]
            r["3_output_heard_by_whisper"] = heard3 = save_and_read(since, "3-mhm")
            checks[f"{tag} 3 'mhm' and 'ja genau' do not stop it"] = r["3_barge_in_events"] == 0
            checks[f"{tag} 3 ... and the answer is complete"] = complete(heard3)
            checks[f"{tag} 3 ... and they are no next question"] = not any(r["3_transcripts_made_of_it"])
            time.sleep(1.5)

        if want(2):  # a real interruption with words
            since = speak_long()
            time.sleep(3.0)
            sc.send(cmd="feed", path=str(wavs["interrupt"]), delay=0.0)
            t_feed = time.monotonic()
            t_b, b = sc.wait("barge_in", since, timeout=10)
            onset = voice_onset(wavs["interrupt"])
            checks[f"{tag} 2 a real interruption stops it"] = b is not None
            if b:
                ducks = [t for t, e in sc.find("duck", since) if e.get("on") and t >= t_feed]
                r["2_ms_from_voice_to_quieter"] = round((ducks[0] - t_feed - onset) * 1000) if ducks else None
                r["2_ms_from_voice_to_silence"] = round((t_b - t_feed - onset) * 1000)
                r["2_barge_in"] = {k: b.get(k) for k in ("ms_stop", "ms_total", "text")}
                # With 0.6 the room gives back the voice almost as loud as yours: volume cannot tell them apart,
                # only AEC could (docs/PLAN.md 8). So the 1 s promise is made for a normal echo (0.3 and below).
                if echo <= 0.31 or (p12 and aec != "off"):
                    checks[f"{tag} 2 stop within 1 s of the first word"] = r["2_ms_from_voice_to_silence"] < 1000
                else:
                    r["2_note"] = "echo this loud: stops, but not within 1 s (no echo cancellation); see docs/PLAN.md"
                    checks[f"{tag} 2 stop within 2.5 s of the first word (very loud echo)"] = r["2_ms_from_voice_to_silence"] < 2500
            t_tr, tr = sc.wait("transcript", since, timeout=30, where=lambda e: e.get("text"))
            r["2_followup_heard"] = tr.get("text") if tr else None
            checks[f"{tag} 2 what was said over it is the next question"] = bool(tr and "frage" in tr["text"].lower())
            checks[f"{tag} 2 ... from its first word on"] = bool(tr and tr["text"].lower().startswith(("stopp", "stop")))
            r["2_output_heard_by_whisper"] = save_and_read(since, "2-interrupt")
            time.sleep(1.5)

        if p12 and want(5):  # right after it speaks, an answer that takes up its words: yours, not echo
            since = speak_long()
            sc.wait("idle", since, timeout=90)
            sc.send(cmd="feed", path=str(wavs["takeup"]), delay=0.3)
            t_tr, tr = sc.wait("transcript", since, timeout=30, where=lambda e: e.get("text"))
            r["5_heard"] = tr.get("text") if tr else None
            r["5_echo_events"] = [{k: e.get(k) for k in ("text", "verdict")} for _, e in sc.find("echo", since)]
            checks[f"{tag} 5 an answer taking up its words is kept"] = bool(tr and "eiffelturm" in tr["text"].lower().replace(" ", ""))
        t0 = sc.events[0][0] if sc.events else 0
        r["events"] = [{"t": round(t - t0, 2), **e} for t, e in sc.events if e.get("ev") in ("duck", "barge_in", "transcript")]
    finally:
        sc.close()


def p11_thinking_pause(out: Path, wavs: dict, report: dict, checks: dict) -> None:
    """(4) "... Wetter und" - 1.2 s of thinking - "wie spät ist es?": one message, not two."""
    sc = Sidecar(["--pause", "0.9"])
    r: dict = {}
    report["4_thinking_pause"] = r
    try:
        assert sc.wait("warm", timeout=180)[0]
        sc.wait("bridges", timeout=300)
        sc.send(cmd="listen", mode="vad", barge_in=True, pause=0.9)
        sc.wait("status", timeout=5)
        since = sc.mark()
        sc.send(cmd="feed", path=str(wavs["pause"]), delay=0.2)
        sc.wait("transcript", since, timeout=40, where=lambda e: e.get("text"))
        time.sleep(3.0)  # a second message would have come by now
        trs = [e for _, e in sc.find("transcript", since) if e.get("text")]
        r["transcripts"] = [{"text": e["text"], "wait": e.get("wait")} for e in trs]
        checks["4 a 1.2 s pause after 'und' gives one message"] = len(trs) == 1
        checks["4 ... with both halves in it"] = bool(trs) and "wetter" in trs[0]["text"].lower() and "spät" in trs[0]["text"].lower()
        # for contrast, the same audio with the old fixed 0.5 s pause (the sidecar's own end rule, no adaptation)
        sc.send(cmd="listen", mode="vad", barge_in=True, pause=0.5)
    finally:
        sc.close()


def run_p11(out: Path, echoes: list[float], only: set | None = None) -> int:
    out.mkdir(parents=True, exist_ok=True)
    report: dict = {"p11": True, "checks": {}}
    checks = report["checks"]
    wavs = {
        "interrupt": say_wav("Stopp, warte mal kurz, ich habe eine andere Frage.", out / "p11-in-interrupt.wav", "Anna"),
        "mhm": say_wav("Mhm.", out / "p11-in-mhm.wav", "Anna"),
        "jagenau": say_wav("Ja, genau.", out / "p11-in-jagenau.wav", "Anna"),
    }
    part1 = say_wav("Ich wollte noch wissen, wie das Wetter morgen wird und", out / "p11-in-pause-1.wav", "Anna")
    part2 = say_wav("wie spät es eigentlich gerade ist?", out / "p11-in-pause-2.wav", "Anna")
    wavs["pause"] = concat_wavs([part1, part2], out / "p11-in-pause.wav", gap_after_first=1.2)
    for g in echoes:
        p11_session(out, g, wavs, report, checks, only)
    if only is None or 4 in only:
        p11_thinking_pause(out, wavs, report, checks)
    ok = all(checks.values())
    (out / "p11-report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False))
    print(json.dumps(report, indent=2, ensure_ascii=False))
    print("\n".join(f"{'OK  ' if v else 'FAIL'} {k}" for k, v in checks.items()))
    return 0 if ok else 1


def run_p12(out: Path, echoes: list[float], only: set | None = None) -> int:
    """Phase 12: echo cancellation and the text-level echo filter, with a room echo (delay and reverb)."""
    out.mkdir(parents=True, exist_ok=True)
    report: dict = {"p12": True, "checks": {}}
    checks = report["checks"]
    wavs = {
        "interrupt": say_wav("Stopp, warte mal kurz, ich habe eine andere Frage.", out / "p12-in-interrupt.wav", "Anna"),
        "mhm": say_wav("Mhm.", out / "p12-in-mhm.wav", "Anna"),
        "jagenau": say_wav("Ja, genau.", out / "p12-in-jagenau.wav", "Anna"),
        "takeup": say_wav("Ja, erzähl mir mehr über den Eiffelturm.", out / "p12-in-takeup.wav", "Anna"),
    }
    for g in echoes:
        p11_session(out, g, wavs, report, checks, only, phase="p12")
    # For contrast: the loud echo without echo cancellation (text filter only). Reported, not a check.
    contrast: dict = {}
    p11_session(out, 0.6, wavs, report, contrast, {1}, phase="p12", aec="off")
    report["contrast_without_aec"] = contrast
    os.environ.pop("XOOL_AEC", None)
    ok = all(checks.values())
    (out / "p12-report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False))
    print(json.dumps(report, indent=2, ensure_ascii=False))
    print("\n".join(f"{'OK  ' if v else 'FAIL'} {k}" for k, v in checks.items()))
    return 0 if ok else 1


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(ROOT / "docs" / "voice-e2e"))
    ap.add_argument("--model", default="gemma4:12b")
    ap.add_argument("--p11", action="store_true", help="Phase 11: no barge-in on echo, real interruption, 'mhm', thinking pause")
    ap.add_argument("--echo-gain", type=float, nargs="*", default=[0.3, 0.6], help="with --p11: echo strengths to try")
    ap.add_argument("--only", type=int, nargs="*", help="with --p11/--p12: just these scenarios (1 long answer, 2 interruption, 3 mhm, 4 thinking pause, 5 taking up its words)")
    ap.add_argument("--p12", action="store_true", help="Phase 12: echo cancellation, nothing of the voice heard as yours (room echo 0.3/0.6/0.9)")
    a = ap.parse_args()
    out = Path(a.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    if a.p11:
        return run_p11(out, a.echo_gain, set(a.only) if a.only else None)
    if a.p12:
        return run_p12(out, a.echo_gain if a.echo_gain != [0.3, 0.6] else [0.3, 0.6, 0.9], set(a.only) if a.only else None)
    report: dict = {"model": a.model, "turns": [], "checks": {}}
    checks = report["checks"]

    # input WAVs, spoken by macOS's own voices
    wavs = {
        "wissen": say_wav("Jarvis, wie heißt die Hauptstadt von Frankreich und was ist dort besonders bekannt?", out / "in-wissen.wav"),
        "web": say_wav("Jarvis, such mir bitte im Internet die aktuellen Nachrichten zu Apple.", out / "in-web.wav", "Anna"),
        "interrupt": say_wav("Stopp, warte mal kurz, ich habe eine andere Frage.", out / "in-interrupt.wav", "Anna"),
        "nicht-gemeint": say_wav("Schatz, kannst du bitte den Tisch decken, das Essen ist gleich fertig.", out / "in-nicht-gemeint.wav", "Anna"),
    }

    sc = Sidecar(["--echo-gain", "0.15", "--pause", "0.5"])
    try:
        t, _ = sc.wait("warm", timeout=180)
        assert t, "the sidecar didn't get warm"
        sc.wait("bridges", timeout=300)
        sc.send(cmd="listen", mode="vad", barge_in=True, pause=0.5)
        sc.wait("status", timeout=5)

        # 1. an ordinary question
        r = run_turn(sc, wavs["wissen"], a.model, out, "1-wissen")
        report["turns"].append(r)
        heard_ok = "frankreich" in r.get("heard", "").lower()
        spoken = transcribe_wav(out / "1-wissen-out.wav") if (out / "1-wissen-out.wav").exists() else ""
        r["output_heard_by_whisper"] = spoken
        checks["1 question heard"] = heard_ok
        checks["1 route is knowledge, no tools"] = r.get("route") == "wissen" and r.get("tools") is False
        checks["1 answer audible (Paris in the output WAV)"] = "paris" in spoken.lower()
        checks["1 no markdown spoken"] = not re.search(r"[*#`]", spoken)

        # 2. the web
        r = run_turn(sc, wavs["web"], a.model, out, "2-web")
        report["turns"].append(r)
        checks["2 route is web"] = r.get("route") == "web" and r.get("tools") is True
        checks["2 bridge phrase announces the search"] = r.get("bridge") in PHRASES["websuche"]
        spoken2 = transcribe_wav(out / "2-web-out.wav") if (out / "2-web-out.wav").exists() else ""
        r["output_heard_by_whisper"] = spoken2

        # 3a. no self-interruption: a long answer with echo in the microphone and nobody talking
        since = sc.mark()
        long_text = ("Hier ist eine längere Antwort, damit man hört, dass ich mich nicht selbst unterbreche. "
                     "Die Hauptstadt von Frankreich ist Paris, eine Stadt mit über zwei Millionen Einwohnern. "
                     "Sie liegt an der Seine und ist bekannt für den Eiffelturm, den Louvre und viele Cafés.")
        for i, s in enumerate(re.split(r"(?<=[.!?])\s+", long_text)):
            sc.send(cmd="say", text=s, first=i == 0)
        sc.wait("idle", since, timeout=60)
        selfb = sc.find("barge_in", since)
        checks["3a no self barge-in with echo in the microphone"] = not selfb
        report["echo_g_learned"] = None

        # 3b. barge-in: it speaks, you talk over it
        since = sc.mark()
        for i, s in enumerate(re.split(r"(?<=[.!?])\s+", long_text + " Und noch ein Satz, der nie zu Ende gesprochen wird, weil jemand dazwischen redet.")):
            sc.send(cmd="say", text=s, first=i == 0)
        sc.wait("speaking", since, timeout=10, where=lambda e: e.get("on"))
        time.sleep(2.0)
        sc.send(cmd="feed", path=str(wavs["interrupt"]), delay=0.0)
        t_feed = time.monotonic()
        t_b, b = sc.wait("barge_in", since, timeout=10)
        onset = voice_onset(wavs["interrupt"])
        checks["3b barge-in detected"] = b is not None
        if b:
            report["barge_in"] = {"ms_from_voice_onset_to_silence": round((t_b - t_feed - onset) * 1000), "wav_onset_ms": round(onset * 1000), **{k: b[k] for k in ("ms_stop", "ms_total")}}
            checks["3b stop took < 150 ms after the decision"] = b["ms_stop"] < 150
        sc.wait("idle", since, timeout=10)
        sc.send(cmd="save_out", path=str(out / "3b-bargein-out.wav"))
        sc.wait("saved", since, timeout=10)
        full = wav_seconds(out / "3a-dummy.wav") if False else None
        t_tr, tr = sc.wait("transcript", since, timeout=30, where=lambda e: e.get("text"))
        report["barge_in_followup_heard"] = tr.get("text") if tr else None
        checks["3b what was said over it is heard"] = bool(tr and "frage" in tr["text"].lower())

        # 4. a sentence not meant for it
        r = run_turn_heard_only(sc, wavs["nicht-gemeint"])
        report["turns"].append(r)
        checks["4 'not meant for Jarvis': no name in the sentence"] = r.get("named") is False

        report["bridge_library"] = {"phrases": len({p for g in PHRASES.values() for p in g}), "groups": len(PHRASES)}
        ok = all(checks.values())
    finally:
        sc.close()
    (out / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False))
    print(json.dumps(report, indent=2, ensure_ascii=False))
    print("\n".join(f"{'OK  ' if v else 'FAIL'} {k}" for k, v in checks.items()))
    return 0 if ok else 1


def run_turn_heard_only(sc: Sidecar, wav: Path) -> dict:
    since = sc.mark()
    sc.send(cmd="feed", path=str(wav), delay=0.2)
    t, tr = sc.wait("transcript", since, timeout=60, where=lambda e: e.get("text"))
    return {"tag": "4-nicht-gemeint", "heard": tr and tr["text"], "named": tr and tr.get("named"), "route": tr and tr.get("route")}


if __name__ == "__main__":
    sys.exit(main())
