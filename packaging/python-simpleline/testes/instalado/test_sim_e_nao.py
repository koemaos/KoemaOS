# Test of the yes/no question in Portuguese (GPL-3.0-or-later): the prompt is translated and
# the title is "Pergunta", and the answer is "sim" or "yes", "não", "nao" or "no", in any case.
import os
import unittest

os.environ["LANGUAGE"] = "pt_BR"
os.environ["LC_ALL"] = "C"

from simpleline.render.adv_widgets import YesNoDialog
from simpleline.render.screen import InputState


class Question(unittest.TestCase):
    def ask(self, key):
        dialog = YesNoDialog("Apagar?")
        state = dialog.input(None, key)
        return state, dialog.answer

    def test_the_prompt_is_in_portuguese(self):
        text = YesNoDialog("Apagar?").prompt().message
        self.assertIn("'sim'", text)
        self.assertIn("'não'", text)
        self.assertNotIn("yes", text)

    def test_the_title_of_the_dialog_is_in_portuguese(self):
        dialog = YesNoDialog("Apagar?")
        dialog.refresh()
        dialog.window.render(40)
        lines = [line.strip() for line in dialog.window.get_lines()]
        self.assertIn("Pergunta", lines)
        self.assertNotIn("Question", lines)

    def test_sim_and_yes_say_yes(self):
        for key in ("sim", "SIM", " Sim ", "yes"):
            self.assertEqual(self.ask(key), (InputState.PROCESSED_AND_CLOSE, True), key)

    def test_nao_with_or_without_the_accent_and_no_say_no(self):
        for key in ("não", "Não", "nao", "no"):
            self.assertEqual(self.ask(key), (InputState.PROCESSED_AND_CLOSE, False), key)

    def test_anything_else_is_not_an_answer(self):
        for key in ("", "talvez", "s", "n"):
            self.assertEqual(self.ask(key), (InputState.DISCARDED, None), key)


if __name__ == "__main__":
    unittest.main()
