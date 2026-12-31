#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for numbers_screen_lines() of scripts/usage_report.py. Fake sessions only.

Run: python3 -m unittest discover -s scripts -p 'test_usage_numbers_screen.py'
"""
import os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import sess  # noqa: E402

OLD, NEWV = "1.3.11 (1)", "1.3.12 (1)"
VIEW = {"paywall.shown.onboardingEnd": 1}
DAY = "2026-12-28"   # a Monday


def fixtures():
    return [
        # BEFORE: reached the paywall (a view), started a trial
        sess("old", app=OLD, day="2026-12-21", counts={**VIEW, "purchase.monthly.trialStart": 1}),
        # AFTER: saw the screen, band, trial after the band
        sess("shown", app=NEWV, day=DAY, counts={**VIEW, "savings.paywallDue": 1, "onboarding.screen.savings.shown": 1,
             "onboarding.screen.savings.startSaving": 1, "savings.startSaving.years.5": 1, "savings.years.5": 1,
             "paywall.savingsBand.shown": 1, "paywall.savingsBand.shown.from.onboardingEnd": 1,
             "purchase.monthly.trialStart": 1, "purchase.monthly.trialStart.afterSavings": 1},
             facts={"savings.outcome": "shown", "savings.prices": "USA", "savings.tier": "2TB", "savings.libraryGB": "700",
                    "savings.deleteGB": "55", "savings.estimateMs": "900"}),
        sess("under", app=NEWV, day=DAY, counts={**VIEW, "savings.paywallDue": 1, "savings.skip.underFifty": 1},
             facts={"savings.outcome": "skip.underFifty"}),
        sess("notready", app=NEWV, day=DAY, counts={**VIEW, "savings.paywallDue": 1, "savings.skip.notReady": 1,
             "savings.estimate.timedOut": 1}, facts={"savings.outcome": "skip.notReady"}),
        # AFTER: never reached the paywall point
        sess("nopaywall", app=NEWV, day=DAY, counts={"onboarding.screen.welcome.shown": 1}),
        # left out: a legacy install
        sess("legacy", app=NEWV, day=DAY, counts={"savings.paywallDue": 1}, facts={"entitlementAtOpen": "legacy"}),
    ]


class NumbersScreen(unittest.TestCase):
    def text(self, by="week"):
        return "\n".join(U.numbers_screen_lines(fixtures(), by))

    def row(self, prefix, by="week"):
        return next(l for l in self.text(by).splitlines() if l.strip().startswith(prefix))

    def test_savings_path_only_installs_are_left_out_and_updaters_stay(self):
        path_only = sess("pathOnly", app="1.3.15 (1)", day=DAY, counts={**VIEW, "savingsPath.due": 1},
                         facts={"savingsPath.outcome": "shown"})
        # Saw the numbers screen on 1.3.12, updated, then met the path: stays in the old table.
        updater = [sess("updater", app=NEWV, day=DAY, counts={**VIEW, "savings.paywallDue": 1}, facts={"savings.outcome": "shown"}),
                   sess("updater", app="1.3.15 (1)", day="2027-01-04", facts={"savingsPath.outcome": "skip.underTwoTB"})]
        before = "\n".join(U.numbers_screen_lines(fixtures()))
        self.assertEqual("\n".join(U.numbers_screen_lines(fixtures() + [path_only])), before)
        after = "\n".join(U.numbers_screen_lines(fixtures() + updater))
        self.assertNotEqual(after, before)
        total = lambda text: next(l for l in text.splitlines() if l.strip().startswith("AFTER total"))
        self.assertIn("installs   4", total(before))
        self.assertIn("installs   5", total(after))

    def test_empty_without_an_after_install(self):
        self.assertEqual(U.numbers_screen_lines(fixtures()[:1]), [])

    def test_before_install_uses_the_paywall_view(self):
        r = self.row("BEFORE total")
        self.assertIn("installs   1  reached   1", r)
        self.assertIn("trials   1 (100%)", r)

    def test_after_counts(self):
        r = self.row("AFTER total")
        self.assertIn("installs   4  reached   3", r)      # shown, under, notready; the no-paywall install is not reached
        self.assertIn("trials   1 (33%)", r)
        self.assertIn("saw the screen", self.row("AFTER 2026-12-28"))
        self.assertIn("saw the screen 1  skipped: underFifty=1  overMax=0  noFullAccess=0  notReady=1", self.row("AFTER 2026-12-28"))

    def test_trials_not_from_the_sheet_column(self):
        # One AFTER install started its trial from the message sheet, one from the price screen after the numbers screen.
        extra = [
            sess("sheet", app=NEWV, day=DAY, counts={**VIEW, "savings.paywallDue": 1, "purchase.monthly.trialStart": 1,
                 "purchase.monthly.trialStart.fromMessageSheet": 1}, facts={"savings.outcome": "shown"}),
        ]
        text = "\n".join(U.numbers_screen_lines(fixtures() + extra))
        total = next(l for l in text.splitlines() if l.strip().startswith("AFTER total"))
        self.assertIn("trials   2 (50%)  trials not from the sheet   1 (25%)", total)
        shown = next(l for l in text.splitlines() if l.strip().startswith("shown"))
        self.assertIn("trials   2 (100%)  trials not from the sheet   1 (50%)", shown)
        before = next(l for l in text.splitlines() if l.strip().startswith("BEFORE total"))
        self.assertIn("trials   1 (100%)  trials not from the sheet   1 (100%)", before)

    def test_legacy_install_is_left_out(self):
        self.assertIn("installs left out: 1", self.text())

    def test_table_2_by_outcome(self):
        self.assertIn("reached   1  paywall views   1  trials   1 (100%)", self.row("shown"))
        self.assertIn("reached   1", self.row("skip.underFifty"))
        self.assertIn("trials   0 (0%)", self.row("skip.notReady"))

    def test_cross_check_and_band(self):
        t = self.text()
        self.assertIn("savings.paywallDue=3", t)
        self.assertIn("skips: underFifty=1  overMax=0  noFullAccess=0  notReady=1", t)
        self.assertIn("years selected at Start saving: 1=0  5=1  10=0", t)
        self.assertIn("price screen band shown=1", t)
        self.assertIn("after the band (trial starts include trials from the message sheet): trial starts=1  lifetime purchases=0", t)
        self.assertIn("estimate median 900 ms", t)
        self.assertIn("USA=100%", t)

    def test_caveat_line_is_always_last(self):
        lines = [l for l in U.numbers_screen_lines(fixtures()) if l]
        self.assertTrue(lines[-1].startswith("  Before/after is not a test: ads, prices, the store listing and the season change"))

    def test_day_rows_and_week_rows(self):
        self.assertIn("AFTER 2026-12-28", self.text("week"))
        self.assertIn("BEFORE 2026-12-21", self.text("day"))

    def test_every_new_key_counts_as_read(self):
        for k in ("savings.paywallDue", "savings.skip.notReady", "savings.years.10", "savings.startSaving.years.1", "savings.estimate.fewSamples",
                  "paywall.savingsBand.shown.from.hardReplay", "paywall.savingsBand.droppedCompact", "onboarding.screen.savings.startSaving.quick",
                  "purchase.lifetime.success.afterSavings", "purchase.monthly.trialStart.afterSavings", "savings.shown.replay", "savings.startSaving.replay"):
            self.assertTrue(U.count_is_read(k, set(), []), k)


if __name__ == "__main__":
    unittest.main()
