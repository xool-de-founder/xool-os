"""The rules of a conversation, as plain functions (no audio, no models), so they can be tested.

  end_wait(text, base)           how long a pause must last before it ends your sentence
  classify_overlap(text, spoken) somebody is talking over the voice: a real interruption, a "mhm", or just our own echo?
  strip_echo(text, spoken)       a sentence heard while (or just after) the voice spoke: how much of it is the voice itself?
"""

from __future__ import annotations

import re
import unicodedata
from difflib import SequenceMatcher

# -- how long to wait at the end of a sentence --------------------------------------------------

#: Words a finished sentence does not end on: after one of these you are still thinking.
OPEN_WORDS = {
    "und", "also", "äh", "ähm", "ehm", "eh", "öhm", "hm", "hmm", "weil", "dass", "daß", "aber", "oder", "denn", "wenn",
    "ob", "dann", "naja", "sondern", "damit", "sodass", "sozusagen", "quasi", "der", "die", "das", "ein", "eine", "einen",
    "einem", "einer", "zu", "mit", "von", "für", "auf", "bei", "nach", "über", "als", "dem", "den", "des", "im", "in",
    "an", "am", "zum", "zur", "ich", "wir", "wo", "wie", "was", "wer", "welche", "welcher",
}

#: Seconds of quiet that end a sentence, relative to the chosen base (Normal = 0.9 s):
#: an open ending waits twice as long (1.8 s), a clear question a little less (0.7 s).
OPEN_FACTOR = 2.0
QUESTION_FACTOR = 0.78


def _words(text: str) -> list[str]:
    return re.findall(r"[\wäöüÄÖÜß]+", text.lower())


def sentence_state(text: str) -> str:
    """"open" (still going), "question" or "closed" (a finished statement), from the text heard so far."""
    t = text.strip()
    if not t:
        return "closed"
    if t.endswith("?"):
        return "question"
    if t.endswith(("…", "...", ",", ";", ":", "-", "–")):
        return "open"
    words = _words(t)
    if not words:
        return "closed"
    if words[-1] in OPEN_WORDS:
        return "open"
    if not t.endswith((".", "!", "?")):
        return "open"  # Whisper puts no full stop where the sentence is not finished
    return "closed"


def end_wait(text: str, base: float = 0.9) -> float:
    """How long the quiet must last before this text counts as your finished sentence."""
    state = sentence_state(text)
    if state == "open":
        return min(2.6, base * OPEN_FACTOR)
    if state == "question":
        return max(0.35, base * QUESTION_FACTOR)
    return base


# -- somebody talks over the voice ---------------------------------------------------------------

#: Little sounds of listening: they never interrupt, and never become the next question.
BACKCHANNEL = {
    "mhm", "mhmm", "mmh", "mh", "hm", "hmm", "ja", "jo", "jep", "jup", "jaja", "okay", "ok", "okey", "genau", "aha", "ah",
    "oh", "ach", "stimmt", "klar", "gut", "richtig", "sicher", "ne", "nee", "na", "äh", "ähm", "ehm", "so", "super",
    "alles", "verstehe", "interessant", "wirklich", "echt", "danke", "bitte", "cool", "schön", "stark", "wow",
}

#: Words that mean "stop" even alone.
STOP_COMMANDS = {"stopp", "stop", "halt", "moment", "warte", "wart", "pause", "leise", "ruhe", "sei", "still"}

_STOP = {
    "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "und", "oder", "aber", "ich", "du",
    "er", "sie", "es", "wir", "ihr", "ist", "sind", "war", "hat", "haben", "bin", "bist", "wird", "wurde", "nicht", "mit",
    "von", "zu", "auf", "für", "im", "in", "an", "am", "um", "als", "auch", "noch", "mal", "nur", "dass", "wie", "was",
    "wer", "wo", "dann", "denn", "doch", "schon", "sich", "mir", "mich", "dir", "dich", "uns", "kann", "kannst", "will",
    "wenn", "weil", "bei", "nach", "aus", "so", "da", "hier", "dort", "man", "den", "zum", "zur", "vom", "beim",
}


def tokens(text: str) -> list[str]:
    text = unicodedata.normalize("NFC", text.lower())
    return re.findall(r"[\wäöüß]+", text)


def _close(a: str, b: str) -> bool:
    """Two words that are the same word as the ear hears it (case, ending, a wrong letter)."""
    if a == b:
        return True
    if min(len(a), len(b)) < 4:
        return False
    if abs(len(a) - len(b)) > 3:
        return False
    if a.startswith(b[:4]) and b.startswith(a[:4]):
        return True
    return SequenceMatcher(None, a, b).ratio() >= 0.8


def novel_tokens(heard: str, spoken: list[str]) -> list[str]:
    """What was heard that is not in what the voice has just been saying (its echo)."""
    known = {t for s in spoken for t in tokens(s)}
    out = []
    for tok in tokens(heard):
        if tok in known:
            continue
        if any(_close(tok, k) for k in known):
            continue
        out.append(tok)
    return out


def is_backchannel(text: str) -> bool:
    toks = tokens(text)
    return bool(toks) and len(toks) <= 4 and all(t in BACKCHANNEL for t in toks)


def echo_likeness(heard: str, spoken: list[str]) -> float:
    """How much of what was heard is, letter by letter, something the voice said (0..1). Catches the echo that
    Whisper hears a little wrong ("… wie man die Antwort auf den Schrauben kann" for "… dass ich mich nicht
    selbst unterbreche"): its words are new, its sound is not."""
    h = " ".join(tokens(heard))
    if len(h) < 8:
        return 0.0
    best = 0.0
    for s in spoken:
        t = " ".join(tokens(s))
        if not t:
            continue
        m = SequenceMatcher(None, h, t, autojunk=False)
        same = sum(b.size for b in m.get_matching_blocks() if b.size >= 4)
        best = max(best, same / len(h))
    return best


#: Above this, what was heard over the voice is taken for its echo (see echo_likeness).
ECHO_LIKE = 0.45


def classify_overlap(text: str, spoken: list[str]) -> str:
    """What was picked up while the voice was talking.

    "interrupt"   words of your own, at least two of them (or one word meaning stop): stop the voice
    "backchannel" "mhm", "ja", "okay": carry on
    "echo"        the voice's own words coming back through the microphone: carry on
    "short"       too little to tell: carry on
    """
    toks = tokens(text)
    if not toks:
        return "short"
    if is_backchannel(text):
        return "backchannel"
    novel = novel_tokens(text, spoken)
    own = [t for t in novel if t not in BACKCHANNEL]
    if len(toks) >= 3 and toks[0] not in STOP_COMMANDS and echo_likeness(text, spoken) >= ECHO_LIKE:
        return "echo"
    if len(toks) == 1:
        return "interrupt" if toks[0] in STOP_COMMANDS and toks[0] in novel else "short"
    content = [t for t in own if t not in _STOP and len(t) >= 3]
    if len(own) >= 2 and content:
        return "interrupt"
    if len(own) == 1 and own[0] in STOP_COMMANDS and len(toks) >= 2:
        return "interrupt"
    return "echo"


# -- the voice hearing itself ----------------------------------------------------------------------

#: Share of a sentence that, coming from the voice's own recent words, makes it the voice's echo.
ECHO_SHARE = 0.7


def _token_spans(text: str) -> list[tuple[str, int, int]]:
    text = unicodedata.normalize("NFC", text)
    return [(m.group(0).lower(), m.start(), m.end()) for m in re.finditer(r"[\wäöüßÄÖÜ]+", text)]


def _echo_cover(heard: list[str], spoken: list[str]) -> list[bool]:
    """Which heard tokens lie in a run (two words or more, in order) of something the voice said."""
    cover = [False] * len(heard)
    sentences = [tokens(s) for s in spoken if s.strip()]
    i = 0
    while i < len(heard):
        best = 0
        for sent in sentences:
            for j in range(len(sent)):
                k = 0
                while i + k < len(heard) and j + k < len(sent) and _close(heard[i + k], sent[j + k]):
                    k += 1
                best = max(best, k)
        if best >= 2 or (best == 1 and len(heard) == 1 and len(heard[0]) >= 4):
            for k in range(best):
                cover[i + k] = True
            i += best
        else:
            i += 1
    return cover


def strip_echo(text: str, spoken: list[str]) -> tuple[str, str]:
    """A sentence heard while the voice was speaking or just after: what of it is really yours?

    Returns (text, verdict):
      ("", "echo")       nearly all of it is a stretch of what the voice just said: drop it
      (rest, "trimmed")  it starts with the voice's words and goes on with yours: only yours
      (text, "own")      yours (also when it takes up the voice's words: "ja, spiel das erste Video ab")
    Single words in common don't count, only runs of two or more in the same order.
    """
    spans = _token_spans(text)
    if not spans or not spoken:
        return text, "own"
    heard = [t for t, _, _ in spans]
    cover = _echo_cover(heard, spoken)
    share = sum(cover) / len(heard)
    own = [t for t, c in zip(heard, cover) if not c]
    content = [t for t in own if t not in BACKCHANNEL and t not in _STOP and len(t) >= 3]
    if share >= ECHO_SHARE and len(content) < 2:
        return "", "echo"
    if len(heard) >= 4 and heard[0] not in STOP_COMMANDS and echo_likeness(text, spoken) >= 0.85:
        return "", "echo"  # the voice nearly word for word (answers that take up its words score ~0.7)
    lead = 0
    while lead < len(cover) and cover[lead]:
        lead += 1
    if lead >= 3 and lead < len(spans):
        rest_content = [t for t in heard[lead:] if t not in BACKCHANNEL and t not in _STOP and len(t) >= 3]
        if len(rest_content) >= 2:
            return text[spans[lead][1]:].strip(), "trimmed"
    return text, "own"
