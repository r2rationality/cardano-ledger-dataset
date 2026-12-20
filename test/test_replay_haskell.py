import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import cbor
from dataset import RULES, Sample, pretty, strict
import replay_haskell
import verify


class HaskellResults(unittest.TestCase):
    def test_generate_then_verify(self):
        cases = [
            ("POOL", "POOL/dispatch/69", "pool/valid/dispatch-00069-retire-pool"),
            ("UTXO", "UTXO/interval/0", "utxo/valid/interval-00000"),
            ("UTXO", "UTXO/interval/1", "utxo/invalid/interval-00001"),
        ]
        state = [cbor.Map(), cbor.Map(), cbor.Map()]
        replies = [
            [cases[0][1], "accepted", "state", state],
            [cases[1][1], "accepted", "utxo", [1, 0, 0, []]],
            [cases[2][1], "rejected", "utxo", "outside interval"],
        ]
        image = {"Id": "sha256:" + "a" * 64, "Config": {"Labels": {"io.cardano.ledger.revision": "b" * 40}}}

        def docker(command, *, stdin=None):
            if stdin is None:
                return pretty([image])
            self.assertEqual(command[-1], image["Id"])
            self.assertEqual([row[0] for row in cbor.sequence(stdin.read())], [case for _, case, _ in cases])
            return b"".join(map(cbor.encode, replies))

        rules = {rule: RULES[rule] for rule, _, _ in cases}
        with (tempfile.TemporaryDirectory() as tmp, patch("builtins.print"),
              patch("dataset.RULES", rules), patch("dataset.PROOFS", ()),
              patch("dataset.case_paths", return_value=cases)):
            root = Path(tmp)
            corpus = root / "conway"
            (corpus / "proofs").mkdir(parents=True)
            source = Path(__file__).resolve().parents[1] / "dataset/conway"
            for _, _, path in cases:
                shutil.copytree(source / path / "input", corpus / path / "input")
            output = root / "actual"
            argv = ["replay_haskell.py", str(corpus), "--output", str(output)]
            with patch.object(sys, "argv", argv), patch("subprocess.check_output", side_effect=docker):
                replay_haskell.main()
                with self.assertRaisesRegex(ValueError, "destination already exists"):
                    replay_haskell.main()

            self.assertEqual((output / "pool/dispatch-00069-retire-pool/state.pool-state.cbor").read_bytes(),
                             cbor.encode(state))
            self.assertTrue((output / "utxo/interval-00000/unsupported").read_bytes())
            self.assertEqual((output / "utxo/interval-00001/rejected").read_bytes(), b"")
            for rule, _, path in cases[:2]:
                expected = corpus / path / "expected"
                expected.mkdir()
                value = state if rule == "POOL" else [cbor.Map(), 1, [], 0]
                (expected / f"state.{RULES[rule]['expected']['state']}.cbor").write_bytes(cbor.encode(value))
            argv = ["verify.py", str(corpus), "--actual", str(output), "--implementation", "haskell",
                    "--preview", "--work", tmp]
            with patch.object(sys, "argv", argv), patch("subprocess.run", side_effect=AssertionError):
                self.assertEqual(verify.main(), 1)
            results = strict((root / "haskell/results.json").read_bytes())["results"]
            self.assertIs(results[cases[0][2]], True)
            self.assertTrue(results[cases[1][2]].startswith("unsupported: "))
            self.assertIs(results[cases[2][2]], True)

    def test_reasons(self):
        case = ("UTXO", "UTXO/interval/1", "utxo/invalid/interval-00001")
        image = {"Id": "sha256:" + "a" * 64, "Config": {"Labels": {"io.cardano.ledger.revision": "b" * 40}}}

        def docker(command, *, stdin=None):
            if stdin is None:
                return pretty([image])
            return cbor.encode([case[1], "rejected", "utxo", "outside interval"])

        with (tempfile.TemporaryDirectory() as tmp, patch("builtins.print"),
              patch("dataset.RULES", {"UTXO": RULES["UTXO"]}), patch("dataset.PROOFS", ()),
              patch("dataset.case_paths", return_value=[case])):
            root = Path(tmp)
            corpus = root / "conway"
            (corpus / "proofs").mkdir(parents=True)
            source = Path(__file__).resolve().parents[1] / "dataset/conway"
            shutil.copytree(source / case[2] / "input", corpus / case[2] / "input")
            reasons = root / "reasons.json"

            def run(output, path, error=None):
                argv = ["replay_haskell.py", str(corpus), "--output", str(output), "--reasons", str(path)]
                mock = Mock(side_effect=docker)
                with patch.object(sys, "argv", argv), patch("subprocess.check_output", mock):
                    if error is None:
                        replay_haskell.main()
                        return
                    with self.assertRaisesRegex(ValueError, error):
                        replay_haskell.main()
                mock.assert_not_called()
                self.assertFalse(output.exists())

            run(root / "actual", reasons)
            written = reasons.read_bytes()
            self.assertEqual(strict(written), {"image": image["Id"], "ledger_revision": "b" * 40,
                                               "rejections": {case[2]: "outside interval"}})
            self.assertEqual((root / "actual/utxo/interval-00001/rejected").read_bytes(), b"")
            run(root / "fresh", reasons, "destination already exists")
            (root / "dangling.json").symlink_to(root / "nowhere")
            run(root / "fresh", root / "dangling.json", "destination already exists")
            self.assertEqual(reasons.read_bytes(), written)
            run(root / "fresh", root / "missing/reasons.json", "no directory")
            for output, path in ((root / "fresh", corpus / "reasons.json"),
                                 (root / "fresh", root / "fresh/reasons.json"),
                                 (root / "run/actual", root / "run")):
                with self.subTest(output=output, reasons=path):
                    run(output, path, "reasons overlap")

    def test_reasons_publication(self):
        sample = Sample("pool/invalid/dispatch-00001", "POOL/dispatch/1", {"state": b"\x80"}, None)
        reply = cbor.encode([sample.case, "rejected", "state", "why"])
        real = os.fdopen

        class Short:
            def __init__(self, file):
                self.file = file

            def __enter__(self):
                return self

            def __exit__(self, *exc):
                self.file.close()

            def write(self, data):
                self.file.write(data[:9])
                raise OSError("disk full")

        unlink = os.unlink
        refused = []

        def stuck(path, **options):
            if Path(path).name.startswith(".reasons-") and not refused:
                refused.append(path)
                raise OSError("unlink")
            unlink(path, **options)

        failures = (patch("replay_haskell.os.fdopen", lambda fd, mode: Short(real(fd, mode))),
                    patch("replay_haskell.os.link", side_effect=OSError("link")),
                    patch("replay_haskell.os.unlink", side_effect=stuck),
                    patch.object(Path, "rename", side_effect=OSError("rename")))
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            output, reasons = root / "out/actual", root / "reasons.json"
            for failure in failures:
                with self.subTest(failure=failure), patch("subprocess.check_output", return_value=reply), failure:
                    with self.assertRaises(OSError):
                        replay_haskell.generate([sample], "image", output, reasons)
                self.assertEqual(os.listdir(root), ["out"])
                self.assertEqual(os.listdir(root / "out"), [])
            self.assertEqual(len(refused), 1)

            def replaced(*_):
                other = root / "other.json"
                other.write_bytes(b"another writer")
                os.replace(other, reasons)
                raise OSError("rename")

            with (patch("subprocess.check_output", return_value=reply), patch.object(Path, "rename", replaced),
                  self.assertRaises(OSError)):
                replay_haskell.generate([sample], "image", output, reasons)
            self.assertEqual(reasons.read_bytes(), b"another writer")
            reasons.unlink()
            long = root / ("r" * 245 + ".json")
            for path in (reasons, long):
                with patch("subprocess.check_output", return_value=reply):
                    replay_haskell.generate([sample], "image", output, path)
                self.assertEqual(strict(path.read_bytes())["rejections"], {sample.path: "why"})
                shutil.rmtree(output)
            self.assertEqual(sorted(os.listdir(root)), sorted(["out", "reasons.json", long.name]))

    def test_adapter_outcomes(self):
        self.assertEqual(replay_haskell.SCOPE.keys(), RULES.keys())
        sample = Sample("utxos/invalid/interval-00000", "UTXOS/interval/0", {}, None)
        for reply, marker in ((["accepted", "decision", None], "unsupported"),
                              (["skip", "cannot translate"], "unsupported"), (["error", "exception"], "error")):
            name, message = replay_haskell.outcome(sample, [sample.case, *reply])
            self.assertEqual(name, marker)
            self.assertTrue(message)
        for reply in ([], ["wrong", "skip", "why"], [sample.case, "skip", " "],
                      [sample.case, "rejected", "state", "wrong scope"], [sample.case, "unknown", "decision", None]):
            with self.subTest(reply=reply), self.assertRaises(ValueError):
                replay_haskell.outcome(sample, reply)

    def test_bad_reply_count_leaves_no_directory(self):
        sample = Sample("pool/valid/dispatch-00069-retire-pool", "POOL/dispatch/69", {"state": b"\x80"}, None)
        reply = cbor.encode([sample.case, "skip", "cannot translate"])
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp) / "actual"
            for data in (b"", reply * 2, reply[:-1]):
                with patch("subprocess.check_output", return_value=data), self.assertRaises(ValueError):
                    replay_haskell.generate([sample], "image", output)
                self.assertFalse(output.exists())
