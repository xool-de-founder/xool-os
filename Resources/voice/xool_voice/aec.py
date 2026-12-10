"""Echo cancellation: take what the speakers played out of what the microphone heard.

The player knows exactly what it sent to the speakers (`reference(t, n)`), so the
echo can be predicted and subtracted, the way video calls do it. Two engines:

* `NlmsAec` (always there, numpy only): a partitioned-block frequency-domain
  adaptive filter (the classic PBFDAF/MDF design) that learns the room — the
  delay to the microphone and its reverberation, up to `TAIL` seconds — with a
  double-talk guard (it does not learn while you talk over the voice) and a
  residual gate for what the filter could not model.
* `WebRtcAec` (only when the `livekit` package is installed and `XOOL_AEC=webrtc`):
  WebRTC's AEC3, through `livekit.rtc.AudioProcessingModule`.

`make_aec()` picks one (`XOOL_AEC` = numpy | webrtc | off).
Both work on 16 kHz int16 chunks of the VAD's size and keep the chunk size.
"""

from __future__ import annotations

import os

import numpy as np

from .vad import SAMPLE_RATE

#: Block of the adaptive filter (16 ms) and how much room it models (delay + reverb).
BLOCK = 256
TAIL = 0.384
#: The reference is fetched this much earlier than the microphone chunk: slack for clocks
#: that are a little off (the filter is causal and cannot model a negative delay).
SLACK = 0.02


class NlmsAec:
    name = "numpy-pbfdaf"

    def __init__(self, tail: float = TAIL, mu: float = 1.0):
        self.B = BLOCK
        self.P = max(1, int(round(tail * SAMPLE_RATE / BLOCK)))
        self.N = 2 * BLOCK
        self.K = self.N // 2 + 1
        self.mu = mu
        self.reset()

    def reset(self) -> None:
        self.W = np.zeros((self.P, self.K), np.complex128)  # filter, one partition per block of delay
        self.X = np.zeros((self.P, self.K), np.complex128)  # spectra of the last P far blocks
        self.prev_far = np.zeros(self.B)
        self.far_pow = np.zeros(self.P)
        self.pX = np.full(self.K, 1e-6)  # per-bin power of the far signal (normalisation)
        self.erl = 2.0  # how loud the echo is relative to the far signal (learned)
        self.res = 1.0  # what the filter usually leaves over (learned)
        self.dt_hold = 0  # blocks left of "you are talking": no learning
        self.far_hold = 0  # blocks left of "the voice was playing"
        # Measurements: energy in and out while only the voice played (ERLE).
        self.e_in = 0.0
        self.e_out = 0.0
        self.blocks = 0

    #: Blocks of learning (16 ms each, only while the voice plays) before the filter counts as knowing the room.
    CONVERGED_AFTER = 90

    @property
    def converged(self) -> bool:
        return self.blocks >= self.CONVERGED_AFTER

    def save(self, path) -> None:
        """Keep what was learned about the room: the next start is quiet from its first word."""
        np.savez(path, W=self.W, erl=self.erl, res=self.res, P=self.P)

    def load(self, path) -> bool:
        try:
            z = np.load(path)
            if int(z["P"]) != self.P or z["W"].shape != self.W.shape:
                return False
            self.W = z["W"].astype(np.complex128)
            self.erl, self.res = float(z["erl"]), float(z["res"])
            self.blocks = self.CONVERGED_AFTER // 2  # a head start, not trust: the room may have changed
            return True
        except Exception:
            return False

    @property
    def erle_db(self) -> float:
        """How much quieter the echo got (dB), over the blocks where only the voice played."""
        if self.e_in <= 0 or self.e_out <= 0:
            return 0.0
        return float(10 * np.log10(self.e_in / self.e_out))

    def process(self, near: np.ndarray, far: np.ndarray) -> np.ndarray:
        """near: int16 microphone chunk; far: float reference (-1..1), same length. Returns int16."""
        n = len(near)
        out = np.empty(n, np.float64)
        d_all = near.astype(np.float64) / 32768.0
        f_all = np.asarray(far, np.float64)
        if len(f_all) < n:
            f_all = np.pad(f_all, (0, n - len(f_all)))
        for i in range(0, n, self.B):
            d = d_all[i:i + self.B]
            f = f_all[i:i + self.B]
            if len(d) < self.B:  # a chunk that is not a multiple of the block: pass the rest through
                out[i:] = d
                break
            out[i:i + self.B] = self._block(d, f)
        return np.clip(out * 32768.0, -32768, 32767).astype(np.int16)

    def _block(self, d: np.ndarray, f: np.ndarray) -> np.ndarray:
        B = self.B
        x = np.concatenate([self.prev_far, f])
        self.prev_far = f.copy()
        Xn = np.fft.rfft(x)
        self.X = np.roll(self.X, 1, axis=0)
        self.X[0] = Xn
        Y = np.sum(self.X * self.W, axis=0)
        y = np.fft.irfft(Y, self.N)[B:]
        e = d - y

        p_far = float(np.mean(f * f))
        # The echo in this block comes from anywhere in the filter's window: compare with the loudest
        # far block of that window, not just this one (words end, their echo does not end with them).
        self.far_pow = np.roll(self.far_pow, 1)
        self.far_pow[0] = p_far
        p_win = float(self.far_pow.max())
        p_near = float(np.mean(d * d))
        p_err = float(np.mean(e * e))
        p_y = float(np.mean(y * y))
        far_on = p_win > 1e-7
        self.far_hold = 25 if far_on else max(0, self.far_hold - 1)  # 0.4 s after the voice stops: its reverb

        # You talking over the voice: the microphone is far louder than the echo could be.
        # Two signs of you talking: the microphone louder than the echo could be, or (once the filter has
        # learned the room) far more left over than it usually leaves — your voice is what it cannot predict.
        loud = p_near > 2.0 * self.erl * p_win + 1e-7 and p_err > 0.5 * p_near
        surprise = self.blocks > 40 and p_err > 6.0 * self.res + 2e-7
        if far_on and (loud or surprise):
            self.dt_hold = 10  # 160 ms
        elif self.dt_hold:
            self.dt_hold -= 1
        if far_on and self.dt_hold:
            # What it "usually leaves over" creeps up while it holds still, so a residual estimate that has got
            # too small cannot freeze learning for good (everything would look like you talking, forever).
            self.res *= 1.03

        if far_on and not self.dt_hold:
            ratio = p_near / p_win
            # Slow and symmetric: a block where the far voice is loud but its echo has not arrived yet
            # must not make the room look silent (then everything would look like double talk).
            self.erl = 0.98 * self.erl + 0.02 * ratio
            self.res = 0.95 * self.res + 0.05 * p_err
            self.erl = float(np.clip(self.erl, 1e-4, 4.0))
            # Learn: normalised gradient step per bin, constrained to a causal filter.
            # Normalised by the far energy the whole filter sees, per bin: robust when the voice starts
            # abruptly after silence (a smoothed estimate would still be small and the step huge).
            px = np.sum(np.abs(self.X) ** 2, axis=0)
            norm = px + 0.01 * float(np.mean(px)) + 1e-6 * self.N
            # Robust step: a block that leaves far more over than usual (a voice the guard missed) moves the
            # filter only a little, so talking over the voice cannot teach it your voice.
            robust = min(1.0, float(np.sqrt(4.0 * self.res / (p_err + 1e-12)))) if self.blocks > 40 else 1.0
            Ef = np.fft.rfft(np.concatenate([np.zeros(B), e * robust]))
            G = self.mu * np.conj(self.X) * (Ef / norm)
            g = np.fft.irfft(G, self.N, axis=1)
            g[:, B:] = 0.0
            self.W += np.fft.rfft(g, self.N, axis=1)
            self.blocks += 1
            if self.blocks > 60:  # after the first second, for the measurement
                self.e_in += p_near
                self.e_out += p_err

        # The rest the filter could not take: a gate, only while the voice plays (or just played),
        # and only as far as what is left looks like the echo estimate (your own voice passes).
        if self.far_hold and not self.dt_hold and p_err > 0:
            g_nlp = float(np.clip(1.0 - 2.0 * (p_y * 0.1 + self.erl * p_win * 0.02) / (p_err + 1e-9), 0.08, 1.0))
            e = e * g_nlp
        return e


class WebRtcAec:
    """WebRTC AEC3 through livekit.rtc (10 ms frames). Not the default: see make_aec."""

    name = "webrtc-aec3"
    FRAME = 160

    def __init__(self):
        from livekit import rtc

        self._rtc = rtc
        self.apm = rtc.AudioProcessingModule(echo_cancellation=True, noise_suppression=True,
                                             high_pass_filter=True, auto_gain_control=False)
        self.erle_db = 0.0
        self.converged = True

    def save(self, path) -> None:
        pass

    def load(self, path) -> bool:
        return False

    def reset(self) -> None:
        pass

    def _frame(self, samples: np.ndarray):
        fr = self._rtc.AudioFrame.create(SAMPLE_RATE, 1, self.FRAME)
        np.frombuffer(fr.data, dtype=np.int16)[:] = samples
        return fr

    _near = np.zeros(0, np.int16)
    _far = np.zeros(0, np.int16)
    _done = np.zeros(FRAME, np.int16)  # one frame of latency: 512-sample chunks are not whole 10 ms frames

    def process(self, near: np.ndarray, far: np.ndarray) -> np.ndarray:
        far16 = np.clip(np.asarray(far, np.float64) * 32768.0, -32768, 32767).astype(np.int16)
        self._near = np.concatenate([self._near, near.astype(np.int16)])
        self._far = np.concatenate([self._far, far16[:len(near)]])
        parts = [self._done]
        while len(self._near) >= self.FRAME:
            self.apm.process_reverse_stream(self._frame(self._far[:self.FRAME]))
            fr = self._frame(self._near[:self.FRAME])
            self.apm.process_stream(fr)
            parts.append(np.frombuffer(fr.data, dtype=np.int16).copy())
            self._near, self._far = self._near[self.FRAME:], self._far[self.FRAME:]
        done = np.concatenate(parts)
        self._done = done[len(near):]
        return done[:len(near)]


def make_aec():
    """The echo canceller to use, or None (XOOL_AEC=off)."""
    want = os.environ.get("XOOL_AEC", "numpy").lower()
    if want == "off":
        return None
    if want == "webrtc":
        try:
            return WebRtcAec()
        except Exception:
            pass  # not installed: the numpy one
    return NlmsAec()
