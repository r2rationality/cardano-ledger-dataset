from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import cbor
from dataset import RULES, Sample, strict
from haskell import SCOPE
from reports import render, validate
from verify import compare, main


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

    def score(self, reply, native=False, sample=None):
        sample = sample or self.ref
        return compare([(sample, reply)], native)[sample.path]

    def test_full_state(self):
        self.assertIs(self.score(self.ref.expected), True)
        self.assertEqual(self.score(cbor.encode([cbor.Map(), 2, [], 0])), "state: successor mismatch")
        self.assertTrue(self.score(None).startswith("transition: "))
        self.assertIs(self.score(None, sample=self.ref._replace(expected=None)), True)

    def test_malformed_native_envelopes(self):
        case = self.ref.case
        for row in (None, [], ["wrong", "skip", "why"], [case, "accepted", "decision", None],
                    [case, "rejected", "utxo", False], [case, "unknown", "utxo", None]):
            with self.subTest(row=row), self.assertRaises(ValueError):
                self.score(row, True)

    def test_native_failures_do_not_hide_later_cases(self):
        actual = [2, 0, 0, []]
        replies = [
            ["rejected", "utxo", "fee too low: expected more"],
            ["error", "exception"],
            ["accepted", "utxo", [True, 0, 0, []]],
            ["accepted", "utxo", actual],
            ["accepted", "utxo", actual],
        ]
        rows = []
        for i, reply in enumerate(replies):
            valid = i != 4
            path = f"utxo/{'valid' if valid else 'invalid'}/interval-{i:05d}"
            sample = Sample(path, f"UTXO/interval/{i}", {}, self.ref.expected if valid else None)
            rows.append((sample, [sample.case, *reply]))
        results = compare(rows, True)
        self.assertEqual(len(results), len(rows))
        self.assertEqual(list(results.values()), [
            "transition: fee too low: expected more", "error: exception", "error: invalid utxo successor: unsigned",
            "state: successor mismatch", "transition: accepted an invalid input",
        ])
        text = render(results, self.report(results))
        self.assertIn("0.00% (0/5) passed. 5 failed.", text)
        self.assertIn("| transition | 2 |", text)
        self.assertIn("| error | 2 |", text)
        self.assertIn("| state | 1 |", text)
        self.assertIn("| UTXO/interval | 0 | 5 |", text)

    def test_native_scopes(self):
        root = Path(__file__).resolve().parents[1] / "dataset/conway"
        fixture = root / "newepoch/valid/epoch-rotation-00000/expected/state.new-epoch-state.cbor"
        ne = cbor.decode(fixture.read_bytes())
        epoch = ne[3]
        account, snapshots, ledger, enact, _ = epoch
        u, _, certs = ledger
        delegation, pools, governance = certs

        def one(key, value):
            return cbor.Map([[key, value]])

        key = [0, 1]
        empty = cbor.Map()
        previous, current = one(8, 3), one(9, 2)
        utxo = [5, 3, 5, [[0, 0, key, key, 1000]]]
        snap = [4, [one(key, 3), one(key, 2), one(key, 1)]]
        observed_epoch = [100, [utxo, certs, 0], snap]
        observed_ne = [1, previous, current, None, observed_epoch]
        votes = [one([0, 4], 1), one(key, 0), one(8, 2)]
        entry = [[5, 0], [votes, [0, key], 9, [3], [0, 0]]]
        gov = [[[5, 0], 9, *votes]]
        enacted = [[part[0], [i, 0]] for i, part in enumerate(enact[:4], 1)] + [empty]
        observed_enact = [[[4, 0], [3, 0], [1, 0], [2, 0]], one([0, 3], 10), empty, 1,
                          [10, 0], [1, 100, 2, 7, 4]]
        reward = [1, 0, -3, one(key, 2)]
        cases = [
            ("DELEG", "state", delegation, delegation),
            ("POOL", "state", pools, pools),
            ("CERT CERTS GOVCERT PRE-CERT", "state", certs, certs),
            ("UTXOS", "decision", u, None),
            ("UTXO UTXOW", "utxo", u, utxo),
            ("LEDGER LEDGERS", "ledger", ledger, [utxo, certs, 0]),
            ("GOV GOVS", "gov", [entry], gov),
            ("ENACT", "enact", enacted, observed_enact),
            ("RATIFY RATIFIES", "ratify", [enacted, [entry], True], [observed_enact, True, [[5, 0]]]),
            ("SNAP", "snap", snapshots, snap),
            ("POOLREAP", "reap", [u, account, delegation, pools], [100, utxo, pools, empty]),
            ("EPOCH", "epoch", epoch, observed_epoch),
            ("NEWEPOCH TICK", "newEpoch", ne, observed_ne),
            ("RUPD", "reward", reward, reward),
            ("BBODY", "block", [ledger, previous], [[utxo, certs, 0], previous]),
            ("CHAIN CHAINS", "chain", [ne], observed_ne),
        ]
        self.assertEqual({r: scope for rules, scope, *_ in cases for r in rules.split()}, SCOPE)
        self.assertEqual(SCOPE.keys(), RULES.keys())
        for rules, scope, expected, observation in cases:
            for rule in rules.split():
                with self.subTest(rule=rule):
                    sample = Sample(f"{rule.lower()}/valid/test-00000", f"{rule}/test/0", {}, cbor.encode(expected))
                    reply = [sample.case, "accepted", scope, observation]
                    verdict = self.score(cbor.decode(cbor.encode(reply)), True, sample)
                    if scope == "state":
                        self.assertIs(verdict, True)
                    else:
                        self.assertTrue(verdict.startswith("incomplete: "))
                    rejection = [sample.case, "rejected", scope, "failure"]
                    self.assertIs(self.score(rejection, True, sample._replace(expected=None)), True)
        sample = Sample("newepoch/valid/epoch-rotation-00000", "NEWEPOCH/rotate/0", {}, fixture.read_bytes())
        swapped = [1, current, previous, None, observed_epoch]
        reply = [sample.case, "accepted", "newEpoch", swapped]
        self.assertEqual(self.score(reply, True, sample), "state: successor mismatch")
        missing_stake = [[empty, empty, empty], pools, governance]
        reply[3] = [1, previous, current, None, [100, [utxo, missing_stake, 0], snap]]
        self.assertEqual(self.score(reply, True, sample), "state: successor mismatch")

    def test_replay_report(self):
        ref = self.ref
        rows = [(ref, [ref.case, "accepted", "utxo", [1, 0, 0, []]])]
        rejected = Sample("utxo/invalid/interval-00001", "UTXO/interval/1", {}, None)
        rows.append((rejected, [rejected.case, "rejected", "utxo", "failure"]))
        results = compare(rows, True)
        self.assertIs(results[rejected.path], True)
        self.assertTrue(results[ref.path].startswith("incomplete: "))
        text = render(results, self.report(results), replay_image="sha256:abc")
        self.assertIn("Haskell replay image `sha256:abc`", text)
        self.assertIn("50.00% (1/2) passed. 1 failed.", text)
        self.assertIn("| UTXO (`utxo`) | 0.00% (0/1) | 100.00% (1/1) | 1 | 1 |", text)
        self.assertIn("| UTXO/interval | 1 | 1 |", text)
        self.assertIn("| incomplete | 1 |", text)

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

    def test_incomplete_and_skipped_fail(self):
        case = self.ref.case
        self.assertEqual(self.score([case, "skip", "unsupported type"], True), "unsupported: unsupported type")
        self.assertEqual(self.score([case, "error", "exception"], True), "error: exception")
        ref = self.ref._replace(case="UTXOS/interval/0", path="utxos/valid/interval-00000")
        self.assertTrue(self.score([ref.case, "accepted", "decision", None], True, ref).startswith("incomplete: "))

    def test_metadata_json_is_strict(self):
        for data in (b'{"version":"2","version":"2"}', b'{"generated_at":1.0}'):
            with self.assertRaises(ValueError):
                strict(data)


if __name__ == "__main__":
    unittest.main()
