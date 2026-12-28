#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for the start test table (start_path_lines) of scripts/usage_report.py. Fake sessions only.

Run: python3 -m unittest discover -s scripts -p 'test_usage_start_paths.py'
"""
import datetime, os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import sess  # noqa: E402

APP, DAY = "1.3.15 (1)", "2027-01-04"
ASOF = datetime.date(2027, 1, 20)   # installs of DAY are 16 days old
TRIAL = {"purchase.monthly.trialStart": 1, "purchase.monthly.success": 1}
VIEW = {"paywall.shown.onboardingEnd": 1}


def inst(name, letter="A", counts=None, facts=None, day=DAY, source="apple", app=APP, dsi=0):
    f = {"onboardingFlowVersion": "2"}
    if letter: f.update({"start.path": letter, "start.pathSource": source})
    f.update(facts or {})
    return sess(name, app=app, day=day, counts={**VIEW, **(counts or {})}, facts=f, dsi=dsi)


def many(prefix, letter, n, buyers, **kw):
    return [inst(f"{prefix}{i}", letter, TRIAL if i < buyers else None,
                 {"daysToFirst.purchase": "0"} if i < buyers else None, **kw) for i in range(n)]


def text(S, asof=ASOF, **kw):
    return "\n".join(U.start_path_lines(S, asof, **kw))


def row(S, label, **kw):
    """The [A, B] cells of the first row that starts with `label`."""
    l = next(l for l in text(S, **kw).splitlines() if l.strip().startswith(label))
    return l[46:64].strip(), l[64:].strip()


class StartPaths(unittest.TestCase):
    def test_zero_installs_is_one_line(self):
        for S in ([], [inst("old", None, app="1.3.14 (1)")]):
            lines = [l for l in U.start_path_lines(S, ASOF) if l]
            self.assertEqual(lines, ["Start test: path A against path B (new App Store installs): no install has a letter yet"])

    def test_one_path_empty_does_not_divide_by_zero(self):
        S = [inst("a", "A")]
        self.assertEqual(row(S, "new installs with a letter"), ("1", "0"))
        self.assertEqual(row(S, "started a trial"), ("0 (0%)", "0 (–)"))
        self.assertIn("No interval", text(S))
        self.assertIn("too early to say", text(S))

    def test_a_and_b_counts(self):
        S = [inst("a1", "A", {**TRIAL, "bin.emptiedCount": 1, "firstPaid.monthly": 1}, {"daysToFirst.purchase": "0", "savings.outcome": "shown"}),
             inst("a2", "A", {"purchase.lifetime.success": 1}, {"daysToFirst.purchase": "1", "savings.outcome": "skip.notReady"}),
             inst("b1", "B", {"paywall.dismissed.from.onboardingEnd": 1, "paywall.shown.eachOpen": 3, "start.tip.swipe": 1,
                              "start.tip.emptyBin": 1, "start.cleared.shown": 1, "bin.emptiedCount": 1},
                  {"onboardingPaywallResult": "dismissed"}),
             inst("b2", "B", {"firstPaid.monthly": 1, "purchase.monthly.success": 1}, {"daysToFirst.purchase": "2"})]
        # A second session of b1 on a later day.
        S.append(inst("b1", "B", day="2027-01-06", dsi=2))
        want = {"new installs with a letter": ("2", "2"), "saw the first price": ("2 (100%)", "2 (100%)"),
                "closed the first price": ("-", "1 (50%)"), "saw the price again": ("-", "1 (50%)"),
                "tip done: swipe": ("-", "1 (50%)"), "tip done: keep": ("-", "0 (0%)"), "emptied the bin": ("1 (50%)", "1 (50%)"),
                '"You cleared" shown': ("-", "1 (50%)"), "numbers screen shown": ("1 (50%)", "0 (0%)"),
                "numbers screen skipped: notReady": ("1 (50%)", "0 (0%)"), "used the app on a later day": ("0 (0%)", "1 (50%)"),
                "started a trial": ("1 (50%)", "0 (0%)"), "paid monthly without": ("0 (0%)", "1 (50%)"),
                "bought lifetime": ("1 (50%)", "0 (0%)"), "paid monthly after": ("1 (50%)", "0 (0%)"),
                "first 7 days": ("100.0 (2/2)", "50.0 (1/2)")}
        for label, cells in want.items():
            self.assertEqual(row(S, label), cells, label)

    def test_coin_installs_are_counted_and_left_out_of_the_check(self):
        S = many("a", "A", 2, 0) + [inst("c", "A", TRIAL, {"daysToFirst.purchase": "0"}, source="coin")] + many("b", "B", 2, 1)
        self.assertEqual(row(S, "of these, letter from a coin"), ("1", "0"))
        t = text(S)
        main, check = t.split("CHECK:")
        self.assertIn("33.3 (1/3)", main)
        self.assertIn("0.0 (0/2)", check)
        self.assertIn("50.0 (1/2)", check)

    def test_incomplete_7_days(self):
        S = [inst("old", "A"), inst("new", "A", TRIAL, {"daysToFirst.purchase": "0"}, day="2027-01-18")]
        self.assertEqual(row(S, "first 7 days")[0], "0.0 (0/1)")
        self.assertEqual(row(S, "all installs so far")[0], "50.0 (1/2)")
        self.assertIn("NOT COMPLETE YET", text(S))

    def test_a_purchase_after_day_6_is_not_in_the_main_line(self):
        S = [inst("late", "A", TRIAL, {"daysToFirst.purchase": "7"}),
             inst("nofact", "B"), inst("nofact", "B", TRIAL, day="2027-01-13", dsi=9)]
        self.assertEqual(row(S, "first 7 days"), ("0.0 (0/1)", "0.0 (0/1)"))
        self.assertEqual(row(S, "all installs so far"), ("100.0 (1/1)", "100.0 (1/1)"))

    def test_no_letter_is_a_separate_count(self):
        S = [inst("a", "A"), inst("none", None),
             inst("oldbuild", None, app="1.3.14 (1)"),       # a version with no test
             inst("updated", None, dsi=30)]                  # not a new install
        T = U.start_path_counts(S, ASOF)
        self.assertEqual((len(T["A"]), len(T["B"]), T["noLetter"]), (1, 0, 1))
        self.assertIn("with NO letter (in neither column): 1", text(S))

    def test_testflight_simulator_debug_and_owner_are_left_out(self):
        sim = inst("sim", "B"); sim["device"] = "arm64"
        S = [inst("a", "A"),
             inst("tf", "B", facts={"installChannel": "testFlight"}),
             inst("dbg", "B", facts={"installChannel": "debug"}),
             sim,
             inst("owner", "B", facts={"entitlementAtOpen": "legacy"}),
             # a tester: one App Store session and one TestFlight session
             inst("tester", "B"), inst("tester", "B", facts={"installChannel": "testFlight"}, day="2027-01-05", dsi=1)]
        U.tag_channels(S)
        T = U.start_path_counts(S, ASOF)
        self.assertEqual((len(T["A"]), len(T["B"])), (1, 0))

    def test_installs_older_than_the_pull_are_left_out(self):
        S = [inst("a", "A", day="2027-01-02", dsi=5), inst("b", "B")]
        T = U.start_path_counts(S, ASOF, start="2027-01-01")
        self.assertEqual((len(T["A"]), len(T["B"]), T["beforePull"]), (0, 1, 1))


class Verdict(unittest.TestCase):
    def test_under_100_complete_is_too_early_even_with_a_clear_gap(self):
        self.assertEqual(U.start_verdict(0, 99, 50, 500), "too early to say")
        self.assertIn("too early to say", text(many("a", "A", 99, 0) + many("b", "B", 100, 50)))

    def test_interval_with_zero_is_too_early(self):
        self.assertEqual(U.start_verdict(10, 200, 12, 200), "too early to say")

    def test_a_clear_gap_names_the_higher_path(self):
        self.assertEqual(U.start_verdict(5, 200, 40, 200), "B is higher than A")
        self.assertEqual(U.start_verdict(40, 200, 5, 200), "A is higher than B")
        self.assertIn("Result: B is higher than A.", text(many("a", "A", 100, 2) + many("b", "B", 100, 30)))

    def test_incomplete_installs_do_not_count_toward_100(self):
        S = many("a", "A", 100, 0) + many("b", "B", 100, 50, day="2027-01-18")
        self.assertIn("too early to say", text(S))

    def test_newcombe(self):
        lo, hi = U.newcombe_diff(48, 80, 56, 70)   # Newcombe 1998 example: 56/70 - 48/80
        self.assertAlmostEqual(lo, 0.0524, places=4)
        self.assertAlmostEqual(hi, 0.3339, places=4)
        self.assertIsNone(U.newcombe_diff(0, 0, 1, 10))


class Keys(unittest.TestCase):
    def test_every_new_key_counts_as_read(self):
        keys = [f"start.tip.{t}" for t in U.START_TIPS] + ["start.cleared.shown", "start.cleared.closed", "start.firstFilter.dropped",
                "paywall.shown.eachOpen", "purchase.monthly.from.eachOpen", "purchase.lifetime.from.eachOpen",
                "paywall.dismissed.from.eachOpen", "firstPaid.monthly.from.eachOpen"]
        for k in keys:
            self.assertTrue(U.count_is_read(k, set(), []), k)
        self.assertFalse(U.count_is_read("start.tip.swpie", set(), []))


if __name__ == "__main__":
    unittest.main()
