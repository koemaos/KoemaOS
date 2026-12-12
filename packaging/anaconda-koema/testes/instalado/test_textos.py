# Test of the installer's texts in Portuguese (GPL-3.0-or-later): the second password
# question is "Senha (confirmar)", not "Senha (confirm)", and the quit question is "Quer mesmo sair?".
import os
import types
import unittest

from pyanaconda.core.constants import QUIT_MESSAGE
from pyanaconda.ui.tui import QuitDialog
from pyanaconda.ui.tui.tuiobject import PasswordDialog


class Texts(unittest.TestCase):
    def setUp(self):
        # only here: the other test files expect the installer in English
        self.addCleanup(os.environ.pop, "LANGUAGE", None)
        os.environ["LANGUAGE"] = "pt_BR"

    def test_the_confirmation_of_a_password_is_asked_in_portuguese(self):
        dialog = types.SimpleNamespace(_title="Senha")
        self.assertEqual(PasswordDialog._get_confim_prompt(dialog), "Senha (confirmar)")

    def test_the_quit_question_is_asked_in_portuguese(self):
        dialog = QuitDialog(QUIT_MESSAGE)
        dialog.refresh()
        dialog.window.render(60)
        text = "\n".join(dialog.window.get_lines())
        self.assertIn("Quer mesmo sair?", text)
        self.assertNotIn("really want", text)
        self.assertIn("Pergunta", text)


if __name__ == "__main__":
    unittest.main()
