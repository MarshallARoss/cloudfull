#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for the Message-me sheet lines of scripts/usage_report.py (spec section 13.7). Fake sessions only.

Run: python3 -m unittest discover -s scripts -p 'test_usage_message_sheet.py'
"""
import os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import sess  # noqa: E402

OLD, NEWV = "1.3.11 (1)", "1.3.12 (1)"
VIEW = {"paywall.shown.onboardingEnd": 1, "savings.paywallDue": 1}
DAY = "2026-12-28"


def fixtures():
    return [
        # BEFORE: cancelled Apple's monthly sheet, then started a trial
        sess("old1", app=OLD, day="2026-12-21", counts={"paywall.shown.onboardingEnd": 1, "purchase.monthly.cancelled": 1, "purchase.monthly.trialStart": 1}),
        sess("old2", app=OLD, day="2026-12-21", counts={"paywall.shown.onboardingEnd": 1, "purchase.monthly.cancelled": 1}),
        # AFTER: saw the sheet, tapped the trial there, trial started from it
        sess("a1", app=NEWV, day=DAY, counts={**VIEW, "purchase.monthly.cancelled": 1, "paywall.messageSheet.shown": 1,
             "paywall.messageSheet.shown.from.onboardingEnd": 1, "paywall.messageSheet.trial": 1,
             "purchase.monthly.trialStart": 1, "purchase.monthly.trialStart.fromMessageSheet": 1},
             facts={"paywall.messageSheet": "1"}),
        # AFTER: saw the sheet, wrote, then bought lifetime
        sess("a2", app=NEWV, day=DAY, counts={**VIEW, "purchase.monthly.cancelled": 1, "paywall.messageSheet.shown": 1,
             "paywall.messageSheet.shown.from.hardGate": 1, "paywall.messageSheet.message": 1, "purchase.lifetime.success": 1},
             facts={"paywall.messageSheet": "1"}),
        # AFTER: saw the sheet, swiped it away; second cancel from the sheet
        sess("a3", app=NEWV, day=DAY, counts={**VIEW, "purchase.monthly.cancelled": 2, "paywall.messageSheet.shown": 1,
             "paywall.messageSheet.shown.from.onboardingEnd": 1, "paywall.messageSheet.trial": 1,
             "paywall.messageSheet.closed": 1, "purchase.monthly.cancelled.fromMessageSheet": 1},
             facts={"paywall.messageSheet": "1"}),
        # AFTER: never cancelled
        sess("a4", app=NEWV, day=DAY, counts={**VIEW}),
    ]


class MessageSheet(unittest.TestCase):
    def text(self):
        return "\n".join(U.numbers_screen_lines(fixtures()))

    def line(self, prefix):
        return next(l for l in self.text().splitlines() if l.strip().startswith(prefix))

    def test_table_1_has_the_monthly_sheet_cancelled_column_in_both_eras(self):
        self.assertIn("monthly sheet cancelled   2", self.line("BEFORE total"))
        self.assertIn("monthly sheet cancelled   3", self.line("AFTER total"))

    def test_counts_line(self):
        l = self.line("shown=3")
        self.assertIn("message=1  trial=2  closed=1", l)
        self.assertIn("hardGate=1", l)
        self.assertIn("onboardingEnd=2", l)

    def test_trial_starts_from_the_sheet_share(self):
        self.assertIn("trial starts from the sheet=1 (33% of shown)", self.text())
        self.assertIn("cancelled again from the sheet=1", self.text())

    def test_installs_that_saw_the_sheet(self):
        l = self.line("installs that saw the sheet")
        self.assertIn("saw the sheet=3", l)
        self.assertIn("later with firstPaid.monthly=0", l)
        self.assertIn("later with purchase.lifetime.success=1", l)

    def test_before_after_share_of_cancelled_installs(self):
        l = self.line("installs that cancelled Apple's monthly sheet")
        self.assertIn("BEFORE (no sheet) 1/2 (50%)", l)
        self.assertIn("AFTER (sheet) 2/3 (67%)", l)

    def test_caveat_line_still_last(self):
        lines = [l for l in U.numbers_screen_lines(fixtures()) if l]
        self.assertTrue(lines[-1].startswith("  Before/after is not a test"))

    def test_every_new_key_counts_as_read(self):
        for k in ("paywall.messageSheet.shown", "paywall.messageSheet.shown.from.hardGate", "paywall.messageSheet.message",
                  "paywall.messageSheet.trial", "paywall.messageSheet.closed",
                  "purchase.monthly.trialStart.fromMessageSheet", "purchase.monthly.cancelled.fromMessageSheet"):
            self.assertTrue(U.count_is_read(k, set(), []), k)

    def test_a_misspelled_key_is_not_read(self):
        self.assertFalse(U.count_is_read("paywall.messageSheet.shown.from.nowhere", set(), []))
        self.assertFalse(U.count_is_read("paywall.messageSheet.clossed", set(), []))


if __name__ == "__main__":
    unittest.main()
