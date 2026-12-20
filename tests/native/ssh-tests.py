"""Negative controls for the SSH evidence verifier only. Not a desktop test."""
from pathlib import Path
import runpy
import unittest

from verify import PHRASE

check_remote = runpy.run_path(str(Path(__file__).with_name("ssh-verify.py")))["check_remote"]


def synthetic():
    name = 'a' * 32 + '.txt'
    before, prefix, full, after = "AB", "A"+PHRASE+"B", "A"+PHRASE*2+"B", "A"+PHRASE*2+"7B"
    rows = [dict(scheme="vscode-remote", authority="ssh-remote+imeqa", file=name,
                 remote="ssh-remote", extension="ms-vscode-remote.remote-ssh", version="1.0.0",
                 focused=True, dirty=False, text=text, empty=True, caret=len(text)-1)
            for text in [before, prefix, full, after]]
    return dict(scope="Windows loopback Remote-SSH", stage="pass", fixture=name, client="test",
                extensionVersion="1.0.0", editorSHA256="f"*64, before=before, after=after,
                active=rows, events=["authenticated", "read", "authenticated", "powershell",
                                     "local-forward", "authenticated", "read"])


class NegativeControls(unittest.TestCase):
    def test_control(self):
        check_remote(synthetic())

    def test_reject_misleading_data(self):
        cases = [
            lambda d: d["active"][0].update(scheme="file"),
            lambda d: d["active"][0].update(remote="wsl"),
            lambda d: d["active"][-1].update(caret=0),
            lambda d: d["active"][-1].update(empty=False),
            lambda d: d["active"][-1].update(focused=False),
            lambda d: d["active"][-1].update(dirty=True),
            lambda d: d["active"][1].update(dirty=True),
            lambda d: d["active"][1].update(file='b'*32+'.txt'),
            lambda d: d.update(after="AB"),
            lambda d: d["events"].remove("local-forward"),
            lambda d: d["events"].remove("authenticated"),
        ]
        for i, change in enumerate(cases):
            with self.subTest(case=i):
                d = synthetic()
                change(d)
                with self.assertRaises(ValueError):
                    check_remote(d)


if __name__ == "__main__":
    unittest.main()
