#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for scripts/appstore_sources.py. No network, no keys.

Run: python3 -m unittest scripts/test_appstore_sources.py -v
"""
import os, sys, unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import appstore_sources as A  # noqa: E402

STD_HEAD = "Date\tApp Name\tApp Apple Identifier\tDownload Type\tApp Version\tDevice\tPlatform Version\tSource Type\tPage Type\tPre-Order\tTerritory\tCounts"
DET_HEAD = "Date\tApp Name\tApp Apple Identifier\tDownload Type\tApp Version\tDevice\tPlatform Version\tSource Type\tSource Info\tCampaign\tPage Type\tPage Title\tPre-Order\tTerritory\tCounts"
PUR_HEAD = "Date\tApp Name\tPurchase Type\tSource Type\tCampaign\tPurchases\tProceeds in USD\tPaying Users"


def std(*rows):
    out = [STD_HEAD]
    for date, dtype, src, n in rows:
        out.append(f"{date}\tCloudfull\t1\t{dtype}\t1.1\tiPhone\t27\t{src}\tProduct page\tNo\tUS\t{n}")
    return "\n".join(out)


def det(*rows):
    out = [DET_HEAD]
    for date, dtype, src, camp, n in rows:
        out.append(f"{date}\tCloudfull\t1\t{dtype}\t1.1\tiPhone\t27\t{src}\t\t{camp}\tProduct page\t\tNo\tUS\t{n}")
    return "\n".join(out)


STANDARD = std(
    ("2026-12-05", "First-time download", "App referrer", 20),
    ("2026-12-05", "First-time download", "App Store search", 3),
    ("2026-12-05", "First-time download", "App Store browse", 1),
    ("2026-12-06", "First-time download", "Web referrer", 2),
    ("2026-12-06", "Redownload", "App Store search", 2),
    ("2026-12-06", "Auto-update", "App Store search", 40),
)


class SourceTotalsTests(unittest.TestCase):
    def test_standard_wins_over_sparse_detailed(self):
        detailed = det(("2026-12-06", "Auto-update", "App Store search", "", 6))
        s = A.summarize_texts([STANDARD], [], [detailed], [])
        self.assertEqual(s["by_source"], {"App referrer": 20, "App Store search": 3, "App Store browse": 1, "Web referrer": 2})
        self.assertEqual(s["redownloads"], 2)
        self.assertEqual(s["date_from"], "2026-12-05")
        self.assertEqual(s["date_to"], "2026-12-06")

    def test_detailed_campaign_rows_fill_by_campaign(self):
        detailed = det(("2026-12-06", "First-time download", "App Store search", "cfwas-homebutton", 7),
                       ("2026-12-06", "Redownload", "App Store search", "cfwas-homebutton", 1),
                       ("2026-12-06", "First-time download", "App referrer", "", 9))
        s = A.summarize_texts([STANDARD], [], [detailed], [])
        self.assertTrue(s["has_campaign_column"])
        self.assertEqual(s["by_campaign"], {"cfwas-homebutton": {"downloads": 7, "redownloads": 1, "purchases": 0, "proceeds": 0.0, "paying_users": 0}})
        # Source totals still come from Standard only.
        self.assertEqual(s["by_source"]["App referrer"], 20)
        self.assertEqual(s["redownloads"], 2)

    def test_standard_missing_falls_back_to_detailed(self):
        detailed = det(("2026-12-06", "First-time download", "App Store search", "c1", 8),
                       ("2026-12-06", "Redownload", "Web referrer", "", 3))
        s = A.summarize_texts([], [], [detailed], [])
        self.assertEqual(s["by_source"], {"App Store search": 8})
        self.assertEqual(s["redownloads"], 3)
        self.assertEqual(s["by_campaign"]["c1"]["downloads"], 8)

    def test_no_campaign_column_in_standard_only(self):
        s = A.summarize_texts([STANDARD], [])
        self.assertFalse(s["has_campaign_column"])
        self.assertEqual(s["by_campaign"], {})

    def test_old_call_form_still_works(self):
        detailed = det(("2026-12-06", "First-time download", "App Store search", "c1", 8))
        s = A.summarize_texts([detailed], [])
        self.assertEqual(s["by_source"], {"App Store search": 8})
        self.assertEqual(s["by_campaign"]["c1"]["downloads"], 8)
        self.assertTrue(s["has_campaign_column"])


class PurchaseTests(unittest.TestCase):
    def test_purchases_total_from_standard_campaigns_from_detailed(self):
        std_p = PUR_HEAD + "\n2026-12-06\tCloudfull\tPaid\tApp Store search\t\t5\t30.0\t5"
        det_p = PUR_HEAD + "\n2026-12-06\tCloudfull\tPaid\tApp Store search\tc1\t2\t12.0\t2"
        s = A.summarize_texts([STANDARD], [std_p], [], [det_p])
        self.assertEqual(s["purchases"], 5)
        self.assertEqual(s["by_campaign"]["c1"]["purchases"], 2)
        self.assertEqual(s["by_campaign"]["c1"]["proceeds"], 12.0)

    def test_purchases_fall_back_to_detailed(self):
        det_p = PUR_HEAD + "\n2026-12-06\tCloudfull\tPaid\tApp Store search\tc1\t2\t12.0\t2"
        s = A.summarize_texts([STANDARD], [], [], [det_p])
        self.assertEqual(s["purchases"], 2)


class WantTests(unittest.TestCase):
    def test_real_names_match(self):
        self.assertEqual(A._want("App Downloads Standard"), ("downloads", False))
        self.assertEqual(A._want("App Downloads Detailed"), ("downloads", True))
        self.assertEqual(A._want("App Store Purchases Standard"), ("purchases", False))
        self.assertEqual(A._want("app store purchases detailed"), ("purchases", True))

    def test_other_reports_do_not_match(self):
        for name in ("Streaming Downloads Performance", "App Store Pre-Orders Standard",
                     "App Store Pre-Orders Detailed", "App Store Installation and Deletion Standard", "", None):
            self.assertIsNone(A._want(name), name)


if __name__ == "__main__":
    unittest.main()
