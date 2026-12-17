from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import cbor
from dataset import Sample, full_result, strict
from reports import render, validate
from verify import main


class Reports(unittest.TestCase):
    path = "utxo/valid/interval-00000"
    ref = Sample(path, "UTXO/interval/0", {}, cbor.encode([cbor.Map(), 1, [], 0]))

    def report(self, results):
        return dict(version="2", generated_at=0, protocol_version="10.0", dataset_commit=None,
                    implementation_commit="a" * 40, results=results)

    def test_preview_and_missing_results(self):
        text = render([self.path], self.report({}))
        self.assertIn("(preview)", text)
        self.assertIn("0.00% (0/1) passed. 1 failed.", text)
        self.assertIn("| missing | 1 |", text)
        with self.assertRaises(ValueError):
            render([self.path], self.report({"other/valid/interval-00000": True}))

    def test_family_counts(self):
        paths = ["utxo/valid/reference-script-fees-00000", "utxo/invalid/reference-script-fees-00001",
                 "utxow/valid/reference-script-fees-00000", "pool/valid/dispatch-00069-retire-pool",
                 "pool/invalid/dispatch-00070-register-pool"]
        report = self.report({paths[0]: True, paths[2]: True, paths[3]: True, paths[4]: "transition: accepted"})
        text = render(paths, report)
        self.assertIn("| UTXO/refs | 1 | 1 |", text)
        self.assertIn("| UTXOW/refs | 1 | 0 |", text)
        self.assertIn("| POOL/dispatch | 1 | 1 |", text)
        self.assertIn("| missing | 1 |", text)
        self.assertNotIn("Haskell replay", text)
        self.assertNotIn("comparison scope", text)

    def test_optional_metadata(self):
        report = dict(version="2", generated_at=0, results={self.path: True})
        for dataset in (None, "b" * 40, "b" * 64):
            for implementation in (None, "a" * 40, "a" * 64):
                supplied = {k: v for k, v in (("dataset_commit", dataset), ("implementation_commit", implementation)) if v}
                text = render([self.path], report | supplied)
                self.assertIn("Conway, protocol 10.0", text)
                self.assertIn("100.00% (1/1)", text)
                self.assertEqual("[UTXO](../../conway/utxo)" in text, bool(dataset))
                self.assertEqual("Dataset commit" in text, bool(dataset))
                self.assertEqual("Implementation commit" in text, bool(implementation))
                for revision in supplied.values():
                    self.assertIn(revision, text)
        for key in report:
            with self.assertRaises(ValueError):
                validate({k: v for k, v in report.items() if k != key})

    def test_metadata(self):
        for size in (39, 41, 63, 65):
            with self.assertRaises(ValueError):
                validate(self.report({self.path: True}) | {"dataset_commit": "b" * size})
        for change in ({"version": "1"}, {"dataset_commit": "main"}, {"generated_at": True},
                       {"implementation_commit": "short"}, {"unexpected": True},
                       {"results": {"UTXO/valid/interval-00000": True}},
                       {"protocol_version": "11.0"}, {"results": {self.path: False}},
                       {"results": {self.path: "unknown: mismatch"}},
                       {"results": {self.path: "state; mismatch"}}, {"results": {self.path: "error: "}}):
            with self.assertRaises(ValueError):
                validate(self.report({}) | change)

    def test_full_state(self):
        self.assertIs(full_result(self.ref, self.ref.expected), True)
        self.assertEqual(full_result(self.ref, cbor.encode([cbor.Map(), 2, [], 0])), "state: successor mismatch")
        self.assertEqual(full_result(self.ref, None), "transition: rejected a valid input")
        invalid = self.ref._replace(expected=None)
        self.assertIs(full_result(invalid, None), True)
        self.assertEqual(full_result(invalid, self.ref.expected), "transition: accepted an invalid input")

    def test_preview_outputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            corpus = root / "conway"
            corpus.mkdir()
            case = root / "actual/utxo/interval-00000"
            case.mkdir(parents=True)
            work = root / "previews"
            output = work / "test-ledger"
            argv = ["verify.py", str(corpus), "--actual", str(root / "actual"), "--rule", "UTXO",
                    "--work", str(work), "--implementation", "test-ledger"]
            with (patch.object(sys, "argv", argv), patch("verify.read_corpus", return_value=[self.ref]),
                  patch("builtins.print")):
                for fee, code in ((1, 0), (2, 1)):
                    (case / "state.utxo-state.cbor").write_bytes(cbor.encode([cbor.Map(), fee, [], 0]))
                    self.assertEqual(main(), code)
                    self.assertEqual({p.name for p in output.iterdir()}, {"results.json", "results.md"})
            report = strict((output / "results.json").read_bytes())
            self.assertEqual(report["results"], {self.path: "state: successor mismatch"})
            self.assertIn("| UTXO/interval | 0 | 1 |", (output / "results.md").read_text(encoding="utf-8"))

    def test_verifier_requires_saved_results(self):
        with (patch.object(sys, "argv", ["verify.py", "dataset/conway", "--preview"]),
              patch("sys.stderr"), self.assertRaises(SystemExit) as exc):
            main()
        self.assertEqual(exc.exception.code, 2)

    def test_verifier_rejects_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            corpus = Path(tmp) / "conway"
            corpus.mkdir()
            result = Path(tmp) / "result.cbor"
            result.write_bytes(self.ref.expected)
            argv = ["verify.py", str(corpus), "--actual", str(result), "--implementation", "haskell"]
            with patch.object(sys, "argv", argv), self.assertRaisesRegex(ValueError, "typed results directory"):
                main()

    def test_metadata_json_is_strict(self):
        for data in (b'{"version":"2","version":"2"}', b'{"generated_at":1.0}'):
            with self.assertRaises(ValueError):
                strict(data)


if __name__ == "__main__":
    unittest.main()
