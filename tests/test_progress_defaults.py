import hashlib
import json
import tempfile
import unittest
from pathlib import Path

from tools.build_progress_defaults import (
    card_markers, card_records, pinned, variant_keys, variant_markers,
)


def pin(marker, title, x=0, y=0, image="one"):
    return [marker, 0, "", "", "", x, y, title, "", image]


class ProgressDefaultsTests(unittest.TestCase):
    def test_card_matching_requires_set_edition_and_mutual_distance(self):
        rows = [pin("here", "Set card: Name (Standard)"),
                pin("gold", "Set card: Name (Gold)"),
                pin("other", "Different card: Name (Standard)"),
                pin("away", "Set card: Name (Standard)", x=16)]
        records = [("Set", "Name", 0, 0, "0x00000001")]
        self.assertEqual(card_markers(rows, records), {"here": "0x00000001"})
        with self.assertRaises(ValueError):
            card_markers(rows + [pin("ambiguous", "Set card: Name")], records)
        with self.assertRaises(ValueError):
            card_markers(rows, records * 2)
        with self.assertRaises(ValueError):
            card_markers(rows[1:], records)

    def test_variants_require_name_and_matching_thumbnail(self):
        keys = {"Test": "0x12345678"}
        rows = [pin("one", "Test"), pin("two", "Test")]
        self.assertEqual(variant_markers(rows, keys), ({"one": "0x12345678"}, {"two": "one"}))
        for invalid in [pin("other", "Test", image="other"), pin("unknown", "Other")]:
            with self.assertRaises(ValueError):
                variant_markers(rows + [invalid], keys)

    def test_pinned_text_accepts_crlf_but_rejects_changes(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "text"
            path.write_bytes(b"abc\r\n")
            self.assertEqual(pinned(path, hashlib.sha256(b"abc\n").hexdigest()), "abc\n")
            with self.assertRaises(ValueError):
                pinned(path, "0" * 64)

    def test_catalog_must_corroborate_both_delights_keys(self):
        rows = ['{ "c-%d", 1, 2, 3, "Example", key = 0x%x, note = "Set: Example" },' % (i, i)
                for i in range(478)]
        rows += ['{ "c-other", 1, 2, 3, "%s", note = "Set: Delights. Manual" },' % name
                 for name in ("Cleo", "Lucky")]
        keys = ["%08x" % i for i in range(478)] + ["800d7c8a", "3ff90023"]
        catalog = "\n".join(key + "\t\tcollectible cards" for key in keys)
        source = "\n".join(rows)
        result = card_records(source, catalog)
        self.assertEqual([r[-1] for r in result[-2:]], ["0x800d7c8a", "0x3ff90023"])
        for data, table in [(source, catalog.replace("800d7c8a", "99999999")),
                            (source.replace("Cleo", "Other"), catalog)]:
            with self.assertRaises(ValueError):
                card_records(data, table)

    def test_variant_keys_remain_opaque_and_unique(self):
        rows = ['{ "k-%d", "Variant %d", keys = { 0x%x } },' % (i, i, i) for i in range(130)]
        source = chr(10).join(['{ id = "variant", spots = {', *rows, '} },'])
        self.assertEqual(variant_keys(source)["Variant 15"], "0x0000000f")
        with self.assertRaises(ValueError):
            variant_keys(source.replace("0xf ", "0xe "))

    def test_distributed_file_contains_only_public_fields_and_distinct_keys(self):
        folder = Path(__file__).resolve().parents[1] / "src/lua/random-event-tracker"
        data = json.loads((folder / "auto_progress.defaults.json").read_text(encoding="utf-8"))
        self.assertEqual(set(data), {"build", "cards", "styles", "variants", "links",
                                     "weapon_names", "weapon_discovery", "collectibles", "coordinates"})
        self.assertEqual(data["build"], "1.0.2.1")
        self.assertEqual(len(data["cards"]), 18)
        cards = [key for group in data["cards"].values() for key in group.values()]
        self.assertEqual(len(cards), 480)
        for values, count in [(cards, 480), (data["styles"].values(), 45),
                              (data["variants"].values(), 123), (data["weapon_discovery"].values(), 72)]:
            self.assertEqual(len(values), count)
            self.assertEqual(len(set(values)), count)
            for key in values:
                self.assertRegex(key, "^0x[0-9a-f]{8}$")
        self.assertEqual(data["weapon_names"].keys(), data["weapon_discovery"].keys())
        self.assertEqual(len(data["links"]), 4)
        self.assertTrue(set(data["links"].values()) <= data["variants"].keys())
        self.assertFalse(data["links"].keys() & data["variants"].keys())
