# Test of the review page of anaconda-webui-koema (GPL-3.0-or-later): it shows the plan the Storage module
# makes (what is erased, shrunk, created and kept, and the Secure Boot warning), asks before the disks are
# touched, and says it in Portuguese and Spanish. The page is minified: the tests look for what its
# code asks of the module and for the texts, in the page and in the catalogs.
import gzip
import json
import os
import unittest

PAGE = "/usr/share/cockpit/anaconda-webui"

# the texts of the plan: the same English as the text interface of the installer (ui/lib/storage.py and
# ui/tui/spokes/storage.py of anaconda-koema), with their Portuguese and Spanish
TEXTS = [
    ("Back up your files before going on: what is erased or shrunk may not come back if something goes wrong.",
     "Faça cópia dos seus arquivos antes de continuar: o que for apagado ou encolhido pode não voltar se algo der errado.",
     "Haz una copia de tus archivos antes de continuar: lo que se borre o se reduzca puede no volver si algo sale mal."),
    ("Will be erased:", "Será apagado:", "Se borrará:"),
    ("Will be shrunk:", "Será encolhido:", "Se reducirá:"),
    ("Will be created:", "Será criado:", "Se creará:"),
    ("Stays as it is:", "Fica como está:", "Queda como está:"),
    ("(nothing)", "(nada)", "(nada)"),
    ("Will be encrypted (the passphrase is asked at every boot):",
     "Será criptografado (a senha é pedida a cada boot):", "Se cifrará (la contraseña se pide en cada arranque):"),
    ("Go on with the installation?", "Continuar com a instalação?", "¿Continuar con la instalación?"),
    ("Secure Boot is on", "O Secure Boot está ligado", "Secure Boot está activado"),
]


def read(name):
    path = os.path.join(PAGE, name)
    return (gzip.open(path) if name.endswith(".gz") else open(path, "rb")).read().decode()


class Plan(unittest.TestCase):
    def test_the_page_asks_the_module_for_the_plan_the_module_offers(self):
        from pyanaconda.modules.storage.storage_interface import StorageInterface
        self.assertIn('<method name="GetKoemaPlan">', StorageInterface.__dbus_xml__)
        index = read("index.js.gz")
        self.assertIn("GetKoemaPlan", index)
        self.assertIn("org.fedoraproject.Anaconda.Modules.Storage", index)

    def test_the_review_lists_the_groups_and_the_secure_boot_warning(self):
        index = read("index.js.gz")
        for text in (t[0] for t in TEXTS):
            self.assertIn(json.dumps(text)[1:-1], index, text)
        # the ids are made from the id of the screen, which the minified page joins: the endings are what is there
        self.assertIn("anaconda-screen-review", index)
        for ending in ("-plan-erased", "-plan-shrunk", "-plan-created", "-plan-kept", "-secure-boot", "-confirm-dialog"):
            self.assertIn(ending, index, ending)
        # the warning is the text interface's, in full
        self.assertIn("KoemaOS's boot loader is not signed yet", index)
        self.assertIn("Turn it off before going on", index)

    def test_the_question_replaces_the_checkbox_of_the_ready_made_page(self):
        index = read("index.js.gz")
        self.assertNotIn("anaconda-screen-review-next-confirmation-checkbox", index)
        self.assertNotIn("I understand that all existing data will be erased", index)

    def test_the_first_user_is_created_by_default_as_an_administrator(self):
        index = read("index.js.gz")
        self.assertIn('["wheel"]', index)
        self.assertIn("A standard user account with admin access for making system-wide changes.", index)


class Catalogs(unittest.TestCase):
    def check(self, name, column):
        catalog = read("po.%s.js.gz" % name)
        for text in TEXTS:
            entry = "%s: [\n  null,\n  %s\n ]" % (json.dumps(text[0], ensure_ascii=False),
                                                   json.dumps(text[column], ensure_ascii=False))
            self.assertIn(entry, catalog, text[0])

    def test_portuguese(self):
        self.check("pt_BR", 1)

    def test_spanish(self):
        self.check("es", 2)

    def test_the_secure_boot_warning_and_the_efi_note_are_translated(self):
        for name, word in (("pt_BR", "ATENÇÃO: o Secure Boot está ligado"), ("es", "ATENCIÓN: el Secure Boot está activado")):
            self.assertIn(word, read("po.%s.js.gz" % name))
        self.assertIn("só a pasta EFI/$0 é acrescentada", read("po.pt_BR.js.gz"))
        self.assertIn("solo se añade la carpeta EFI/$0", read("po.es.js.gz"))


if __name__ == "__main__":
    unittest.main()
