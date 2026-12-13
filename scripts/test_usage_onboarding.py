#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for the onboarding-change parts of scripts/usage_report.py and
scripts/usage_dashboard.py. No network, no keys, fake sessions only.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""
import ast, contextlib, io, os, re, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402


def sess(install, app="1.2 (1)", counts=None, facts=None, day="2026-12-10", at=None, dsi=0):
    return {"id": f"{install}-{at or day}", "install": install, "startedAt": at or f"{day}T10:00:00.000Z", "day": day,
            "coldStart": 1, "app": app, "ios": "27.0", "device": "iPhone18,1", "libraryCount": 100, "sessionSeconds": 60,
            "daysSinceInstall": dsi, "country": "US", "photoPermissionAtStart": "full", "endReason": "background", "schema": 4,
            "counts": dict(counts or {}), "facts": {"installChannel": "appStore", **(facts or {})}}


def source_of(name):
    with open(os.path.join(HERE, name), encoding="utf-8") as f: return f.read()


def ud_function(name):
    """The source of one top-level function of usage_dashboard.py, compiled alone.
    The dashboard parses argv at import time, so it cannot be imported here."""
    src = source_of("usage_dashboard.py")
    for node in ast.parse(src).body:
        if isinstance(node, ast.FunctionDef) and node.name == name:
            ns = {}
            exec(compile(ast.Module(body=[node], type_ignores=[]), "usage_dashboard.py", "exec"), ns)
            return ns[name]
    raise AssertionError(f"{name} not found in usage_dashboard.py")


class FlowOf(unittest.TestCase):
    def test_12_with_welcome_and_no_flow_fact_is_flow_1(self):
        self.assertEqual(U.flow_of([sess("a", counts={"onboarding.screen.welcome.shown": 1})]), "1")

    def test_flow_fact_1_with_welcome_in_12_is_flow_1(self):
        self.assertEqual(U.flow_of([sess("a", counts={"onboarding.screen.welcome.shown": 1}, facts={"onboardingFlowVersion": "1"})]), "1")

    def test_mid_flow_at_update_is_1_5(self):
        self.assertEqual(U.flow_of([sess("a", counts={"onboarding.screen.welcome.shown": 1}, facts={"onboardingFlowVersion": "1.5"})]), "1.5")

    def test_new_flow_is_2(self):
        self.assertEqual(U.flow_of([sess("a", app="1.3 (1)", facts={"onboardingFlowVersion": "2"})]), "2")

    def test_welcome_in_an_older_build_is_not_flow_1(self):
        self.assertIsNone(U.flow_of([sess("a", app="1.1 (4)", counts={"onboarding.screen.welcome.shown": 1})]))

    def test_no_onboarding_at_all_is_none(self):
        self.assertIsNone(U.flow_of([sess("a")]))

    def test_fact_comes_from_the_newest_session(self):
        rs = [sess("a", day="2026-12-10", counts={"onboarding.screen.welcome.shown": 1}),
              sess("a", day="2026-12-20", app="1.3 (1)", facts={"onboardingFlowVersion": "1"})]
        self.assertEqual(U.flow_of(rs), "1")


class WalkthroughStep(unittest.TestCase):
    def test_order_is_the_six_steps_then_end(self):
        self.assertEqual(U.WT_ORDER, ("delete", "shrink", "emptyBin", "photosSettings", "share", "keep", "end"))

    def test_last_step_is_the_furthest_not_the_newest(self):
        rs = [sess("a", counts={"onboarding.walkthrough.step.photosSettings": 1}),
              sess("a", counts={"onboarding.walkthrough.step.delete": 1, "onboarding.walkthrough.step.shrink": 1})]
        self.assertEqual(U.last_walkthrough_step(rs), "photosSettings")

    def test_end_beats_keep(self):
        rs = [sess("a", counts={"onboarding.walkthrough.step.keep": 1, "onboarding.walkthrough.step.end": 1})]
        self.assertEqual(U.last_walkthrough_step(rs), "end")

    def test_none_when_no_step(self):
        self.assertIsNone(U.last_walkthrough_step([sess("a")]))


class MonthRange(unittest.TestCase):
    def test_report_range(self):
        self.assertEqual(U.month_range("2026-11", "2027-01"), ["2026-11", "2026-12", "2027-01"])
        self.assertEqual(U.month_range("2026-12-07", "2026-12"), ["2026-12"])
        self.assertEqual(U.month_range("2027-03", "2026-12"), ["2026-12"])

    def test_same_as_the_dashboards(self):
        ud = ud_function("month_range")
        for since, month in (("2026-10-29", "2027-02"), ("2026-12", "2026-12"), ("2027-05", "2026-01")):
            self.assertEqual(U.month_range(since, month), ud(since, month))


class SourcesMatch(unittest.TestCase):
    def test_paywall_sources_equal_in_report_and_dashboard(self):
        ur = re.search(r"PRODUCTS, SOURCES = \(\"monthly\", \"lifetime\"\), (\([^)]*\))", source_of("usage_report.py"))
        ud = re.search(r"^PAYWALL_SOURCES = (\([^)]*\))", source_of("usage_dashboard.py"), re.M)
        self.assertTrue(ur and ud)
        self.assertEqual(ast.literal_eval(ur.group(1)), ast.literal_eval(ud.group(1)))
        self.assertIn("onboardingEnd", ast.literal_eval(ur.group(1)))

    def test_dashboard_labels_onboarding_end(self):
        self.assertIn('"onboardingEnd": "Onboarding end"', source_of("usage_dashboard.py"))

    def test_dashboard_stub_ignores_other_months(self):
        self.assertIn("usage_report.fetch = lambda env, month: S if month == args.month else []", source_of("usage_dashboard.py"))


def fake_sessions():
    flow1_paid = sess("p1", counts={"onboarding.screen.welcome.shown": 1, "onboarding.shown": 1, "onboarding.screen.subscribe.shown": 1,
                                    "purchase.lifetime.success": 1, "purchase.lifetime.999.success": 1, "purchase.lifetime.from.onboarding": 1,
                                    "onboarding.completed": 1, "bin.open": 1},
                      facts={"entitlement": "lifetime", "daysToFirst.purchase": "0", "sessionsBefore": "0"}, dsi=40)
    flow1_free = sess("p2", counts={"onboarding.screen.welcome.shown": 1, "onboarding.shown": 1}, facts={"entitlement": "none", "sessionsBefore": "0"})
    mid = sess("p3", counts={"onboarding.screen.welcome.shown": 1}, facts={"onboardingFlowVersion": "1.5", "entitlement": "none"})
    wt_counts = {"onboarding.shown": 1, "onboarding.screen.walkthrough.shown": 1, "onboarding.screen.walkthrough.continue": 1,
                 "onboarding.walkthrough.step.delete": 1, "onboarding.walkthrough.step.shrink": 1, "onboarding.walkthrough.step.end": 1,
                 "onboarding.walkthrough.tapDuringPlay.delete": 2, "onboarding.walkthrough.secondsToContinue": 3, "onboarding.walkthrough.timedContinue": 1,
                 "paywall.shown.onboardingEnd": 1, "purchase.monthly.from.onboardingEnd": 1, "purchase.monthly.startFrom.onboardingEnd": 1,
                 "firstPaid.monthly": 1, "firstPaid.monthly.299": 1, "firstPaid.monthly.from.onboardingEnd": 1, "onboarding.completed": 1,
                 "ads.sent.meta.paid": 1, "ads.paid.accepted": 1, "onboarding.screen.notifications.skip.quick": 1,
                 "onboarding.screen.notifications.shown": 1, "onboarding.screen.notifications.skip": 1, "onboarding.screen.notifications.leftApp": 1,
                 "onboarding.screen.notifications.leftAppSeconds": 4, "bin.open": 1}
    wt_facts = {"onboardingFlowVersion": "2", "entitlement": "monthly", "onboardingPaywallResult": "purchased", "daysToFirst.paid": "0",
                "walkthrough.videosFound": "3plus", "walkthrough.secondsToEnd": "27", "walkthrough.startMs": "300", "reduceMotion": "1",
                "sessionsBefore": "0"}
    flow2_paid = sess("n1", app="1.3 (1)", counts=wt_counts, facts=wt_facts, dsi=3)
    closer = sess("n2", app="1.3 (1)", counts={"onboarding.shown": 1, "onboarding.autoSkip.walkthrough": 1, "paywall.shown.onboardingEnd": 1,
                                               "paywall.shown.keep": 1, "paywall.dismissed.from.onboardingEnd": 1, "paywall.deadEnd.productsFailed.from.onboardingEnd": 1},
                  facts={"onboardingFlowVersion": "2", "entitlement": "none", "onboardingPaywallResult": "dismissedNoPlans", "walkthrough.videosFound": "2",
                         "daysToFirst.paywallAfterOnboarding": "2", "sessionsBefore": "0"})
    closer2 = sess("n3", app="1.3 (1)", counts={"onboarding.shown": 1, "paywall.shown.onboardingEnd": 1},
                   facts={"onboardingFlowVersion": "2", "entitlement": "none", "onboardingPaywallResult": "dismissed", "sessionsBefore": "0"})
    return [flow1_paid, flow1_free, mid, flow2_paid, closer, closer2]


def run_report(sessions, argv):
    """Runs usage_report.main() over fake sessions. Returns (stdout, list of months asked)."""
    asked, buf = [], io.StringIO()
    orig_fetch, orig_argv = U.fetch, sys.argv
    U.fetch = lambda env, month: (asked.append(month), sessions)[1]
    sys.argv = ["usage_report.py"] + argv
    try:
        with contextlib.redirect_stdout(buf): U.main()
    finally:
        U.fetch, sys.argv = orig_fetch, orig_argv
    return buf.getvalue(), asked


class Numbers(unittest.TestCase):
    def test_counts(self):
        O = U.onboarding_change(fake_sessions())
        self.assertEqual(O["flows"], {"1": 2, "2": 3, "1.5": 1})
        self.assertEqual(O["per"]["1"]["within7"], 1)          # the Lifetime payer, day 0
        self.assertEqual(O["per"]["2"]["within7"], 1)          # firstPaid.monthly, daysToFirst.paid 0
        self.assertEqual(O["paywall"]["shown"], 3)
        self.assertEqual(O["paywall"]["results"]["dismissedNoPlans"], 1)
        self.assertEqual(O["paywall"]["closers"], 1)           # only the plain "dismissed"
        self.assertEqual(O["walk"]["n"], 1)
        self.assertEqual(O["walk"]["last"]["end"], 1)
        self.assertEqual(O["pay"]["metaPaid"], 1)

    def test_money_uses_list_price_for_old_enough_installs(self):
        O = U.onboarding_change(fake_sessions())
        self.assertEqual(O["per"]["1"]["mature30"], 1)
        self.assertAlmostEqual(O["per"]["1"]["money"], 9.99)


class Printed(unittest.TestCase):
    ACTION = re.compile(r"\s*(videos|photos)\s+((?:\w+=\d+\s*)+)$")             # the dashboard's regexes
    SOURCE = re.compile(r"^\s+(\w+)\s+shown=(\d+)\s+bought=(\d+) ", re.M)

    def test_dashboard_still_has_the_regexes(self):
        src = source_of("usage_dashboard.py")
        self.assertIn(r'r"\s*(videos|photos)\s+((?:\w+=\d+\s*)+)$"', src)
        self.assertIn(r'r"^\s+(\w+)\s+shown=(\d+)\s+bought=(\d+) "', src)

    def test_no_new_line_matches_the_dashboards_regexes(self):
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf): U.print_onboarding_change(fake_sessions())
        out = buf.getvalue()
        self.assertIn("Onboarding change", out)
        for line in out.splitlines():
            self.assertIsNone(self.ACTION.match(line), line)
        self.assertIsNone(self.SOURCE.search(out))

    def test_empty_input_prints_without_error(self):
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf): U.print_onboarding_change([sess("a")])
        self.assertIn("n/a", buf.getvalue())

    def test_main_prints_the_block_and_reads_every_new_key(self):
        out, asked = run_report(fake_sessions(), ["--channel", "appStore", "--month", "2026-12"])
        self.assertEqual(asked, ["2026-12"])                    # no --since: one month, as before
        self.assertIn("Onboarding change", out)
        self.assertIn("walkthrough:", out)
        self.assertNotRegex(out, r"counts not read by this script:.*(onboarding\.walkthrough|firstPaid|paywall\.deadEnd|purchase\.monthly\.startFrom|ads\.paid)")
        # The paywall source table gains onboardingEnd, in the shape the dashboard's check expects.
        self.assertRegex(out, r"(?m)^\s+onboardingEnd\s+shown=3\s+bought=1 ")

    def test_since_reads_each_month_and_filters_by_day(self):
        old = sess("old", day="2026-11-05", counts={"onboarding.screen.welcome.shown": 1})
        out, asked = run_report(fake_sessions() + [old], ["--since", "2026-11", "--month", "2026-12"])
        self.assertEqual(asked, ["2026-11", "2026-12"])
        out2, _ = run_report(fake_sessions() + [old], ["--since", "2026-12-07", "--month", "2026-12"])
        self.assertIn("phones: 6 ", out2)                       # the 5 November session left out
        self.assertIn("phones: 7 ", out)


if __name__ == "__main__":
    unittest.main()
