#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for the streak block (streak_lines) of scripts/usage_report.py. Fake sessions only.

Run: python3 -m unittest discover -s scripts -p 'test_usage_streak.py'
"""
import os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import sess  # noqa: E402


def text(S): return "\n".join(U.streak_lines(S))


class StreakLinesTest(unittest.TestCase):
    def test_no_data_yet(self):
        out = U.streak_lines([sess("a", counts={"swipes.videos": 3})])
        self.assertEqual(len(out), 2)
        self.assertIn("no data yet", out[0])

    def test_top_bands_and_no_id(self):
        S = []
        for i, best in enumerate([1, 2, 5, 9, 31, 40]):
            S.append(sess(f"inst-secret-{i}", facts={"streak.best": str(best), "streak.current": "1", "start.path": "B" if i % 2 else "A"}))
        S.append(sess("inst-secret-4", day="2026-12-11", facts={"streak.best": "31", "streak.current": "2"}))
        t = text(S)
        self.assertNotIn("inst-secret", t)
        self.assertIn("1=1  2=1  3-6=1  7-29=1  30+=2", t)
        top = [l for l in t.splitlines() if l.strip()[:2].rstrip().isdigit() and "US" in l]
        self.assertEqual(len(top), 6)
        self.assertIn("40", top[0])
        self.assertTrue(top[1].split()[1] == "31" and top[1].split()[2] == "2")   # newest session current

    def test_top_is_cut_to_10(self):
        S = [sess(f"i{i}", facts={"streak.best": str(i + 1)}) for i in range(15)]
        top = [l for l in U.streak_lines(S) if "US" in l]
        self.assertEqual(len(top), 10)

    def test_broken_and_back(self):
        S = [sess("a", day="2026-12-10", counts={"streak.broken": 1}, facts={"streak.best": "4"}),
             sess("a", day="2026-12-12", facts={"streak.best": "4"}),
             sess("b", day="2026-12-10", counts={"streak.broken": 1}, facts={"streak.best": "2"})]
        self.assertIn("Broken streaks: 2; opened the app again on a later day after that: 1 (50%)", text(S))

    def test_counters(self):
        S = [sess("a", facts={"streak.best": "3", "streakReminderOn": "1"},
                  counts={"cleared.shown.plan": 2, "cleared.shown.reached": 1, "cleared.share": 1, "cleared.closed": 3,
                          "binTip.shown": 4, "binTip.tapped": 1, "binCard.shown": 2, "nextPlan.showMeHow": 1,
                          "nextPlan.planLink": 2, "nextPlan.link.direct": 1, "nextPlan.link.steps": 1,
                          "streakReminder.on": 1, "streakReminder.off": 1})]
        t = text(S)
        for part in ("shown plan=2  near=0  total=0  reached=1  closed=3  share taps=1", "shown=4 tapped=1 (25%)  bin card shown=2",
                     "\"Show me how\" taps=1  plan link taps=2", "direct=1 subscriptions=0 steps=1",
                     "switched on=1 off=1", "installs with it on=1 off=0"):
            self.assertIn(part, t)

    def test_paid_and_excluded(self):
        S = [sess("p", facts={"streak.best": "8", "firstPaid.monthly": "1"}, counts={"firstPaid.monthly": 1}),
             sess("x", facts={"streak.best": "99", "entitlement": "debug"})]
        t = text(S)
        self.assertIn("paid", [l for l in t.splitlines() if " 8 " in l][0])
        self.assertNotIn("99", t)


if __name__ == "__main__":
    unittest.main()
