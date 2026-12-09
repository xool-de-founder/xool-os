"""The rules of a conversation, as plain functions (no audio, no models), so they can be tested.

  end_wait(text, base)           how long a pause must last before it ends your sentence
  classify_overlap(text, spoken) somebody is talking over the voice: a real interruption, a "mhm", or just our own echo?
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
    if len(toks) == 1:
        return "interrupt" if toks[0] in STOP_COMMANDS and toks[0] in novel else "short"
    content = [t for t in own if t not in _STOP and len(t) >= 3]
    if len(own) >= 2 and content:
        return "interrupt"
    if len(own) == 1 and own[0] in STOP_COMMANDS and len(toks) >= 2:
        return "interrupt"
    return "echo"
