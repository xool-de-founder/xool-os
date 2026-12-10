"""Stand-ins for the speakers and the microphone, for tests without a sound card.

`NullPlayer` plays nothing but takes the time the audio would take, and can
keep a recording of what would have been heard (the "output WAV").
`FakeMic` is a microphone that hears silence, plus any WAV file you inject at
a time you choose, plus (optionally) an echo of what the player is saying, so
barge-in and the echo gate can be tested the way a room would test them.
"""

from __future__ import annotations

import queue
import threading
import time
import wave

import numpy as np

from .audio import resample, stamp
from .vad import CHUNK, CHUNK_SEC, SAMPLE_RATE


class NullPlayer:
    def __init__(self, sample_rate: int, record: bool = False):
        self.sample_rate = sample_rate
        self._until = 0.0
        self.last_sound = 0.0
        self.played_seconds = 0.0
        self.record = record
        self.t0 = time.monotonic()
        self._segs: list[list] = []  # [start, audio]  (monotonic seconds, float32)
        self._lock = threading.Lock()
        self.gain = 1.0
        self._gain_log: list[tuple[float, float]] = [(0.0, 1.0)]  # (monotonic time, gain) – ducking, for echo and recording

    def set_gain(self, gain: float) -> None:
        self.gain = float(gain)
        self._gain_log.append((time.monotonic(), self.gain))

    def _gain_at(self, t: float) -> float:
        g = 1.0
        for when, value in self._gain_log:
            if when <= t:
                g = value
            else:
                break
        return g

    def play(self, audio, on_start=None):
        now = time.monotonic()
        start = max(now, self._until)
        self._until = start + len(audio) / self.sample_rate
        self.played_seconds += len(audio) / self.sample_rate
        with self._lock:
            self._segs.append([start, np.asarray(audio, np.float32)])
        if on_start:
            if start > now:
                threading.Timer(start - now, on_start).start()
            else:
                on_start()

    def stop(self):
        now = time.monotonic()
        self._until = 0.0
        self.set_gain(1.0)
        with self._lock:
            for seg in self._segs:
                keep = int(max(0.0, now - seg[0]) * self.sample_rate)
                if keep < len(seg[1]):
                    seg[1] = seg[1][:keep]

    @property
    def busy(self) -> bool:
        return time.monotonic() < self._until

    @property
    def level(self) -> float:
        a = self.block(time.monotonic() - 0.032, 0.032)
        self.last_sound = time.monotonic() if len(a) and float(np.abs(a).max()) > 1e-4 else self.last_sound
        return float(np.sqrt(np.mean(a ** 2))) if len(a) else 0.0

    def block(self, t_start: float, seconds: float) -> np.ndarray:
        """What was playing in the window [t_start, t_start+seconds), at the player's rate."""
        n = int(seconds * self.sample_rate)
        out = np.zeros(n, np.float32)
        with self._lock:
            for start, audio in self._segs:
                off = int((start - t_start) * self.sample_rate)
                lo, hi = max(0, off), min(n, off + len(audio))
                if hi > lo:
                    out[lo:hi] += audio[lo - off:hi - off]
        return out * self._gain_at(t_start + seconds / 2)

    # The echo canceller's reference, on one fixed 16 kHz grid (anchored at t0): consecutive reads line up
    # sample for sample, as a real stream of samples does.
    def ref_index(self, t: float) -> int:
        return int(round((t - self.t0) * SAMPLE_RATE))

    def _seg16(self, audio: np.ndarray) -> np.ndarray:
        key = (id(audio), len(audio))
        cache = self.__dict__.setdefault("_cache16", {})
        if key not in cache:
            cache[key] = resample(audio, self.sample_rate, SAMPLE_RATE).astype(np.float32)
        return cache[key]

    def reference_at(self, index: int, n: int) -> np.ndarray:
        out = np.zeros(n, np.float32)
        with self._lock:
            segs = [(s, a) for s, a in self._segs if len(a)]
        for start, audio in segs:
            a16 = self._seg16(audio)
            off = int(round((start - self.t0) * SAMPLE_RATE)) - index
            lo, hi = max(0, off), min(n, off + len(a16))
            if hi > lo:
                out[lo:hi] += a16[lo - off:hi - off]
        return out * self._gain_at(self.t0 + (index + n / 2) / SAMPLE_RATE)

    def reference(self, t: float, n: int) -> np.ndarray:
        """What would have left the speakers from monotonic time t on, n samples at 16 kHz."""
        return self.reference_at(self.ref_index(t), n)

    def first_sound_at(self) -> float | None:
        with self._lock:
            return min((s[0] for s in self._segs if len(s[1])), default=None)

    def save(self, path: str, since: float | None = None) -> float:
        """The recording as a WAV; returns its length in seconds."""
        with self._lock:
            segs = [(s, a) for s, a in self._segs if len(a)]
        if not segs:
            audio = np.zeros(0, np.float32)
        else:
            t0 = since if since is not None else min(s for s, _ in segs)
            end = max(s + len(a) / self.sample_rate for s, a in segs)
            audio = np.zeros(int((end - t0) * self.sample_rate) + 1, np.float32)
            for s, a in segs:
                off = max(0, int((s - t0) * self.sample_rate))
                audio[off:off + len(a)] += a[: max(0, len(audio) - off)]
            # The ducking that was applied while it played.
            block = max(1, int(0.02 * self.sample_rate))
            for i in range(0, len(audio), block):
                g = self._gain_at(t0 + i / self.sample_rate)
                if g != 1.0:
                    audio[i:i + block] *= g
        with wave.open(path, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(self.sample_rate)
            w.writeframes((np.clip(audio, -1, 1) * 32767).astype(np.int16).tobytes())
        return len(audio) / self.sample_rate


def room_impulse(delay: float = 0.09, reverb: float = 0.12, seed: int = 7) -> np.ndarray:
    """A small room as the microphone hears the speakers: a delay, then a decaying tail of reflections."""
    rng = np.random.default_rng(seed)
    d, r = int(delay * SAMPLE_RATE), int(reverb * SAMPLE_RATE)
    h = np.zeros(d + r, np.float32)
    h[d] = 1.0
    h[d:] += (rng.standard_normal(r) * np.exp(-np.arange(r) / (0.03 * SAMPLE_RATE)) * 0.16).astype(np.float32)
    return h


class FakeMic:
    """A microphone with no hardware: silence, injected WAVs, and the room's echo (delayed, with reverb)."""

    def __init__(self, player=None, echo_gain: float = 0.0, noise: float = 4.0):
        self.room = room_impulse()
        self._ref_idx: int | None = None
        self._t0: float | None = None
        self._k = 0
        self.chunks: queue.Queue[np.ndarray] = queue.Queue()
        self.player = player
        self.echo_gain = echo_gain
        self.noise = noise
        self._inject: list[tuple[float, np.ndarray]] = []  # (due, int16 16k audio)
        self._active: np.ndarray | None = None
        self._pos = 0
        self._run = threading.Event()
        self._thread: threading.Thread | None = None
        self.injected_at: float | None = None
        self._rng = np.random.default_rng(1)
        self._lock = threading.Lock()

    def inject(self, audio16k: np.ndarray, delay: float = 0.0) -> float:
        due = time.monotonic() + delay
        with self._lock:
            self._inject.append((due, audio16k.astype(np.int16)))
        return due

    def start(self) -> None:
        self._run.set()
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._thread.start()

    def _loop(self) -> None:
        nxt = time.monotonic()
        while self._run.is_set():
            nxt += CHUNK_SEC
            now = time.monotonic()
            if nxt > now:
                time.sleep(nxt - now)
            chunk = (self._rng.standard_normal(CHUNK) * self.noise).astype(np.float32)
            with self._lock:
                if self._active is None and self._inject and self._inject[0][0] <= time.monotonic():
                    self._active, self._pos = self._inject.pop(0)[1], 0
                    self.injected_at = time.monotonic()
                if self._active is not None:
                    part = self._active[self._pos:self._pos + CHUNK].astype(np.float32)
                    chunk[: len(part)] += part
                    self._pos += CHUNK
                    if self._pos >= len(self._active):
                        self._active = None
            # Stamped like a sound card does: by the sample clock, not by when this thread got to run.
            if self._t0 is None:
                self._t0 = time.monotonic() - CHUNK_SEC
            t_chunk = self._t0 + self._k * CHUNK_SEC
            self._k += 1
            if self.echo_gain > 0 and self.player is not None:
                # The room hears the speakers as one continuous stream of samples.
                if self._ref_idx is None:
                    self._ref_idx = self.player.ref_index(t_chunk)
                idx, self._ref_idx = self._ref_idx, self._ref_idx + CHUNK
                L = len(self.room)
                far = self.player.reference_at(idx - (L - 1), CHUNK + L - 1)
                if float(np.abs(far).max()) > 0:
                    echo16 = np.convolve(far, self.room, mode="valid")[:CHUNK]
                    chunk[: len(echo16)] += echo16 * 32768.0 * self.echo_gain
            self.chunks.put(stamp(np.clip(chunk, -32768, 32767).astype(np.int16), t_chunk))

    def close(self) -> None:
        self._run.clear()
        if self._thread is not None:
            self._thread.join(timeout=1)
