from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import cbor
import typed
from conway import parse_cddl
from dataset import FAMILIES, RULES, Sample, case_paths, full_result, oracle_samples, sample_path, typed_results


class TypedValues(unittest.TestCase):
    def test_cddl_layout(self):
        layout = parse_cddl("event = [slot: 0 .. 10, flag: (bool / null)]")["event"]
        event = typed.normalized(layout, [10, None])
        self.assertEqual(typed.describe(layout, event), {"slot": 10, "flag": None})
        with self.assertRaises(ValueError):
            typed.normalized(layout, [11, True])
        script = typed.normalized("spec-timelock", [2, [[0, 7]]])
        self.assertEqual(typed.describe("spec-timelock", script), ["RequireAnyOf", [["RequireSig", 7]]])

    def test_invalid_cddl(self):
        for source in (
            "", "x = [uint", "x = uint ?", "x = [missing]", "x = uint\nx = bool",
            "x = (y / null)\ny = x", "x = [a: uint, a: bool]", "x = spec-set<uint>",
            "x = 0 ; A\n / 2 ; B", "x = [0] ; A\n / [1] ; A", "x = [0, uint]",
            "deposits = [* (uint / null)]",
        ):
            with self.subTest(source=source), self.assertRaises(ValueError):
                parse_cddl(source)

    def test_integer_boundaries(self):
        for power in (0, 5, 8, 16, 32, 53, 63, 64, 80):
            for delta in (-1, 0, 1):
                n = (1 << power) + delta
                for value in (n, ~n):
                    self.assertEqual(value, cbor.decode(cbor.encode(value)))
        self.assertEqual(cbor.encode(2**64 + 1).hex(), "c249010000000000000001")

    def test_golden_reward(self):
        reward = [1, 0, -3, cbor.Map([[[0, 1], 2]])]
        data = bytes.fromhex("84 01 00 22 a1 82 00 01 02")
        self.assertEqual(cbor.encode(reward), data)
        self.assertEqual(typed.decode("optional-reward-update", data), reward)
        self.assertIsNone(typed.decode("optional-reward-update", b"\xf6"))

    def test_bad_values(self):
        for name, hexdata in [
            ("spec-coin", "f5"), ("slot", "1801"), ("epoch", "0000"), ("slot", "19ff"),
            ("spec-coin", "c24101"), ("spec-coin", "20"), ("spec-coin", "ff"),
            ("external-answers", "83f5f51400"), ("execution-units", "8112"),
            ("spec-credential", "820201"), ("vote", "03"), ("language", "f4"),
            ("deposits", "8282820108018282010802"), ("blocks-made", "a201000101"),
            ("blocks-made", "a202000101"), ("blocks-made", "80"), ("fraction", "d81e820100"),
            ("fraction", "d81e820204"), ("spec-certificates", "9fff"),
        ]:
            with self.subTest(name=name, hexdata=hexdata), self.assertRaises(ValueError):
                typed.decode(name, bytes.fromhex(hexdata))

    def test_paths_and_units(self):
        inputs = {"signal": cbor.encode([4, 8, 3])}
        self.assertEqual(sample_path("POOL/dispatch/69", inputs, True), "pool/valid/dispatch-00069-retire-pool")
        self.assertEqual(sample_path("UTXO/network/5", {}, False), "utxo/invalid/network-00005")
        self.assertEqual(set(RULES["TICK"]["input"]), {"state", "signal"})
        self.assertEqual(set(RULES["SNAP"]["input"]), {"environment", "state"})

    def test_case_inventory(self):
        family = dict(rule="UTXO", family="interval", count=1)
        with tempfile.TemporaryDirectory() as tmp, patch("dataset.RULES", {"UTXO": {}}), patch("dataset.FAMILIES", [family]):
            root = Path(tmp)
            valid = root / "utxo/valid/interval-00000"
            valid.mkdir(parents=True)
            self.assertEqual(list(case_paths(root)), [("UTXO", "UTXO/interval/0", "utxo/valid/interval-00000")])
            (root / "utxo/invalid/interval-00000").mkdir(parents=True)
            with self.assertRaisesRegex(ValueError, "duplicate case"):
                list(case_paths(root))
            valid.rename(valid.with_name("interval-00001"))
            with self.assertRaisesRegex(ValueError, "extra cases"):
                list(case_paths(root))
            family["count"] = 3
            with self.assertRaisesRegex(ValueError, "missing case UTXO/interval/2"):
                list(case_paths(root))

    def test_equal_size_axis_drift(self):
        interval = next(f for f in FAMILIES if f["rule"] == "UTXO" and f["family"] == "interval")
        with patch("dataset.FAMILIES", [interval]):
            for axes in ([["slot", 3], ["upper", 4], ["lower", 4]], [["slot", 3], ["bounds", 16]]):
                with self.assertRaisesRegex(ValueError, "unexpected product at UTXO/interval"):
                    next(oracle_samples(iter([["UTXO", "interval", axes]])))

    def test_native_sequence(self):
        sample = Sample("tick/valid/slots-00000", "TICK/slots/0",
                        dict(state=b"\x80", signal=cbor.encode(4320)), None)
        data = sample.request()
        row = ["TICK/slots/0", [], [], 4320, [True, True, 20]]
        self.assertEqual(list(cbor.sequence(data * 2)), [row, row])
        self.assertEqual(data, sample._replace(expected=b"\xf6").request())
        with self.assertRaises(ValueError):
            list(cbor.sequence(data + data[:-1]))
        with self.assertRaises(ValueError):
            cbor.decode(data * 2)

    def test_collection_order(self):
        first, second = [[1, 8], 5], [[1, 9], 5]

        def state(deposits):
            return cbor.encode([cbor.Map(), 1, deposits, 0])

        sample = Sample("utxo/valid/deposits-00000", "UTXO/deposits/0", {}, state([first, second]))
        self.assertIs(full_result(sample, state([second, first]))[0], True)
        self.assertEqual(full_result(sample, state([first]))[0], "state: successor mismatch")

        def pool(owners):
            value = [owners, 1, cbor.Rational((1, 2)), 1, [0, 1]]
            return typed.decode("pool-parameters", cbor.encode(value), normalize=True)

        self.assertEqual(pool([1, 2]), pool([2, 1]))
        with self.assertRaises(ValueError):
            pool([1, 1])
        certs = [[4, 8, 3], [4, 9, 3]]
        self.assertNotEqual(typed.decode("spec-certificates", cbor.encode(certs), normalize=True),
                            typed.decode("spec-certificates", cbor.encode(certs[::-1]), normalize=True))

    def test_canonical_states(self):
        def pool(owners):
            return cbor.encode([owners, 1, cbor.Rational((1, 2)), 1, [0, 1]])

        canonical = typed.canonical("pool-parameters", pool([2, 1]))
        self.assertEqual(canonical, pool([1, 2]))
        self.assertEqual(typed.canonical("pool-parameters", canonical), canonical)
        entries = [[[0, [0, 1]], 2], [[1, 8], 5]]
        self.assertEqual(typed.canonical("deposits", cbor.encode(entries[::-1])), cbor.encode(entries))
        certs = [[4, 9, 3], [4, 8, 3]]
        self.assertEqual(typed.canonical("spec-certificates", cbor.encode(certs)), cbor.encode(certs))

    def test_filtered_outputs(self):
        sample = Sample("pool/valid/dispatch-00000", "POOL/dispatch/0", {}, bytes.fromhex("83a0a0a201040203"))
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            case = root / "pool/dispatch-00000"
            case.mkdir(parents=True)
            state = case / "state.pool-state.cbor"
            state.write_bytes(bytes.fromhex("83a0a0a202030104"))
            with self.assertRaisesRegex(ValueError, "unordered"):
                typed.decode("pool-state", state.read_bytes())
            with self.assertRaisesRegex(ValueError, "wrong rule directories"):
                list(typed_results(root, [sample]))
            [(ref, data)] = typed_results(root, [sample], rules=["POOL"])
            self.assertIs(full_result(ref, data)[0], True)
            state.write_bytes(bytes.fromhex("83a0a0a201030104"))
            with self.assertRaisesRegex(ValueError, "duplicate map key"):
                list(typed_results(root, [sample], rules=["POOL"]))

    def test_diagnostics_never_pass_as_rejections(self):
        sample = Sample("pool/invalid/dispatch-00000", "POOL/dispatch/0", {}, None)
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            case = root / "pool/dispatch-00000"
            case.mkdir(parents=True)
            for name in ("error", "unsupported"):
                marker = case / name
                marker.write_bytes(b" ")
                with self.assertRaisesRegex(ValueError, "empty diagnostic"):
                    list(typed_results(root, [sample], rules=["POOL"]))
                marker.write_bytes(b"no result")
                [(ref, data)] = typed_results(root, [sample], rules=["POOL"])
                self.assertEqual(full_result(ref, data)[0], f"{name}: no result")
                marker.unlink()

    def test_nested_set_duplicates(self):
        def entry(members):
            action = [4, cbor.Map(), members, cbor.Rational((1, 2))]
            return [[5, 0], [[cbor.Map()] * 3, [0, [0, 1]], 2, action, [0, 0]]]

        root = Path(__file__).resolve().parents[1] / "dataset/conway"
        ne = cbor.decode((root / "newepoch/valid/epoch-rotation-00000/expected/state.new-epoch-state.cbor").read_bytes())
        keys = [[0, 1], [0, 2]]
        removed = [entry(keys), entry(keys[::-1])]
        with self.assertRaisesRegex(ValueError, "duplicate collection key"):
            typed.decode("ratify-state", cbor.encode([ne[3][3], removed, False]))

    def test_explicit_rejection_and_null_success(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for rule in RULES:
                (root / rule.lower()).mkdir()
            case = root / "rupd" / "reward-window-00000"
            case.mkdir()
            sample = Sample("rupd/valid/reward-window-00000", "RUPD/window/0", {}, b"\xf6")

            def read():
                [(ref, data)] = typed_results(root, [sample])
                return full_result(ref, data)[0]

            with self.assertRaises(ValueError):
                read()
            marker = case / "rejected"
            marker.write_bytes(b"invalid")
            with self.assertRaises(ValueError):
                read()
            marker.write_bytes(b"")
            self.assertEqual(read(), "transition: rejected a valid input")
            state = case / "state.optional-reward-update.cbor"
            state.write_bytes(b"\xf6")
            with self.assertRaises(ValueError):
                read()
            marker.unlink()
            self.assertIs(read(), True)
            state.write_bytes(b"\x80")
            with self.assertRaises(ValueError):
                read()
