#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for the "First paywall funnel" of scripts/usage_report.py and
scripts/usage_dashboard.py. No network, no keys, fake sessions only.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""
import datetime, os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import sess, ud_namespace, F2, NEW  # noqa: E402

TODAY = datetime.date(2026, 12, 16)      # "today" in Los Angeles; yesterday = 2026-12-15
DAY = "2026-12-15"
SHOWN = {"paywall.shown.onboardingEnd": 1}
SCREENS = {f"onboarding.screen.{s}.shown": 1 for s in U.ONB_SCREENS}


def inst(name, counts=None, facts=None, day=DAY, entitlement=None):
    f = {**F2, **(facts or {})}
    if entitlement: f["entitlementAtOpen"] = entitlement
    return sess(name, app=NEW, counts=counts, facts=f, day=day)


class Funnel(unittest.TestCase):
    def rows(self, installs, window="yesterday"):
        F = U.first_paywall_funnel(installs, TODAY)
        return F["windows"][window]

    def one(self, counts=None, facts=None, **kw):
        return U.funnel_bucket([inst("a", counts, facts, **kw)])

    def test_1_dropped_before_the_paywall_with_last_screen(self):
        c = {"onboarding.screen.welcome.shown": 1, "onboarding.screen.whatItDoes.shown": 1, "onboarding.screen.howItWorks.shown": 1}
        self.assertEqual(self.one(c), ("dropped_before", "howItWorks"))
        self.assertEqual(self.one({"onboarding.screen.subscribe.shown": 1, "onboarding.screen.welcome.shown": 1}), ("dropped_before", "subscribe"))
        self.assertEqual(self.one({"gateScreen.welcome.shown": 1}), ("dropped_before", "none"))

    def test_2_closed_the_app_at_the_paywall(self):
        self.assertEqual(self.one({**SCREENS, **SHOWN, "paywall.leftApp.from.onboardingEnd": 1})[0], "closed_at_paywall")
        self.assertEqual(self.one({**SCREENS, **SHOWN}, {"onboardingPaywallResult": "lost"})[0], "closed_at_paywall")
        # a quit, a relaunch and a second show is still the same row
        self.assertEqual(self.one({**SCREENS, "paywall.shown.onboardingEnd": 2})[0], "closed_at_paywall")

    def test_3_hit_x_and_not_paid(self):
        self.assertEqual(self.one({**SCREENS, **SHOWN, "paywall.dismissed.from.onboardingEnd": 1, "onboarding.completed": 1},
                                  {"onboardingPaywallResult": "dismissed"})[0], "hit_x")

    def test_4_paid_on_the_first_show(self):
        self.assertEqual(self.one({**SHOWN, "purchase.lifetime.from.onboardingEnd": 1, "firstPaid.lifetime": 1,
                                   "firstPaid.lifetime.from.onboardingEnd": 1}, {"onboardingPaywallResult": "purchased"})[0], "paid_first")

    def test_5_paid_later_by_source_and_days(self):
        counts = {**SHOWN, "paywall.dismissed.from.onboardingEnd": 1, "onboarding.completed": 1,
                  "firstPaid.monthly": 1, "firstPaid.monthly.from.keep": 1}
        rs = [inst("a", counts, {"onboardingPaywallResult": "dismissed", "daysToFirst.paid": "3"})]
        self.assertEqual(U.funnel_bucket(rs)[0], "paid_later")
        W = self.rows(rs)
        self.assertEqual(W["paidLater"], [{"from": ["keep"], "days": 3}])

    def test_side_rows(self):
        self.assertEqual(self.one(SHOWN, {"onboardingPaywallResult": "autoSkipped"})[0], "autoSkipped")
        self.assertEqual(self.one({"onboarding.autoSkip.subscribe": 1, **SCREENS})[0], "autoSkipped")
        self.assertEqual(self.one({"onboarding.screen.subscribe.unlocked": 1, **SCREENS})[0], "autoSkipped")
        self.assertEqual(self.one(SHOWN, {"onboardingPaywallResult": "restored"})[0], "restored")
        self.assertEqual(self.one(SHOWN, {"onboardingPaywallResult": "unlockedElsewhere"})[0], "unlockedElsewhere")
        self.assertEqual(self.one(SHOWN, {"onboardingPaywallResult": "dismissedNoPlans"})[0], "deadEndNoPlans")
        self.assertEqual(self.one(SHOWN, {"onboardingPaywallResult": "dismissedPending"})[0], "deadEndPending")

    def test_unknown_when_nothing_fits(self):
        self.assertEqual(self.one({})[0], "unknown")                                   # never started
        self.assertEqual(self.one({**SHOWN, "onboarding.completed": 1})[0], "unknown")  # feed with no dismiss, no result

    def test_every_install_in_exactly_one_row_and_sum_check(self):
        cases = [
            ({"onboarding.screen.welcome.shown": 1}, {}),
            ({**SCREENS, **SHOWN}, {}),
            ({**SHOWN, "paywall.dismissed.from.onboardingEnd": 1}, {"onboardingPaywallResult": "dismissed"}),
            ({**SHOWN, "purchase.monthly.from.onboardingEnd": 1}, {"onboardingPaywallResult": "purchased"}),
            ({**SHOWN, "firstPaid.lifetime": 1, "firstPaid.lifetime.from.settings": 1}, {"onboardingPaywallResult": "dismissed", "daysToFirst.paid": "1"}),
            ({}, {"onboardingPaywallResult": "autoSkipped"}),
            (SHOWN, {"onboardingPaywallResult": "restored"}),
            ({}, {}),
        ]
        installs = [inst(f"i{n}", c, f) for n, (c, f) in enumerate(cases)]
        W = self.rows(installs)
        self.assertEqual(W["n"], len(cases))
        self.assertEqual(W["sum"], W["n"])
        self.assertEqual(sum(W["rows"].values()), len(cases))
        lines = U.funnel_lines(U.first_paywall_funnel(installs, TODAY))
        self.assertTrue(any("check: rows sum to 8 of 8 installs: PASS" in ln for ln in lines))

    def test_windows_la_time_and_legacy_and_old_flow_left_out(self):
        installs = [inst("y", {"onboarding.screen.welcome.shown": 1}, day="2026-12-15"),
                    inst("w", {"onboarding.screen.welcome.shown": 1}, day="2026-12-12"),
                    inst("m", {"onboarding.screen.welcome.shown": 1}, day="2026-12-02"),
                    inst("leg", {"onboarding.screen.welcome.shown": 1}, entitlement="legacy"),
                    sess("old", counts={"onboarding.screen.welcome.shown": 1}, day=DAY)]  # 1.2 flow 1, not new
        F = U.first_paywall_funnel(installs, TODAY)
        self.assertEqual([F["windows"][k]["n"] for k in ("yesterday", "last 7 days", "month to date")], [2 - 1, 2, 3])
        self.assertEqual(F["excludedLegacy"], 1)

    def test_seconds_by_outcome(self):
        counts = {**SHOWN, "paywall.seconds.dismissed.from.onboardingEnd": 30, "paywall.timedClose.dismissed.from.onboardingEnd": 2,
                  "paywall.dismissed.from.onboardingEnd": 1}
        W = self.rows([inst("a", counts, {"onboardingPaywallResult": "dismissed"})])
        self.assertEqual(W["seconds"], {"dismissed": (15.0, 2)})

    def test_legacy_in_any_session_or_field_is_left_out(self):
        late = sess("x", app=NEW, facts=F2, counts={"onboarding.screen.welcome.shown": 1}, day=DAY, at=DAY + "T12:00:00.000Z")
        late["facts"]["entitlementAtOpen"] = "legacy"
        first = inst("x", {"onboarding.screen.welcome.shown": 1}, entitlement="unknown")   # "unknown" is truthy
        first["facts"]["entitlement"] = "legacy"
        for rs in ([inst("x", {"onboarding.screen.welcome.shown": 1}), late], [first]):
            F = U.first_paywall_funnel(rs, TODAY)
            self.assertEqual((F["excludedLegacy"], F["windows"]["yesterday"]["n"]), (1, 0))

    def test_trial_start_is_not_a_payment(self):
        c = {**SHOWN, "purchase.monthly.from.onboardingEnd": 1}
        self.assertEqual(self.one(c, {"onboardingPaywallResult": "purchased"})[0], "trial_started")
        self.assertEqual(self.one(c)[0], "trial_started")
        self.assertEqual(self.one({**c, "firstPaid.monthly": 1, "firstPaid.monthly.from.onboardingEnd": 1})[0], "paid_first")

    def test_paid_after_a_relaunch_sub_count(self):
        c = {"paywall.shown.onboardingEnd": 2, "firstPaid.lifetime.from.onboardingEnd": 1}
        once = {"paywall.shown.onboardingEnd": 1, "firstPaid.lifetime.from.onboardingEnd": 1}
        W = self.rows([inst("a", c), inst("b", once)])
        self.assertEqual((W["rows"]["paid_first"], W["paidFirstRelaunch"]), (2, 1))
        text = "\n".join(U.funnel_lines(U.first_paywall_funnel([inst("a", c)], TODAY)))
        self.assertIn("4. Paid on the onboarding paywall: 1 (100%)   of which after a relaunch (paywall shown more than once): 1", text)

    def test_window_labels_and_closed_month(self):
        F = U.first_paywall_funnel([inst("a", {"onboarding.screen.welcome.shown": 1})], TODAY)
        text = "\n".join(U.funnel_lines(F))
        self.assertIn("yesterday (2026-12-15)", text)
        self.assertIn("last 7 days (2026-12-09..2026-12-15)", text)
        self.assertIn("month to date (2026-12-01..2026-12-16)", text)
        self.assertEqual(U.funnel_asof("2026-11", TODAY), (datetime.date(2026, 12, 1), True))
        self.assertEqual(U.funnel_asof("2026-12", TODAY), (TODAY, False))
        asof, closed = U.funnel_asof("2026-11", TODAY)
        F = U.first_paywall_funnel([inst("n", {"onboarding.screen.welcome.shown": 1}, day="2026-11-30")], asof, closed)
        self.assertEqual((F["windows"]["yesterday"]["n"], F["windows"]["month to date"]["n"]), (1, 1))
        self.assertEqual(F["ranges"]["month to date"], (datetime.date(2026, 11, 1), datetime.date(2026, 11, 30)))

    def test_sum_check_is_independent_and_can_fail(self):
        orig = U.funnel_bucket
        U.funnel_bucket = lambda rs: ("bogus", None)
        try:
            F = U.first_paywall_funnel([inst("a", {})], TODAY)
            self.assertNotEqual(F["windows"]["yesterday"]["sum"], F["windows"]["yesterday"]["n"])
            with self.assertRaises(ValueError): U.funnel_lines(F)
        finally:
            U.funnel_bucket = orig

    def test_new_b_is_not_in_the_old_table(self):
        facts = {"start.path": "B", "start.pathSource": "all"}
        new = sess("n", app="1.3.15 (1)", counts={"onboarding.completed": 1}, facts={**F2, **facts}, day=DAY)
        F = U.first_paywall_funnel([new, inst("a", {"onboarding.screen.welcome.shown": 1})], TODAY)
        self.assertEqual((F["newB"], F["windows"]["yesterday"]["n"]), (1, 1))
        self.assertIn("  new B installs, in the table of new B: 1", U.funnel_lines(F))
        mixed = sess("m", app="1.3.14 (1)", facts={**F2, **facts}, day=DAY)
        F = U.first_paywall_funnel([mixed], TODAY)
        self.assertEqual((F["newB"], F["mixedB"], F["windows"]["yesterday"]["n"]), (0, 1, 0))
        # opened once and did not swipe
        self.assertEqual(U.new_b_step([new]), "noSwipe")
        self.assertEqual(dict(U.NEW_B_STEPS)["noSwipe"], "in the feed, no swipe")

    def test_dashboard_shows_new_b_below_and_beside(self):
        new = sess("n", app="1.3.15 (1)", counts={"onboarding.completed": 1},
                   facts={**F2, "start.path": "B", "start.pathSource": "all"}, day=DAY)
        ns = ud_namespace("esc", "build_first_paywall_funnel", "build_a_and_new_b")
        page = ns["build_first_paywall_funnel"]([new], TODAY)
        self.assertIn("New B installs, not in the table above: 1.", page)
        self.assertIn("in the feed, no swipe", page)
        self.assertIn("All new B installs", page)
        panel = ns["build_a_and_new_b"]([new], datetime.date(2027, 1, 20))
        self.assertIn("A and new B", panel)
        self.assertIn("100.0 (1/1)", panel)      # reached the feed

    def test_dashboard_section_and_check(self):
        build = ud_namespace("build_first_paywall_funnel", "esc")["build_first_paywall_funnel"]
        installs = [inst("a", {**SHOWN, "paywall.dismissed.from.onboardingEnd": 1}, {"onboardingPaywallResult": "dismissed"})]
        # build_first_paywall_funnel reads esc from the dashboard namespace
        page = ud_namespace("esc", "build_first_paywall_funnel")["build_first_paywall_funnel"](installs, TODAY)
        self.assertIn("First paywall funnel", page)
        self.assertIn("3. Hit X, got to the feed, has not paid", page)
        self.assertIn("<td>1 (100%)</td>", page)


if __name__ == "__main__":
    unittest.main()
