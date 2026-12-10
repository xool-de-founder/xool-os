"""Microphone input and gap-free speaker output (sounddevice / PortAudio)."""

from __future__ import annotations

import queue
import threading
import time
from collections import deque
from typing import Callable

import numpy as np

from .vad import CHUNK, SAMPLE_RATE


def resample(audio: np.ndarray, src_rate: int, dst_rate: int) -> np.ndarray:
    if src_rate == dst_rate or len(audio) == 0:
        return audio
    n = int(round(len(audio) * dst_rate / src_rate))
    x_old = np.linspace(0.0, 1.0, num=len(audio), endpoint=False)
    x_new = np.linspace(0.0, 1.0, num=n, endpoint=False)
    return np.interp(x_new, x_old, audio).astype(audio.dtype)


class Stamped(np.ndarray):
    """A microphone chunk that knows when its first sample reached the microphone (time.monotonic)."""

    t: float = 0.0


def stamp(chunk: np.ndarray, t: float) -> np.ndarray:
    out = chunk.view(Stamped)
    out.t = t
    return out


class RefBuffer:
    """What the speakers played, at 16 kHz, on the time.monotonic() clock: the echo canceller's reference."""

    def __init__(self, seconds: float = 8.0):
        self.n = int(seconds * SAMPLE_RATE)
        self.buf = np.zeros(self.n, np.float32)
        self.t0 = time.monotonic()
        self._lock = threading.Lock()
        self.written_to = 0  # absolute sample index just past the last write

    def write(self, t: float, audio16k: np.ndarray) -> None:
        start = int(round((t - self.t0) * SAMPLE_RATE))
        with self._lock:
            # Silence between what was written last and this block (the stream has been quiet or late).
            gap_from = max(self.written_to, start - self.n)
            if start > gap_from:
                self.buf[np.arange(gap_from, start) % self.n] = 0.0
            idx = (np.arange(start, start + len(audio16k))) % self.n
            self.buf[idx] = audio16k
            self.written_to = max(self.written_to, start + len(audio16k))

    def index_of(self, t: float) -> int:
        return int(round((t - self.t0) * SAMPLE_RATE))

    def read(self, t: float, n: int) -> np.ndarray:
        return self.read_at(self.index_of(t), n)

    def read_at(self, start: int, n: int) -> np.ndarray:
        with self._lock:
            out = self.buf[np.arange(start, start + n) % self.n].copy()
            # Not written yet (the future) or overwritten long ago (older than the ring): silence.
            lo, hi = max(start, self.written_to - self.n), min(start + n, self.written_to)
            mask = np.zeros(n, bool)
            if hi > lo:
                mask[lo - start:hi - start] = True
            out[~mask] = 0.0
        return out


class Player:
    """Plays queued audio chunks back to back. stop() silences it at once (for barge-in)."""

    def __init__(self, sample_rate: int, device=None):
        import sounddevice as sd

        self.sample_rate = sample_rate
        self._segments: deque[list] = deque()  # [audio, pos, on_start]
        self._lock = threading.Lock()
        self.last_sound = 0.0
        self.level = 0.0  # RMS of what was last sent to the speakers (for the echo gate)
        self.gain = 1.0  # ducking: 1.0 normal, lower while somebody might be talking over us
        self._gain_now = 1.0
        self.ref = RefBuffer()
        self._stream = sd.OutputStream(
            samplerate=sample_rate, channels=1, dtype="float32",
            callback=self._callback, device=device, latency="low", blocksize=0,
        )
        self._stream.start()

    def _callback(self, outdata, frames, ptime, _status):
        out = outdata[:, 0]
        filled = 0
        with self._lock:
            while filled < frames and self._segments:
                seg = self._segments[0]
                audio, pos, on_start = seg
                if pos == 0 and on_start is not None:
                    seg[2] = None
                    try:
                        on_start()
                    except Exception:
                        pass
                n = min(frames - filled, len(audio) - pos)
                out[filled:filled + n] = audio[pos:pos + n]
                filled += n
                seg[1] = pos + n
                if seg[1] >= len(audio):
                    self._segments.popleft()
        # Ducking: ramp to the target gain within this block (no clicks).
        if self._gain_now != self.gain and filled:
            ramp = np.linspace(self._gain_now, self.gain, filled, dtype=np.float32)
            out[:filled] *= ramp
            self._gain_now = self.gain
        elif self._gain_now != 1.0 and filled:
            out[:filled] *= self._gain_now
        if filled < frames:
            out[filled:] = 0.0
        if filled:
            self.last_sound = time.monotonic()
            self.level = float(np.sqrt(np.mean(out[:filled] ** 2)))
        else:
            self.level = 0.0
        # The reference for the echo canceller: what leaves the speakers, and when (output latency included).
        try:
            ahead = float(ptime.outputBufferDacTime - ptime.currentTime)
            if not (0.0 <= ahead < 1.0):
                ahead = float(self._stream.latency)
        except Exception:
            ahead = 0.0
        try:
            self.ref.write(time.monotonic() + ahead, resample(out.copy(), self.sample_rate, SAMPLE_RATE))
        except Exception:
            pass

    def reference(self, t: float, n: int) -> np.ndarray:
        """What the speakers played from monotonic time t on, n samples at 16 kHz."""
        return self.ref.read(t, n)

    def ref_index(self, t: float) -> int:
        """The sample on the reference's 16 kHz timeline that was playing at monotonic time t."""
        return self.ref.index_of(t)

    def reference_at(self, index: int, n: int) -> np.ndarray:
        return self.ref.read_at(index, n)

    def play(self, audio: np.ndarray, on_start: Callable[[], None] | None = None) -> None:
        if len(audio) == 0:
            return
        with self._lock:
            self._segments.append([audio.astype(np.float32), 0, on_start])

    def set_gain(self, gain: float) -> None:
        self.gain = float(gain)

    def stop(self) -> None:
        with self._lock:
            self._segments.clear()
        self.gain = 1.0
        self._gain_now = 1.0

    @property
    def busy(self) -> bool:
        with self._lock:
            return bool(self._segments)

    def wait(self, timeout: float = 60) -> None:
        end = time.monotonic() + timeout
        while self.busy and time.monotonic() < end:
            time.sleep(0.02)

    def close(self) -> None:
        self._stream.stop()
        self._stream.close()


class Microphone:
    """Delivers 32 ms int16 chunks at 16 kHz through a queue."""

    def __init__(self, device=None):
        import sounddevice as sd

        self.chunks: queue.Queue[np.ndarray] = queue.Queue()
        self._stream = sd.InputStream(
            samplerate=SAMPLE_RATE, channels=1, dtype="int16", blocksize=CHUNK,
            callback=self._callback, device=device, latency="low",
        )

    def _callback(self, indata, frames, ptime, _status):
        try:
            back = float(ptime.currentTime - ptime.inputBufferAdcTime)
            if not (0.0 <= back < 1.0):
                back = float(self._stream.latency) + frames / SAMPLE_RATE
        except Exception:
            back = frames / SAMPLE_RATE
        self.chunks.put(stamp(indata[:, 0].copy(), time.monotonic() - back))

    def start(self) -> None:
        self._stream.start()

    def close(self) -> None:
        self._stream.stop()
        self._stream.close()
