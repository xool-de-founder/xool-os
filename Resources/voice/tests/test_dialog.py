"""Run: python -m unittest discover -s Resources/voice/tests   (from the repo root, PYTHONPATH=Resources/voice)"""

import unittest

from xool_voice.dialog import classify_overlap, end_wait, is_backchannel, sentence_state

SPOKEN = [
    "Die Hauptstadt von Frankreich ist Paris, eine Stadt mit über zwei Millionen Einwohnern.",
    "Sie liegt an der Seine und ist bekannt für den Eiffelturm, den Louvre und viele Cafés.",
]


class PauseTests(unittest.TestCase):
    def test_closed_statement_takes_the_base(self):
        self.assertEqual(end_wait("Ich habe das gelesen.", 0.9), 0.9)

    def test_open_endings_wait_longer(self):
        for text in ["Also ich habe das gelesen und", "Ich wollte fragen, äh", "Das liegt daran, dass", "Ich habe ...",
                     "Ich habe das gestern und.", "Ich bin dann", "ich glaube"]:
            self.assertEqual(sentence_state(text), "open", text)
            self.assertAlmostEqual(end_wait(text, 0.9), 1.8, msg=text)

    def test_question_is_shorter(self):
        self.assertAlmostEqual(end_wait("Wie spät ist es?", 0.9), 0.7, places=2)

    def test_setting_scales(self):
        self.assertLess(end_wait("Ja.", 0.6), end_wait("Ja.", 1.3))
        self.assertGreater(end_wait("und", 1.3), 2.0)

    def test_empty_text_is_closed(self):
        self.assertEqual(end_wait("", 0.9), 0.9)


class OverlapTests(unittest.TestCase):
    def test_backchannel_never_interrupts(self):
        for text in ["Mhm.", "Ja.", "Okay, genau.", "Ja genau", "Aha"]:
            self.assertIn(classify_overlap(text, SPOKEN), ("backchannel", "short"), text)
            self.assertTrue(is_backchannel(text) or len(text.split()) == 1)

    def test_own_echo_is_not_an_interruption(self):
        echoes = ["Die Hauptstadt von Frankreich ist Paris.", "Eine Stadt mit über zwei Millionen Einwohnern",
                  "Liegt an der Seine und ist bekannt für den Eiffelturm", "Eifelturm den Lufre und viele Cafes"]
        for text in echoes:
            self.assertEqual(classify_overlap(text, SPOKEN), "echo", text)

    def test_real_words_interrupt(self):
        for text in ["Stopp, warte mal kurz, ich habe eine andere Frage.", "Moment mal", "Nein, ich meinte Berlin",
                     "Warte kurz"]:
            self.assertEqual(classify_overlap(text, SPOKEN), "interrupt", text)

    def test_words_mixed_with_echo_still_interrupt(self):
        self.assertEqual(classify_overlap("Stopp warte mal die Hauptstadt von Frankreich ist Paris", SPOKEN), "interrupt")

    def test_single_word_is_not_enough_except_stop(self):
        self.assertEqual(classify_overlap("Berlin", SPOKEN), "short")
        self.assertEqual(classify_overlap("Stopp", SPOKEN), "interrupt")
        self.assertEqual(classify_overlap("Stopp", ["Stopp, sagte er."]), "short")

    def test_nothing_heard(self):
        self.assertEqual(classify_overlap("", SPOKEN), "short")


class SpeechTextTests(unittest.TestCase):
    def test_answer_buttons_are_not_read_aloud(self):
        from xool_voice.text import clean_for_speech

        self.assertEqual(clean_for_speech("Soll ich das ändern? [[Ja, beides | Nein, später]]"), "Soll ich das ändern?")
        self.assertEqual(clean_for_speech("[[Ja | Nein]]"), "")


if __name__ == "__main__":
    unittest.main()
