"""Echo cancellation (aec.py) and its reference (audio.RefBuffer, testaudio.NullPlayer), offline and quick."""

import time
import unittest

import numpy as np

from xool_voice.aec import NlmsAec
from xool_voice.audio import RefBuffer
from xool_voice.testaudio import NullPlayer, room_impulse

SR = 16000


def speechlike(seconds: float, seed: int = 0) -> np.ndarray:
    """Noise shaped like speech: bursts of syllables with pauses, low-passed."""
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    x = rng.standard_normal(n) * 0.1
    env = (np.sin(np.arange(n) / SR * 2 * np.pi * 3.0) > -0.2).astype(float)  # ~3 syllables a second
    x = np.convolve(x * env, np.ones(6) / 6, "same")
    return x


def db(x):
    return 10 * np.log10(np.mean(x ** 2) + 1e-12)


def run(aec, mic, far):
    return np.concatenate([aec.process(mic[i:i + 512], far[i:i + 512]) for i in range(0, len(mic), 512)]).astype(float) / 32768


class AecTests(unittest.TestCase):
    def test_room_echo_is_taken_out(self):
        far = speechlike(6.0)
        echo = np.convolve(far, room_impulse())[: len(far)] * 0.6
        mic = np.clip(echo * 32768, -32768, 32767).astype(np.int16)
        out = run(NlmsAec(), mic, far)
        tail = slice(3 * SR, 6 * SR)  # after it has learned the room
        self.assertGreater(db(echo[tail]) - db(out[tail]), 15.0)

    def test_your_voice_over_it_survives(self):
        far = speechlike(8.0)
        echo = np.convolve(far, room_impulse())[: len(far)] * 0.6
        near = np.zeros(len(far))
        near[6 * SR:7 * SR] = speechlike(1.0, seed=3) * 0.5
        mic = np.clip((echo + near) * 32768, -32768, 32767).astype(np.int16)
        out = run(NlmsAec(), mic, far)
        part = slice(6 * SR, 7 * SR)
        self.assertGreater(db(out[part]) - db(near[part]), -3.0, "your voice is not swallowed")
        self.assertGreater(db(near[part]) - db(out[part] - near[part]), 5.0, "and is clearer than in the microphone")

    def test_silence_passes_unchanged(self):
        mic = (np.random.default_rng(1).standard_normal(SR) * 300).astype(np.int16)
        out = run(NlmsAec(), mic, np.zeros(SR))
        self.assertLess(abs(db(out) - db(mic.astype(float) / 32768)), 0.5)


class ReferenceTests(unittest.TestCase):
    def test_ref_buffer_reads_back_what_was_written_on_its_clock(self):
        ref = RefBuffer(seconds=2.0)
        t = ref.t0 + 0.5
        block = np.linspace(-1, 1, 320, dtype=np.float32)
        ref.write(t, block)
        np.testing.assert_allclose(ref.read(t, 320), block, atol=1e-6)
        self.assertEqual(float(np.abs(ref.read(t + 1.0, 100)).max()), 0.0, "the future is silence")

    def test_null_player_reference_is_continuous(self):
        p = NullPlayer(22050)
        p.play(np.sin(np.arange(22050) / 22050 * 2 * np.pi * 220).astype(np.float32))
        i = p.ref_index(time.monotonic())
        whole = p.reference_at(i, 1024)
        parts = np.concatenate([p.reference_at(i, 512), p.reference_at(i + 512, 512)])
        np.testing.assert_allclose(whole, parts, atol=1e-6)
