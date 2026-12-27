#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for scripts/icloud_prices.py. No network.

Run: python3 -m unittest scripts/test_icloud_prices.py -v
"""
import json, os, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import icloud_prices as P  # noqa: E402

FIXTURE = os.path.join(HERE, "fixtures", "icloud_prices_small.html")
# The small page names these rows. The euro-area list adds 19 codes. Kosovo adds XKS.
SMALL_TERRITORIES = ["USA", "BRA", "JPN", "BGR", "HRV", "XKS"] + sorted(P.EURO_AREA)


def page():
    with open(FIXTURE, encoding="utf-8") as f:
        return f.read()


class ParseTests(unittest.TestCase):
    def test_prices_keep_the_printed_form(self):
        table, problems, unmapped = P.build_table(page(), "2026-12-26", SMALL_TERRITORIES)
        self.assertEqual(problems, [])
        self.assertEqual(unmapped, [])
        bra = table["storefronts"]["BRA"]
        self.assertEqual(bra["currency"], "BRL")
        self.assertEqual(bra["monthly"]["50GB"], "5.90")
        self.assertEqual(table["storefronts"]["JPN"]["monthly"]["2TB"], "1800")
        self.assertEqual(table["read_on"], "2026-12-26")
        self.assertEqual(table["page_date"], "December 14, 2026")

    def test_default_is_the_us_row(self):
        table, _, _ = P.build_table(page(), "2026-12-26", SMALL_TERRITORIES)
        self.assertEqual(table["USD default"]["currency"], "USD")
        self.assertEqual(table["USD default"]["monthly"], table["storefronts"]["USA"]["monthly"])

    def test_euro_area_and_kosovo_rows(self):
        table, _, _ = P.build_table(page(), "2026-12-26", SMALL_TERRITORIES)
        deu = table["storefronts"]["DEU"]
        self.assertEqual((deu["currency"], deu["basis"]), ("EUR", "Euro row"))
        self.assertEqual(deu["monthly"]["50GB"], "0.99")
        self.assertEqual(table["storefronts"]["XKS"]["basis"], "Kosovo row")
        self.assertEqual(table["storefronts"]["XKS"]["currency"], "USD")
        # Bulgaria stays in the page's own currency. The app handles the euro change.
        self.assertEqual(table["storefronts"]["BGR"]["currency"], "BGN")
        self.assertEqual(table["storefronts"]["HRV"]["currency"], "EUR")

    def test_a_missing_territory_fails(self):
        _, problems, _ = P.build_table(page(), "2026-12-26", SMALL_TERRITORIES + ["ZZZ"])
        self.assertTrue(any("ZZZ" in p for p in problems), problems)

    def test_a_row_outside_the_list_fails(self):
        _, problems, _ = P.build_table(page(), "2026-12-26", [t for t in SMALL_TERRITORIES if t != "JPN"])
        self.assertTrue(any("JPN" in p for p in problems), problems)

    def test_an_unmapped_name_is_reported(self):
        bad = page().replace("Brazil (BRL)", "Atlantis (BRL)")
        _, problems, unmapped = P.build_table(bad, "2026-12-26", SMALL_TERRITORIES)
        self.assertEqual(unmapped, ["Atlantis"])
        self.assertTrue(any("Atlantis" in p for p in problems))

    def test_a_bad_currency_fails(self):
        bad = page().replace("Brazil (BRL)", "Brazil (REAL$)")
        _, problems, _ = P.build_table(bad, "2026-12-26", SMALL_TERRITORIES)
        self.assertTrue(problems)

    def test_a_missing_euro_row_raises(self):
        bad = page().replace("Euro<sup>3</sup> (Euro)", "Eurozone<sup>3</sup> (Euro)")
        with self.assertRaises(P.TableError):
            P.build_table(bad, "2026-12-26", SMALL_TERRITORIES)

    def test_the_real_territory_list(self):
        self.assertEqual(len(P.TERRITORIES), 175)
        self.assertEqual(len(set(P.TERRITORIES)), 175)
        self.assertTrue(set(P.EURO_AREA) <= set(P.TERRITORIES))


class FileTests(unittest.TestCase):
    def test_write_then_check(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = os.path.join(tmp, "prices.json")
            # The small page has too few rows for the real list, so build the file by hand.
            table, problems, _ = P.build_table(page(), "2026-12-26", SMALL_TERRITORIES)
            self.assertEqual(problems, [])
            with open(out, "w", encoding="utf-8") as f:
                f.write(P.dump(table))
            with open(out, encoding="utf-8") as f:
                again = json.load(f)
            self.assertEqual(again, table)
            self.assertTrue(P.same_table(again, dict(table, read_on="2027-01-01")))
            changed = json.loads(json.dumps(table))
            changed["storefronts"]["BRA"]["monthly"]["50GB"] = "5.99"
            self.assertFalse(P.same_table(changed, table))


class BundledFileTests(unittest.TestCase):
    """The file the app ships, checked without the network."""

    def setUp(self):
        with open(P.DEFAULT_OUT, encoding="utf-8") as f:
            self.table = json.load(f)

    def test_every_territory_has_a_row(self):
        self.assertEqual(sorted(self.table["storefronts"]), sorted(P.TERRITORIES))

    def test_rows_are_valid(self):
        for code, row in self.table["storefronts"].items():
            self.assertRegex(row["currency"], r"^[A-Z]{3}$", code)
            self.assertEqual(list(row["monthly"]), list(P.TIERS), code)
            values = [float(v) for v in row["monthly"].values()]
            self.assertEqual(values, sorted(set(values)), code)

    def test_us_default(self):
        self.assertEqual(self.table["USD default"]["monthly"]["50GB"], "0.99")


if __name__ == "__main__":
    unittest.main()
