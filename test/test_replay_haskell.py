from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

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
