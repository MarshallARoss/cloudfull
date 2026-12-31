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
import ast, contextlib, datetime, html, io, os, re, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402

WELCOME = {"onboarding.screen.welcome.shown": 1}
F2 = {"onboardingFlowVersion": "2"}
NEW = "1.3 (1)"   # any build after 1.2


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
    return ud_namespace(name)[name]


def ud_namespace(*names):
    """Top-level functions and constants of usage_dashboard.py, compiled together, with
    this test's usage_report as their `usage_report`."""
    body = [n for n in ast.parse(source_of("usage_dashboard.py")).body
            if (isinstance(n, ast.FunctionDef) and n.name in names)
            or (isinstance(n, ast.Assign) and any(isinstance(t, ast.Name) and t.id in names for t in n.targets))]
    found = {n.name for n in body if isinstance(n, ast.FunctionDef)} | {t.id for n in body if isinstance(n, ast.Assign) for t in n.targets}
    assert set(names) <= found, f"not found in usage_dashboard.py: {set(names) - found}"
    ns = {"usage_report": U, "html_mod": html, "re": re}
    exec(compile(ast.Module(body=body, type_ignores=[]), "usage_dashboard.py", "exec"), ns)
    return ns


def printed(sessions, asof=None, **kw):
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf): U.print_onboarding_change(sessions, asof, **kw)
    return buf.getvalue()


def line(out, start):
    """The one printed line that starts with `start`."""
    found = [l for l in out.splitlines() if l.startswith(start)]
    assert len(found) == 1, (start, found)
    return found[0]


class FlowOf(unittest.TestCase):
    def test_12_with_welcome_and_no_flow_fact_is_flow_1(self):
        self.assertEqual(U.flow_of([sess("a", counts=WELCOME)]), "1")

    def test_flow_fact_1_with_welcome_in_12_is_flow_1(self):
        self.assertEqual(U.flow_of([sess("a", counts=WELCOME, facts={"onboardingFlowVersion": "1"})]), "1")

    def test_mid_flow_at_update_is_1_5(self):
        self.assertEqual(U.flow_of([sess("a", counts=WELCOME, facts={"onboardingFlowVersion": "1.5"})]), "1.5")

    def test_new_flow_is_2(self):
        self.assertEqual(U.flow_of([sess("a", app=NEW, facts=F2)]), "2")

    def test_a_new_install_stays_flow_2_in_later_sessions_and_builds(self):
        rs = [sess("a", app=NEW, facts=F2), sess("a", app=NEW, facts=F2, day="2026-12-15", dsi=5),
              sess("a", app="1.4 (2)", facts=F2, day="2027-01-10", dsi=31)]
        self.assertFalse(U.is_returner(rs))
        self.assertEqual(U.flow_of(rs), "2")

    def test_welcome_in_an_older_build_is_not_flow_1(self):
        self.assertIsNone(U.flow_of([sess("a", app="1.1 (4)", counts=WELCOME)]))

    def test_no_onboarding_at_all_is_none(self):
        self.assertIsNone(U.flow_of([sess("a")]))

    def test_fact_comes_from_the_newest_session(self):
        rs = [sess("a", day="2026-12-10", counts=WELCOME),
              sess("a", day="2026-12-20", app=NEW, facts={"onboardingFlowVersion": "1"})]
        self.assertEqual(U.flow_of(rs), "1")

    def test_only_version_1_2_exactly_is_the_old_build(self):
        self.assertEqual([U.is_app_12({"app": a}) for a in ("1.2 (1)", "1.2", " 1.2 (7)", "1.2.1 (1)", "1.20 (1)", "1.3 (1)", "1.1 (4)", "", None)],
                         [True, True, True, False, False, False, False, False, False])
        # The new build may be numbered 1.2.1: a payment on it is not a payment on the 1.2 paywall.
        rs = [sess("v", counts=WELCOME), sess("v", app="1.2.1 (1)", day="2026-12-12", dsi=2, facts={"onboardingFlowVersion": "1", "daysToFirst.purchase": "2"},
                                              counts={"purchase.lifetime.success": 1})]
        self.assertEqual(U.onboarding_change(rs, datetime.date(2027, 2, 1))["per"]["1"]["payers"], 0)

    def test_another_flow_value_is_other_and_in_no_flow(self):
        S = [sess("x", app=NEW, facts={"onboardingFlowVersion": "3"}, counts={"firstPaid.lifetime": 1}),
             sess("y", counts=WELCOME, facts={"onboardingFlowVersion": ""})]
        self.assertEqual([U.flow_of([r]) for r in S], ["other", "other"])
        O = U.onboarding_change(S)
        self.assertEqual(O["flows"], {"1": 0, "2": 0, "1.5": 0, "other": 2})
        self.assertIn("other flow value: 2", line(printed(S), "  installs per flow:"))


class Returners(unittest.TestCase):
    """An install with flow value 2 that began on an older build is never in flow 2."""

    def test_first_flow_2_session_after_day_0_is_a_returner(self):
        rs = [sess("r", app=NEW, facts=F2, dsi=15)]
        self.assertTrue(U.is_returner(rs))
        self.assertEqual(U.flow_of(rs), "returned")

    def test_a_session_on_an_older_build_is_a_returner(self):
        rs = [sess("r", app="1.1 (4)", day="2026-11-20"), dict(sess("r", app=NEW, facts=F2, day="2026-12-23"), daysSinceInstall=-1)]
        self.assertTrue(U.is_returner(rs))
        self.assertEqual(U.flow_of(rs), "returned")

    def test_a_same_day_update_from_12_is_a_returner(self):
        """Installed on 1.2, updated and back on the new build on the install day."""
        rs = [sess("r", counts=WELCOME, day="2026-12-23", at="2026-12-23T09:00:00.000Z"),
              sess("r", app=NEW, facts=F2, day="2026-12-23", at="2026-12-23T18:00:00.000Z", dsi=0)]
        self.assertTrue(U.is_returner(rs))
        self.assertEqual(U.flow_of(rs), "1")
        self.assertFalse(U.is_returner(rs[1:]))                        # the new build alone, day 0: a new install

    def test_a_first_flow_2_session_on_day_1_is_a_returner(self):
        rs = [sess("r", app=NEW, facts=F2, dsi=1)]
        self.assertTrue(U.is_returner(rs))
        self.assertEqual(U.flow_of(rs), "returned")

    def test_flow_1_reads_the_old_onboarding_in_12_sessions_only(self):
        """A returner that saw the 1.2 welcome and finished the NEW onboarding later: in flow 1,
        but its feed, opt-in and last-screen counts from the new build are not flow 1's."""
        rs = [sess("m", counts={**WELCOME, "onboarding.shown": 1}, day="2026-12-10"),
              sess("m", app=NEW, day="2026-12-23", dsi=13, facts=F2,
                   counts={"onboarding.completed": 1, "onboarding.screen.subscribe.shown": 1, "purchase.monthly.from.onboarding": 1})]
        O = U.onboarding_change(rs)
        self.assertEqual((O["flows"]["1"], O["per"]["1"]["completed"], O["per"]["1"]["optIn"]), (1, 0, 0))
        self.assertEqual((O["cost"]["f1past"], O["cost"]["f1reached"]), (1, 0))
        old = [sess("o", counts={**WELCOME, "onboarding.shown": 1, "onboarding.completed": 1, "onboarding.screen.subscribe.shown": 1, "purchase.monthly.from.onboarding": 1})]
        O = U.onboarding_change(old)
        self.assertEqual((O["per"]["1"]["completed"], O["per"]["1"]["optIn"], O["cost"]["f1reached"]), (1, 1, 1))

    def test_each_flow_line_shows_its_install_dates(self):
        S = [sess("a", counts=WELCOME, day="2026-12-08"), sess("b", counts=WELCOME, day="2026-12-12", dsi=2),
             sess("n", app=NEW, facts=F2, day="2026-12-23"), dict(sess("x", app=NEW, facts=F2, day="2026-12-25"), daysSinceInstall=-1)]
        out = printed(S, datetime.date(2026, 12, 26))
        self.assertTrue(line(out, "  flow 1: payers").endswith("   installs from 2026-12-08 to 2026-12-10"))
        self.assertTrue(line(out, "  flow 2: payers").endswith("   installs from 2026-12-23 to 2026-12-23"))
        self.assertEqual(U.install_dates([[dict(sess("x"), daysSinceInstall=-1)]]), "installs from n/a")
        page = ud_namespace(*Dashboard.NAMES)["build_onboarding_change"](None, S, S, datetime.date(2026, 12, 26))
        self.assertIn("Flow 1 = started the onboarding on 1.2 (2 installs, installs from 2026-12-08 to 2026-12-10).", page)
        self.assertIn("(2 installs, installs from 2026-12-23 to 2026-12-23).", page)

    def test_a_returner_that_saw_the_12_welcome_counts_in_flow_1_not_flow_2(self):
        rs = [sess("m", counts=WELCOME, day="2026-12-10"), sess("m", app=NEW, day="2026-12-23", dsi=13, facts=F2)]
        self.assertEqual(U.flow_of(rs), "1")
        O = U.onboarding_change(rs)
        self.assertEqual((O["flows"]["1"], O["flows"]["2"]), (1, 0))
        self.assertEqual(O["returners"], {"n": 1, "inFlow1": 1, "payers": 0})

    def test_a_payment_after_the_return_is_not_a_flow_payment(self):
        rs = [sess("m", counts=WELCOME, day="2026-12-10"),
              sess("m", app=NEW, day="2026-12-23", dsi=13, facts={**F2, "daysToFirst.paid": "13"}, counts={"firstPaid.lifetime": 1, "purchase.lifetime.success": 1})]
        O = U.onboarding_change(rs, datetime.date(2027, 2, 1))
        self.assertEqual((O["per"]["1"]["payers"], O["per"]["2"]["payers"], O["per"]["2"]["n"]), (0, 0, 0))
        self.assertEqual(O["returners"], {"n": 1, "inFlow1": 1, "payers": 1})

    def test_the_first_week_after_release(self):
        """35 old installs (5 paid), 3 of them and one 1.1 install return on the new build
        (1 pays), 30 true new installs (6 paid on day 0). Report day: 4 days after release."""
        S = []
        for i in range(35):
            c, f = dict(WELCOME), {}
            if i < 5: c.update({"purchase.lifetime.success": 1}); f["daysToFirst.purchase"] = "0"
            S.append(sess(f"o{i}", counts=c, facts=f, day=f"2026-12-{7 + i % 7:02d}"))
        for i, d in ((32, 15), (33, 14), (34, 13)):
            c, f = {"paywall.shown.onboardingEnd": 1}, dict(F2)
            if i == 32: c["firstPaid.lifetime"] = 1; f["daysToFirst.paid"] = str(d)
            S.append(sess(f"o{i}", app=NEW, counts=c, facts=f, day="2026-12-23", dsi=d))
        S.append(sess("old", app=NEW, counts={"paywall.shown.onboardingEnd": 1}, facts=F2, day="2026-12-23", dsi=40))
        for i in range(30):
            c, f = {"paywall.shown.onboardingEnd": 1}, dict(F2)
            if i < 6: c["firstPaid.lifetime"] = 1; f["daysToFirst.paid"] = "0"
            S.append(sess(f"n{i}", app=NEW, counts=c, facts=f, day=f"2026-12-{22 + i % 4:02d}"))
        asof = datetime.date(2026, 12, 26)
        O = U.onboarding_change(S, asof)
        P1, P2 = O["per"]["1"], O["per"]["2"]
        self.assertEqual((P1["within7Mature"], P1["mature7"], P1["n"]), (5, 35, 35))
        self.assertEqual((P2["n"], P2["mature7"], P2["mature30"], P2["within7"]), (30, 0, 0, 6))
        self.assertEqual(O["returners"], {"n": 4, "inFlow1": 3, "payers": 1})
        out = printed(S, asof)
        self.assertIn("payers within 7 days: 5/35 (14%) of installs 7+ days old", line(out, "  flow 1: payers"))
        f2 = line(out, "  flow 2: payers")
        self.assertIn("payers within 7 days: too early (no install is 7+ days old yet)", f2)
        self.assertIn("(all installs, also the young: 6/30 (20%))", f2)
        self.assertIn("too early (no install is 30+ days old yet)", line(out, "  flow 2: list-price money"))
        self.assertIn("too early", line(out, "  flow 2 cross-check"))
        for start in ("  flow 2: payers", "  flow 2 cross-check", "  flow 2: list-price money"):
            self.assertNotRegex(line(out, start).split("(all installs")[0], r"\b0/0\b|\(0%\)|\$0\b")
        self.assertIn("never in flow 2): 4   paid after the return: 1   counted in flow 1 because they saw the 1.2 welcome: 3", line(out, "  returners"))


class WalkthroughStep(unittest.TestCase):
    def test_order_is_the_six_steps_then_end(self):
        self.assertEqual(U.WT_ORDER, ("delete", "shrink", "emptyBin", "photosSettings", "keep", "share", "end"))
        self.assertEqual(U.WT_STEPS, ("delete", "shrink", "emptyBin", "photosSettings", "keep", "share"))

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

    def test_pull_start(self):
        self.assertEqual(U.pull_start(None, "2026-12"), "2026-12-01")
        self.assertEqual(U.pull_start("2026-12", "2027-01"), "2026-12-01")
        self.assertEqual(U.pull_start("2026-12-09", "2027-01"), "2026-12-09")
        self.assertEqual(U.pull_start("2027-03", "2027-01"), "2027-01-01")

    def test_a_pull_that_starts_after_flow_1_began_is_cut(self):
        self.assertEqual(U.FLOW1_START, "2026-12-07")
        self.assertEqual([U.flow1_cut(d) for d in ("2026-10-29", "2026-12-01", "2026-12-07", "2026-12-08", "2027-01-01")],
                         [None, None, None, "2026-12-08", "2027-01-01"])


class SourcesMatch(unittest.TestCase):
    def test_paywall_sources_equal_in_report_and_dashboard(self):
        ur = re.search(r"PRODUCTS, SOURCES = \(\"monthly\", \"lifetime\"\), (\([^)]*\))", source_of("usage_report.py"))
        ud = re.search(r"^PAYWALL_SOURCES = (\([^)]*\))", source_of("usage_dashboard.py"), re.M)
        self.assertTrue(ur and ud)
        self.assertEqual(ast.literal_eval(ur.group(1)), ast.literal_eval(ud.group(1)))
        self.assertIn("onboardingEnd", ast.literal_eval(ur.group(1)))
        self.assertIn("eachOpen", ast.literal_eval(ur.group(1)))   # from 1.3.15 new B: only after the price behind the bin
        self.assertEqual(ast.literal_eval(ur.group(1)), U.ALL_SOURCES)

    def test_dashboard_labels_onboarding_end(self):
        self.assertIn('"onboardingEnd": "Onboarding end"', source_of("usage_dashboard.py"))
        self.assertIn('"eachOpen": "Price at each open"', source_of("usage_dashboard.py"))

    def test_dashboard_stub_ignores_other_months(self):
        self.assertIn("usage_report.fetch = lambda env, month: S if month == args.month else []", source_of("usage_dashboard.py"))

    def test_launch_day_equal_in_report_and_dashboard(self):
        self.assertEqual(ud_namespace("APP_STORE_LAUNCH")["APP_STORE_LAUNCH"], U.APP_STORE_LAUNCH)


def fake_sessions():
    flow1_paid = sess("p1", counts={"onboarding.screen.welcome.shown": 1, "onboarding.shown": 1, "onboarding.screen.subscribe.shown": 1,
                                    "purchase.lifetime.success": 1, "purchase.lifetime.999.success": 1, "purchase.lifetime.from.onboarding": 1,
                                    "onboarding.completed": 1, "bin.open": 1},
                      facts={"entitlement": "lifetime", "daysToFirst.purchase": "0", "sessionsBefore": "0"}, dsi=40)
    flow1_free = sess("p2", counts={"onboarding.screen.welcome.shown": 1, "onboarding.shown": 1}, facts={"entitlement": "none", "sessionsBefore": "0"})
    mid = sess("p3", counts={"onboarding.screen.welcome.shown": 1}, facts={"onboardingFlowVersion": "1.5", "entitlement": "none"})
    wt_counts = {"onboarding.shown": 1, "onboarding.screen.walkthrough.shown": 1, "onboarding.screen.walkthrough.continue": 1,
                 "onboarding.walkthrough.step.delete": 1, "onboarding.walkthrough.step.shrink": 1, "onboarding.walkthrough.step.end": 1,
                 "onboarding.walkthrough.tapDuringPlay.delete": 2, "onboarding.walkthrough.shareOpened": 1, "onboarding.walkthrough.share.messages": 1, "onboarding.walkthrough.secondsToContinue": 3, "onboarding.walkthrough.timedContinue": 1,
                 "paywall.shown.onboardingEnd": 1, "purchase.monthly.from.onboardingEnd": 1, "purchase.monthly.startFrom.onboardingEnd": 1,
                 "firstPaid.monthly": 1, "firstPaid.monthly.299": 1, "firstPaid.monthly.from.onboardingEnd": 1, "onboarding.completed": 1,
                 "ads.sent.meta.paid": 1, "ads.paid.accepted": 1, "onboarding.screen.notifications.skip.quick": 1,
                 "onboarding.screen.notifications.shown": 1, "onboarding.screen.notifications.skip": 1, "onboarding.screen.notifications.leftApp": 1,
                 "onboarding.screen.notifications.leftAppSeconds": 4, "bin.open": 1,
                 "paywall.seconds.purchased.from.onboardingEnd": 8, "paywall.timedClose.purchased.from.onboardingEnd": 1}
    wt_facts = {"onboardingFlowVersion": "2", "entitlement": "monthly", "onboardingPaywallResult": "purchased", "daysToFirst.paid": "0",
                "walkthrough.videosFound": "3plus", "walkthrough.secondsToEnd": "27", "walkthrough.startMs": "300", "walkthrough.countMs": "420", "reduceMotion": "1",
                "sessionsBefore": "0"}
    flow2_paid = sess("n1", app=NEW, counts=wt_counts, facts=wt_facts)
    closer = sess("n2", app=NEW, counts={"onboarding.shown": 1, "onboarding.autoSkip.walkthrough": 1, "walkthrough.countTimedOut": 1, "paywall.shown.onboardingEnd": 1,
                                         "paywall.shown.keep": 1, "paywall.dismissed.from.onboardingEnd": 1, "paywall.deadEnd.productsFailed.from.onboardingEnd": 1},
                  facts={"onboardingFlowVersion": "2", "entitlement": "none", "onboardingPaywallResult": "dismissedNoPlans", "walkthrough.videosFound": "2",
                         "daysToFirst.paywallAfterOnboarding": "2", "sessionsBefore": "0"})
    closer2 = sess("n3", app=NEW, counts={"onboarding.shown": 1, "paywall.shown.onboardingEnd": 1},
                   facts={"onboardingFlowVersion": "2", "entitlement": "none", "onboardingPaywallResult": "dismissed", "walkthrough.countMs": "2000", "sessionsBefore": "0"})
    return [flow1_paid, flow1_free, mid, flow2_paid, closer, closer2]


def run_report(sessions, argv):
    """Runs usage_report.main() over fake sessions. Returns (stdout, list of months asked).
    The fake fetch returns only the sessions that started in the month asked, as
    the real CloudKit query does (a startedAt range per month)."""
    asked, buf = [], io.StringIO()
    orig_fetch, orig_argv = U.fetch, sys.argv
    U.fetch = lambda env, month: (asked.append(month), [dict(r, counts=dict(r["counts"]), facts=dict(r["facts"])) for r in sessions if r["day"][:7] == month])[1]
    sys.argv = ["usage_report.py"] + argv
    try:
        with contextlib.redirect_stdout(buf): U.main()
    finally:
        U.fetch, sys.argv = orig_fetch, orig_argv
    return buf.getvalue(), asked


class Numbers(unittest.TestCase):
    def test_counts(self):
        O = U.onboarding_change(fake_sessions())
        self.assertEqual(O["flows"], {"1": 2, "2": 3, "1.5": 1, "other": 0})
        self.assertEqual(O["returners"]["n"], 0)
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
        self.assertAlmostEqual(O["per"]["1"]["money"], 0.0)       # the Lifetime session is on day 40: after the 30 days

    def test_paid_on_the_onboarding_paywall_needs_that_source(self):
        S = [sess("x", app=NEW, facts=F2, counts={"paywall.shown.onboardingEnd": 1, "paywall.shown.keep": 1, "purchase.monthly.success": 1, "purchase.monthly.from.keep": 1}),
             sess("y", app=NEW, facts=F2, counts={"paywall.shown.onboardingEnd": 1, "purchase.lifetime.success": 1, "purchase.lifetime.from.onboardingEnd": 1}),
             sess("z", app=NEW, facts=F2, counts={"paywall.shown.onboardingEnd": 1})]
        W = U.onboarding_change(S)["paywall"]
        self.assertEqual((W["shown"], W["boughtOnIt"]), (3, 1))

    def test_reopened_is_the_days_fact_of_a_plain_closer(self):
        closed = {"paywall.shown.onboardingEnd": 1}
        S = [sess("a", app=NEW, counts=closed, facts={**F2, "onboardingPaywallResult": "dismissed", "daysToFirst.paywallAfterOnboarding": "3"}),
             sess("b", app=NEW, counts=closed, facts={**F2, "onboardingPaywallResult": "dismissed"}),
             sess("c", app=NEW, counts=closed, facts={**F2, "onboardingPaywallResult": "dismissedNoPlans", "daysToFirst.paywallAfterOnboarding": "0"}),
             sess("d", app=NEW, counts=closed, facts={**F2, "onboardingPaywallResult": "dismissed", "daysToFirst.paywallAfterOnboarding": "1"})]
        W = U.onboarding_change(S)["paywall"]
        self.assertEqual((W["closers"], W["reopened"], sorted(W["reopenDays"])), (3, 2, [1, 3]))
        self.assertIn("opened a paywall again from a rail button 2/3 (67%)", line(printed(S), "  closers:"))
        self.assertIn("avg days to reopen 2.0 (of 2)", line(printed(S), "  closers:"))

    def test_paywall_views_count_the_same_things_in_both_flows(self):
        def new(i, c): return sess(i, app=NEW, facts=F2, counts={"onboarding.shown": 1, **c})
        def old(i, c): return sess(i, counts={**WELCOME, "onboarding.shown": 1, **c})
        S = [new("a", {"onboarding.screen.walkthrough.shown": 1, "paywall.shown.onboardingEnd": 1}),
             new("b", {"onboarding.screen.walkthrough.shown": 1, "onboarding.completed": 1}),
             new("c", {"onboarding.autoSkip.walkthrough": 1, "onboarding.autoSkip.subscribe": 1}),     # unlocked already: the last screen is skipped
             new("d", {"onboarding.autoSkip.walkthrough": 1}),
             sess("e", app=NEW, facts=F2, counts={"paywall.shown.onboardingEnd": 1}),                  # never past the photo question
             old("g", {"onboarding.screen.subscribe.shown": 1}),
             old("h", {"onboarding.autoSkip.subscribe": 1}),                                           # unlocked already, as "c"
             old("i", {"onboarding.completed": 1})]
        c = U.onboarding_change(S)["cost"]
        self.assertEqual((c["past"], c["reached"]), (4, 2))
        self.assertEqual((c["withWalk"], c["withWalkReached"], c["skipWalk"], c["skipWalkReached"]), (2, 1, 2, 1))
        self.assertEqual((c["f1past"], c["f1reached"]), (3, 2))

    def test_day_0_use_reads_every_session_of_the_install_day(self):
        S = [sess("a", app=NEW, facts=F2, at="2026-12-23T10:00:00.000Z", day="2026-12-23", counts={"onboarding.screen.walkthrough.shown": 1}),
             sess("a", app=NEW, facts=F2, at="2026-12-23T10:05:00.000Z", day="2026-12-23", counts={"bin.open": 2}),          # came back 5 minutes later
             sess("a", app=NEW, facts=F2, at="2026-12-24T10:05:00.000Z", day="2026-12-24", dsi=1, counts={"settingsOpened": 1}),
             dict(sess("b", app=NEW, facts=F2, day="2026-12-23", counts={"bin.open": 1}), daysSinceInstall=-1)]               # no install day: not a day-0 session
        T = U.onboarding_change(S)["teach"]["flow 2"]
        self.assertEqual((T["n"], T["bin opens"], T["settings opens"]), (1, 1, 0))
        self.assertIn("day-0 use, flow 2 (1 installs with a day-0 session): bin opens=1/1 (100%)", printed(S))

    def test_averages_show_their_group_size(self):
        self.assertEqual(U.avg_of([27, 29], " s"), "28.0 s (of 2)")
        self.assertEqual(U.avg_of([]), "n/a")
        out = printed(fake_sessions())
        W = U.onboarding_change(fake_sessions())["walk"]
        self.assertEqual(W["countTimedOut"], 1)
        self.assertEqual(sorted(W["countMs"]), [420, 2000])
        self.assertIn("timed out (5 s limit) on 1 installs   answered in median 2000 ms, max 2000 ms (of 2)", line(out, "  walk-through video count:"))
        self.assertIn("avg start 300.0 ms (of 1)", line(out, "  walk-through: shown to"))
        self.assertIn("avg 27.0 s (of 1), planned 24.0 s to the share sheet", line(out, "  walk-through real length:"))
        self.assertIn("avg length 27.0 s (of 1)", line(out, "  walk-through with Reduce Motion on:"))
        self.assertIn("opened 1   went to: messages=1", line(out, "  walk-through real share sheet:"))
        self.assertIn("purchased.from.onboardingEnd=8.0 (of 1)", line(out, "    average seconds by outcome and source"))


class Printed(unittest.TestCase):
    ACTION = re.compile(r"\s*(videos|photos)\s+((?:\w+=\d+\s*)+)$")             # the dashboard's regexes
    SOURCE = re.compile(r"^\s+(\w+)\s+shown=(\d+)\s+bought=(\d+) ", re.M)

    def test_dashboard_still_has_the_regexes(self):
        src = source_of("usage_dashboard.py")
        self.assertIn(r'r"\s*(videos|photos)\s+((?:\w+=\d+\s*)+)$"', src)
        self.assertIn(r'r"^\s+(\w+)\s+shown=(\d+)\s+bought=(\d+) "', src)

    def test_no_new_line_matches_the_dashboards_regexes(self):
        out = printed(fake_sessions(), cut_from="2027-01-01", scope={"channel": "appStore", "testers": 1, "unknown": 2})
        self.assertIn("Onboarding change", out)
        for l in out.splitlines():
            self.assertIsNone(self.ACTION.match(l), l)
        self.assertIsNone(self.SOURCE.search(out))

    def test_empty_input_prints_without_error(self):
        self.assertIn("n/a", printed([sess("a")]))

    def test_main_prints_the_block_and_reads_every_new_key(self):
        out, asked = run_report(fake_sessions(), ["--channel", "appStore", "--month", "2026-12"])
        self.assertEqual(asked, ["2026-12"])                    # no --since: one month, as before
        self.assertIn("Onboarding change", out)
        self.assertIn("walkthrough:", out)
        self.assertNotIn("counts not read by this script:", out)
        self.assertNotIn("facts not read by this script:", out)
        # The paywall source table gains onboardingEnd, in the shape the dashboard's check expects.
        self.assertRegex(out, r"(?m)^\s+onboardingEnd\s+shown=3\s+bought=1 ")

    def test_since_reads_each_month_and_filters_by_day(self):
        old = sess("old", day="2026-11-05", counts=WELCOME)
        early = sess("early", day="2026-12-03")                 # in the December pull, before the --since day
        out, asked = run_report(fake_sessions() + [old, early], ["--since", "2026-11", "--month", "2026-12"])
        self.assertEqual(asked, ["2026-11", "2026-12"])
        self.assertIn("phones: 8 ", out)
        out2, asked2 = run_report(fake_sessions() + [old, early], ["--since", "2026-12-07", "--month", "2026-12"])
        self.assertEqual(asked2, ["2026-12"])
        self.assertIn("phones: 6 ", out2)                       # 5 November and 3 December are left out
        out3, _ = run_report(fake_sessions() + [old, early], ["--since", "2026-12", "--month", "2026-12"])
        self.assertIn("phones: 7 ", out3)

    def test_old_lines_unchanged_for_old_data(self):
        out, _ = run_report([sess("o", counts={"onboarding.screen.subscribe.shown": 1, "onboarding.screen.subscribe.tryItFirst": 1})], ["--month", "2026-12"])
        self.assertIn("  subscribe: shown=1 went on=1 (100%) subscribeNow=0  tryItFirst=1  unlocked=0 avg n/a\n", out)
        self.assertRegex(out, r"(?m)^  auto-skipped: notifications=0 subscribe=0  resumed=0  completed=0$")
        self.assertRegex(out, r"(?m)^  paywall from onboarding: shown=0  replays finished=0$")

    def test_limits_line_has_the_three_counts(self):
        S = [sess("u", counts=WELCOME, day="2026-12-10"),                                                         # updates on day 3
             sess("u", app=NEW, day="2026-12-13", dsi=3, facts={"onboardingFlowVersion": "1"}),
             sess("v", counts=WELCOME, day="2026-12-10"),                                                         # updates on day 9
             sess("v", app=NEW, day="2026-12-19", dsi=9, facts={"onboardingFlowVersion": "1"}),
             sess("w", counts=WELCOME, day="2026-12-10")]
        self.assertEqual(U.onboarding_change(S)["per"]["1"]["updatedEarly"], 1)
        lim = line(printed(S, scope={"channel": "appStore", "testers": 4, "unknown": 5}), "  limits:")
        self.assertIn("flow-1 installs on a newer build before day 7: 1.", lim)
        self.assertIn("installs with channel unknown: 5;", lim)
        self.assertIn("older than the App Store launch): 4.", lim)
        self.assertIn("counts a payment only in a 1.2 session", lim)
        self.assertIn("Family Sharing", lim)
        self.assertIn('"payers ever" has no time limit', lim)
        self.assertIn("Left out of this block: none (no channel filter).", line(printed(S), "  limits:"))


class Warning(unittest.TestCase):
    """The block warns when the pull starts after flow 1 began (2026-12-07), and only then."""
    START = "WARNING: the onboarding change numbers below are wrong."

    def run_one(self, argv):
        jan = sess("j", app=NEW, day="2027-01-05", facts=F2)
        out, _ = run_report(fake_sessions() + [jan], argv)
        return out

    def test_nothing_is_missing_so_no_warning(self):
        for argv in (["--month", "2026-12"], ["--since", "2026-12", "--month", "2026-12"], ["--since", "2026-12", "--month", "2027-01"],
                     ["--since", "2026-11", "--month", "2027-01"], ["--since", "2026-12-07", "--month", "2027-01"]):
            self.assertNotIn("WARNING", self.run_one(argv), argv)

    def test_a_pull_that_starts_after_2026_12_07_warns_first(self):
        for argv, start in ((["--month", "2027-01"], "2027-01-01"), (["--since", "2027-01", "--month", "2027-01"], "2027-01-01"),
                            (["--since", "2026-12-08", "--month", "2027-01"], "2026-12-08")):
            out = self.run_one(argv)
            block = out[out.index("WARNING"):].splitlines()
            self.assertTrue(block[0].startswith(self.START), argv)
            self.assertIn(f"This pull starts on {start}, but flow 1 began on 2026-12-07", block[0])
            self.assertIn("--since 2026-12 --month 2027-01", block[0])
            self.assertNotIn("release month", block[0])
            self.assertIn("Onboarding change (", block[1])

    def test_the_docstring_and_the_help_name_since_2026_12(self):
        self.assertIn("--since 2026-12", U.__doc__)
        self.assertIn("2026-12-07", U.__doc__)
        self.assertNotIn("the release month", source_of("usage_report.py"))


class Cohorts(unittest.TestCase):
    ASOF = datetime.date(2027, 1, 20)

    def test_install_age_counts_people_who_never_came_back(self):
        once = [sess("a", app=NEW, day="2026-12-01", facts=F2, dsi=0)]
        self.assertEqual(U.install_age(once, self.ASOF), 50)
        came_back = [sess("b", day="2026-12-01", dsi=2), sess("b", day="2026-12-20", at="2026-12-20T10:00:00.000Z", dsi=21)]
        self.assertEqual(U.install_age(came_back, self.ASOF), 52)

    def test_a_negative_days_since_install_is_missing(self):
        bad = dict(sess("a", day="2026-12-01"), daysSinceInstall=-1)
        self.assertIsNone(U.install_age([bad], self.ASOF))
        self.assertIsNone(U.install_age([dict(bad, daysSinceInstall=None)], self.ASOF))
        self.assertEqual(U.install_age([bad, sess("a", day="2026-12-05", dsi=4)], self.ASOF), 50)   # the next session has the day
        P = U.onboarding_change([dict(sess("q", app=NEW, facts=F2, day="2026-12-01"), daysSinceInstall=-1)], datetime.date(2026, 12, 8))["per"]["2"]
        self.assertEqual((P["n"], P["mature7"]), (1, 0))

    def test_money_per_100_divides_by_every_old_install(self):
        rs = [sess("a", app=NEW, day="2026-12-01", facts=F2),
              sess("b", app=NEW, day="2026-12-01", facts={**F2, "daysToFirst.paid": "0"}, counts={"firstPaid.lifetime": 1})]
        P = U.onboarding_change(rs, self.ASOF)["per"]["2"]
        self.assertEqual((P["mature30"], P["mature7"], P["moneyPayers"]), (2, 2, 1))
        self.assertAlmostEqual(P["money"] * 100 / P["mature30"], 499.5)
        self.assertEqual(U.money_per_100({"money": 9.99, "mature30": 4}), "$250")
        self.assertEqual(U.money_per_100({"money": 0.0, "mature30": 0}), "too early (no install is 30+ days old yet)")

    def test_money_counts_each_plan_once_and_renewals_in_the_first_30_days(self):
        """Monthly on day 0 (G1: its success counted 2 times), Lifetime on day 19, a renewal on
        day 30 and one on day 37: $9.99 + $2.99 x 2 in flow 1. Flow 2 reads `firstPaid` only: the
        Lifetime after the Monthly holds no `firstPaid.lifetime`, so $2.99 x 2. The day-37 renewal is out."""
        f1 = [sess("a", day="2026-12-01", counts={**WELCOME, "purchase.monthly.success": 2, "purchase.monthly.299.success": 2}, facts={"daysToFirst.purchase": "0"}),
              sess("a", day="2026-12-20", dsi=19, counts={"purchase.lifetime.success": 1, "purchase.lifetime.999.success": 1, "purchase.lifetime.fromMonthly": 1}),
              sess("a", day="2026-12-31", dsi=30, counts={"renewal.monthly": 1, "renewal.monthly.299": 1}),
              sess("a", day="2027-01-07", dsi=37, counts={"renewal.monthly": 1, "renewal.monthly.299": 1})]
        f2 = [sess("b", app=NEW, day="2026-12-01", counts={"firstPaid.monthly": 1, "purchase.monthly.success": 2}, facts={**F2, "daysToFirst.paid": "0"}),
              sess("b", app=NEW, day="2026-12-20", dsi=19, counts={"purchase.lifetime.success": 1}, facts=F2),
              sess("b", app=NEW, day="2026-12-31", dsi=30, counts={"renewal.monthly": 1, "renewal.monthly.299": 1}, facts=F2),
              sess("b", app=NEW, day="2027-01-07", dsi=37, counts={"renewal.monthly": 1, "renewal.monthly.299": 1}, facts=F2)]
        O = U.onboarding_change(f1 + f2, self.ASOF)
        self.assertAlmostEqual(O["per"]["1"]["money"], 9.99 + 2 * 2.99)
        self.assertAlmostEqual(O["per"]["2"]["money"], 2 * 2.99)
        for f in ("1", "2"):
            self.assertEqual((O["per"][f]["mature30"], O["per"][f]["moneyPayers"]), (1, 1), f)
        out = printed(f1 + f2, self.ASOF)
        for f, per100 in (("1", "$1597"), ("2", "$598")):
            self.assertIn(f"  flow {f}: list-price money in the first 30 days per 100 installs: {per100} (installs 30+ days old only: 1, payers counted: 1; "
                          "Lifetime one time ($10.00 tier 1000, $9.99 tier 999, $29.99 tier 2999, $59.99 tier 5999), Monthly one time ($1.00 tier 100, $2.99 tier 299) plus each renewal at its tier, each only when it happened on day 0 to 30 after the install; "
                          "flow 2 counts the first plan paid only; "
                          "US list price, not proceeds)", out)
        self.assertNotIn("first-payment", out)

    def test_money_window_is_day_0_to_day_30(self):
        def flow2(dsi, counts):
            rs = [sess("b", app=NEW, day="2026-11-01", facts=F2), dict(sess("b", app=NEW, day="2026-12-15", facts=F2, counts=counts), daysSinceInstall=dsi)]
            return U.onboarding_change(rs, self.ASOF)["per"]["2"]["money"]
        def flow1(dsi, counts, app="1.2 (1)"):
            rs = [sess("a", day="2026-11-01", counts=WELCOME), dict(sess("a", app=app, day="2026-12-15", counts=counts), daysSinceInstall=dsi)]
            return U.onboarding_change(rs, self.ASOF)["per"]["1"]["money"]
        for d, want in ((0, 9.99), (30, 9.99), (31, 0.0), (-1, 0.0)):
            self.assertAlmostEqual(flow2(d, {"firstPaid.lifetime": 1}), want, msg=d)
            self.assertAlmostEqual(flow2(d, {"purchase.lifetime.success": 1}), 0.0, msg=d)   # flow 2: firstPaid only
            self.assertAlmostEqual(flow1(d, {"purchase.lifetime.success": 1, "purchase.lifetime.999.success": 1}), want, msg=d)
        self.assertAlmostEqual(flow1(3, {"purchase.lifetime.success": 1}), 0.0)                       # flow 1 reads the 1.2 tier keys
        self.assertAlmostEqual(flow1(3, {"purchase.monthly.299.success": 1}), 2.99)
        self.assertAlmostEqual(flow1(3, {"purchase.lifetime.999.success": 1}, app=NEW), 0.0)        # not a 1.2 session
        self.assertAlmostEqual(flow2(3, {"renewal.monthly": 2, "renewal.monthly.299": 2}), 0.0)        # a renewal with no Monthly purchase in the window
        self.assertAlmostEqual(flow2(3, {"purchase.monthly.success": 1, "renewal.monthly.299": 2}), 0.0)   # a listener success is not money
        self.assertAlmostEqual(flow2(3, {"firstPaid.monthly": 1, "renewal.monthly": 2, "renewal.monthly.299": 2}), 3 * 2.99)
        self.assertAlmostEqual(flow2(3, {"firstPaid.monthly": 1, "renewal.monthly": 2}), 2.99)        # only the tier key counts renewals

    def test_money_does_not_count_the_first_paid_month_twice_after_a_trial(self):
        """A trial's first charge is a renewal: `firstPaid.monthly` and `renewal.monthly.<tier>` both hold it.
        With a trial start key and a renewal in the window the first month is NOT added again (1.3.5)."""
        def flow2(counts, dsi=8):
            rs = [sess("b", app=NEW, day="2026-11-01", facts=F2), dict(sess("b", app=NEW, day="2026-12-15", facts=F2, counts=counts), daysSinceInstall=dsi)]
            return U.onboarding_change(rs, self.ASOF)["per"]["2"]["money"]
        paid = {"firstPaid.monthly": 1, "firstPaid.monthly.100": 1, "renewal.monthly": 1, "renewal.monthly.100": 1}
        self.assertAlmostEqual(flow2({**paid, "purchase.monthly.trialStart": 1}), 1.00)    # the trial's charge once
        self.assertAlmostEqual(flow2({**paid, "paywall.hard.trialStarted": 1}), 1.00)      # the 1.3.3 and 1.3.4 key
        self.assertAlmostEqual(flow2(paid), 2.00)                                           # no trial key: a paid start plus a renewal
        # A trial start and a first payment with no renewal counted yet: the first month stays.
        self.assertAlmostEqual(flow2({"firstPaid.monthly": 1, "firstPaid.monthly.100": 1, "purchase.monthly.trialStart": 1}), 1.00)

    def test_money_uses_each_tier_price(self):
        """Since 1.3.3 the paywall offers monthly.100 ($1.00) and lifetime.1000 ($10.00); monthly.299 and lifetime.999 stay.
        Purchases and `renewal.monthly.<tier>` are summed over all tiers at their own prices."""
        def flow2(counts):
            rs = [sess("b", app=NEW, day="2026-11-01", facts=F2), dict(sess("b", app=NEW, day="2026-12-15", facts=F2, counts=counts), daysSinceInstall=3)]
            return U.onboarding_change(rs, self.ASOF)["per"]["2"]["money"]
        def flow1(counts):
            rs = [sess("a", day="2026-11-01", counts=WELCOME), dict(sess("a", app="1.2 (1)", day="2026-12-15", counts=counts), daysSinceInstall=3)]
            return U.onboarding_change(rs, self.ASOF)["per"]["1"]["money"]
        self.assertAlmostEqual(flow2({"firstPaid.lifetime": 1, "firstPaid.lifetime.1000": 1}), 10.00)
        self.assertAlmostEqual(flow2({"firstPaid.lifetime": 1, "firstPaid.lifetime.999": 1}), 9.99)
        self.assertAlmostEqual(flow2({"firstPaid.monthly": 1, "firstPaid.monthly.100": 1, "renewal.monthly.100": 2}), 1.00 + 2 * 1.00)
        self.assertAlmostEqual(flow2({"firstPaid.monthly": 1, "firstPaid.monthly.299": 1, "renewal.monthly.299": 1}), 2.99 + 2.99)
        # One person who renewed at an old tier and a new tier (a plan change): each renewal at its own price.
        self.assertAlmostEqual(flow2({"firstPaid.monthly": 1, "firstPaid.monthly.299": 1, "renewal.monthly.299": 1, "renewal.monthly.100": 1}), 2.99 + 2.99 + 1.00)
        self.assertAlmostEqual(flow1({"purchase.lifetime.1000.success": 1}), 10.00)
        self.assertAlmostEqual(flow1({"purchase.monthly.100.success": 1}), 1.00)
        self.assertAlmostEqual(flow1({"purchase.monthly.100.success": 1, "purchase.lifetime.1000.success": 1}), 11.00)

    def test_unknown_tier_is_warned_not_guessed(self):
        U.UNKNOWN_TIERS.clear()
        rs = [sess("b", app=NEW, day="2026-11-01", facts=F2),
              dict(sess("b", app=NEW, day="2026-12-15", facts=F2, counts={"firstPaid.monthly": 1, "firstPaid.monthly.100": 1, "renewal.monthly.500": 2}), daysSinceInstall=3)]
        money = U.onboarding_change(rs, self.ASOF)["per"]["2"]["money"]
        self.assertAlmostEqual(money, 1.00)                       # the unknown tier 500 adds nothing
        self.assertEqual(U.UNKNOWN_TIERS, {"monthly.500"})
        self.assertNotIn("LIST_PRICE", dir(U))
        U.UNKNOWN_TIERS.clear()

    def test_payers_in_7_days_use_installs_7_days_old(self):
        rs = [sess("a", app=NEW, day="2027-01-18", facts={**F2, "daysToFirst.paid": "0"}, counts={"firstPaid.monthly": 1}),
              sess("b", app=NEW, day="2027-01-01", facts=F2)]
        P = U.onboarding_change(rs, self.ASOF)["per"]["2"]
        self.assertEqual((P["within7"], P["n"], P["within7Mature"], P["mature7"]), (1, 2, 0, 1))

    def test_the_7_day_window_is_day_0_to_day_6(self):
        def flow2(day):
            facts = dict(F2) if day is None else {**F2, "daysToFirst.paid": str(day)}
            return U.onboarding_change([sess("b", app=NEW, day="2026-12-01", facts=facts, counts={"firstPaid.lifetime": 1})], self.ASOF)["per"]["2"]
        def flow1(day):
            facts = {} if day is None else {"daysToFirst.purchase": str(day)}
            return U.onboarding_change([sess("a", day="2026-12-01", facts=facts, counts={**WELCOME, "purchase.lifetime.success": 1})], self.ASOF)["per"]["1"]
        for one in (flow1, flow2):
            self.assertEqual([one(d)["within7Mature"] for d in (0, 6, 7, 20, None, -1)], [1, 1, 0, 0, 0, 0], one.__name__)
            self.assertEqual([one(d)["payers"] for d in (0, 7, None)], [1, 1, 1], one.__name__)
        self.assertEqual(U.rate_7(1, 4), "1/4 (25%) of installs 7+ days old")
        self.assertEqual(U.rate_7(0, 0), "too early (no install is 7+ days old yet)")

    def test_cross_check_is_the_flow_1_formula_over_the_same_old_installs(self):
        unlock = {"purchase.lifetime.success": 1, "purchaseElsewhere.lifetime.familyShared": 1}   # an unlock, not a payment of this install
        rs = [sess("a", app=NEW, day="2026-12-01", facts={**F2, "daysToFirst.purchase": "0"}, counts=unlock),
              sess("b", app=NEW, day="2026-12-01", facts=F2),
              sess("c", app=NEW, day="2027-01-18", facts={**F2, "daysToFirst.purchase": "0"}, counts=unlock),     # too young: not in the cross-check
              sess("d", app=NEW, day="2026-12-01", facts={**F2, "daysToFirst.purchase": "9"}, counts=unlock)]
        P = U.onboarding_change(rs, self.ASOF)["per"]["2"]
        self.assertEqual((P["within7Mature"], P["crossWithin7Mature"], P["mature7"]), (0, 1, 3))
        self.assertIn("days to first purchase 0-6): 1/3 (33%) of installs 7+ days old", line(printed(rs, self.ASOF), "  flow 2 cross-check"))

    def test_report_asof_is_the_month_end_for_a_past_month(self):
        self.assertEqual(U.report_asof("2026-12", datetime.date(2027, 2, 3)), datetime.date(2026, 12, 31))
        self.assertEqual(U.report_asof("2026-12", datetime.date(2026, 12, 13)), datetime.date(2026, 12, 13))

    def test_a_payment_in_another_month_needs_since(self):
        dec = sess("a", app=NEW, day="2026-12-28", facts={**F2, "daysToFirst.paid": "0"}, counts={"firstPaid.lifetime": 1, "onboarding.shown": 1})
        jan = sess("a", app=NEW, day="2027-01-03", facts={**F2, "daysToFirst.paid": "0"}, dsi=6)
        self.assertEqual(U.onboarding_change([jan])["per"]["2"]["payers"], 0)          # one month cuts the payment off
        self.assertEqual(U.onboarding_change([dec, jan])["per"]["2"]["payers"], 1)
        out, asked = run_report([dec, jan], ["--since", "2026-12", "--month", "2027-01"])
        self.assertEqual(asked, ["2026-12", "2027-01"])
        self.assertIn("payers ever 1 ", out)

    def test_flow_1_payment_in_a_newer_build_is_not_flow_1_money(self):
        rs = [sess("f", counts=WELCOME, day="2026-12-10"),
              sess("f", app=NEW, day="2027-01-20", counts={"purchase.lifetime.success": 1, "purchase.lifetime.999.success": 1}, dsi=41,
                   facts={"daysToFirst.purchase": "5"})]
        P = U.onboarding_change(rs, self.ASOF)["per"]["1"]
        self.assertEqual((P["payers"], P["money"], P["mature30"]), (0, 0.0, 1))

    def test_skipped_group_is_auto_skip_only(self):
        quit_early = sess("q", app=NEW, facts=F2, counts={"onboarding.shown": 1})
        skipped = sess("s", app=NEW, facts=F2, counts={"onboarding.shown": 1, "onboarding.autoSkip.walkthrough": 1})
        T = U.onboarding_change([quit_early, skipped])["teach"]
        self.assertEqual(T["flow 2 walk-through auto-skipped (fewer than 3 videos)"]["n"], 1)
        self.assertEqual(T["flow 2"]["n"], 2)

    def test_a_1_5_install_is_left_out_of_flows_and_the_paywall(self):
        mid = sess("m", app=NEW, counts={"onboarding.screen.welcome.shown": 1, "paywall.shown.onboardingEnd": 1, "firstPaid.monthly": 1},
                   facts={"onboardingFlowVersion": "1.5", "onboardingPaywallResult": "dismissed", "daysToFirst.paid": "0"})
        O = U.onboarding_change([mid])
        self.assertEqual(O["flows"], {"1": 0, "2": 0, "1.5": 1, "other": 0})
        self.assertEqual((O["paywall"]["shown"], O["paywall"]["closers"]), (0, 0))
        self.assertEqual((O["per"]["1"]["payers"], O["per"]["2"]["payers"]), (0, 0))

    def test_reduce_motion_comes_from_the_walkthrough_session(self):
        rs = [sess("w", app=NEW, day="2026-12-23", counts={"onboarding.screen.walkthrough.shown": 1}, facts={**F2, "reduceMotion": "1"}),
              sess("w", app=NEW, day="2026-12-24", facts={**F2, "reduceMotion": "0"}, dsi=1)]
        self.assertEqual(U.onboarding_change(rs)["walk"]["reduceMotion"]["n"], 1)


def tester_sessions():
    """One data set for the report and the dashboard: two plain installs, and installs the
    tester rule must leave out."""
    paid = {**WELCOME, "purchase.lifetime.success": 1}
    day0 = {"daysToFirst.purchase": "0"}
    return [
        sess("a", counts=paid, facts=day0, day="2026-12-08"),
        sess("b", counts=WELCOME, day="2026-12-08"),
        # t: an App Store install that also ran a TestFlight build. It paid on 1.2.
        sess("t", counts=paid, facts=day0, day="2026-12-08"),
        sess("t", app=NEW, facts={"installChannel": "testFlight", "onboardingFlowVersion": "1"}, day="2026-12-10", dsi=2),
        # old: every session is App Store, but the install says it is older than the App Store launch. It paid on 1.2.
        sess("old", counts=paid, facts=day0, day="2026-12-09", dsi=60),
        # u: one session, channel unknown, ad gate not on.
        sess("u", app=NEW, facts={**F2, "installChannel": "unknown"}, counts={"firstPaid.lifetime": 1}, day="2026-12-09"),
        # u2: the first session is unknown, the second says appStore: the install is App Store.
        sess("u2", app=NEW, facts={**F2, "installChannel": "unknown", "daysToFirst.paid": "0"}, counts={"firstPaid.lifetime": 1}, day="2026-12-09"),
        sess("u2", app=NEW, facts={**F2, "daysToFirst.paid": "0"}, day="2026-12-11", dsi=2),
        # tf: a TestFlight-only install.
        sess("tf", app=NEW, facts={**F2, "installChannel": "testFlight"}, day="2026-12-09"),
    ]


class Scope(unittest.TestCase):
    """The tester rule of the onboarding block: one function for the report and the dashboard."""

    def scope(self, channel, **kw):
        S = tester_sessions()
        U.tag_channels(S)
        rows, info = U.onboarding_scope(S, channel, **kw)
        return sorted({r["install"] for r in rows}), info

    def test_an_install_with_a_session_on_another_channel_is_left_out(self):
        installs, info = self.scope("appStore")
        self.assertEqual(installs, ["a", "b", "u2"])
        self.assertEqual(info, {"channel": "appStore", "testers": 2, "unknown": 1})

    def test_every_session_of_a_kept_install_is_kept(self):
        S = tester_sessions(); U.tag_channels(S)
        rows, _ = U.onboarding_scope(S, "appStore")
        self.assertEqual(sum(1 for r in rows if r["install"] == "u2"), 2)
        self.assertTrue(all(r["effectiveChannel"] == "appStore" for r in rows))

    def test_the_launch_rule_is_for_the_app_store_only_and_uses_the_launch_day(self):
        installs, info = self.scope("appStore", launch="2026-09-01")     # an earlier launch: "old" is not too old
        self.assertEqual((installs, info["testers"]), (["a", "b", "old", "u2"], 1))
        installs, info = self.scope("testFlight")
        self.assertEqual((installs, info), (["tf"], {"channel": "testFlight", "testers": 1, "unknown": 1}))
        beta = [dict(sess("beta", app=NEW, facts={"installChannel": "testFlight"}, day="2026-12-09", dsi=300), effectiveChannel="testFlight")]
        self.assertEqual(U.onboarding_scope(beta, "testFlight")[1]["testers"], 0)     # a TestFlight install may be older than the launch
        self.assertEqual(U.onboarding_scope([dict(beta[0], effectiveChannel="appStore")], "appStore")[1]["testers"], 1)

    def test_the_launch_rule_has_one_day_of_slack(self):
        def testers(dsi):    # a session on 2026-11-08, 10 days after the 2026-10-29 launch
            rs = [dict(sess("s", day="2026-11-08", dsi=dsi), effectiveChannel="appStore")]
            return U.onboarding_scope(rs, "appStore")[1]["testers"]
        self.assertEqual([testers(d) for d in (10, 11, 12)], [0, 0, 1])

    def test_an_unknown_session_next_to_an_app_store_session_is_kept(self):
        """StoreKit failed at every launch; one session had the ad gate on, so it counts as App
        Store. The other session (with the payment) stays unknown. Not a tester: a buyer."""
        def u1():
            return [sess("u1", app=NEW, day="2026-12-27", facts={**F2, "installChannel": "unknown", "ads.state": "waiting", "daysToFirst.paid": "0"},
                         counts={**WELCOME, "paywall.shown.onboardingEnd": 1, "paywall.dismissed.from.onboardingEnd": 1, "paywall.dismissed.from.onboardingEnd@4": 1, "firstPaid.lifetime": 1, "purchase.lifetime.success": 1}),
                    sess("u1", app=NEW, day="2026-12-28", dsi=1, facts={**F2, "installChannel": "unknown", "ads.state": "on", "daysToFirst.paid": "0"})]
        S = u1(); U.tag_channels(S)
        self.assertEqual([r["effectiveChannel"] for r in S], ["unknown", "appStore"])
        rows, info = U.onboarding_scope(S, "appStore")
        self.assertEqual((len(rows), info["testers"], info["unknown"]), (2, 0, 0))
        self.assertEqual(U.onboarding_scope(S, "unknown")[1]["testers"], 1)     # for --channel unknown, appStore is another channel
        self.assertEqual(U.onboarding_change(rows, datetime.date(2027, 1, 10))["per"]["2"]["payers"], 1)
        out, _ = run_report(u1(), ["--channel", "appStore", "--since", "2026-12", "--month", "2026-12"])
        block = out[out.index("Onboarding change ("):]
        self.assertIn("payers ever 1 ", line(block, "  flow 2: payers"))
        self.assertIn("installs with channel unknown: 0; tester installs (a session on another channel, or an install older than the App Store launch): 0.", line(block, "  limits:"))
        self.assertIn("  onboarding paywall: saw it 1 ", block)
        self.assertNotIn("@4", block)

    def test_no_channel_filter_keeps_everything_and_counts_nothing(self):
        for channel in (None, "all"):
            installs, info = self.scope(channel)
            self.assertEqual(len(installs), 7)
            self.assertEqual((info["testers"], info["unknown"]), (0, 0))

    def test_the_report_leaves_the_testers_out_of_the_block_only(self):
        out, _ = run_report(tester_sessions(), ["--channel", "appStore", "--since", "2026-12", "--month", "2026-12"])
        self.assertIn("phones: 5 ", out)                                 # the old lines keep their session filter: a, b, t, old, u2
        block = out[out.index("Onboarding change ("):]
        self.assertIn("flow 1 = 2   flow 2 = 1 ", line(block, "  installs per flow:"))
        self.assertIn("payers ever 1 ", line(block, "  flow 1: payers"))
        lim = line(block, "  limits:")
        self.assertIn("installs with channel unknown: 1;", lim)
        self.assertIn("older than the App Store launch): 2.", lim)

    def test_report_and_dashboard_give_the_same_numbers(self):
        ns = ud_namespace("onboarding_sessions", "onboarding_cut")
        class A: month, channel, launch = "2026-12", "appStore", U.APP_STORE_LAUNCH
        raw = tester_sessions()
        U.tag_channels(raw)
        rows, scope = ns["onboarding_sessions"](raw, A)
        asof = datetime.date(2026, 12, 20)
        D = U.onboarding_change(rows, asof)
        out, _ = run_report(tester_sessions(), ["--channel", "appStore", "--since", "2026-12", "--month", "2026-12"])
        block = out[out.index("Onboarding change ("):]
        self.assertIn(f"flow 1 = {D['flows']['1']}   flow 2 = {D['flows']['2']} ", line(block, "  installs per flow:"))
        self.assertEqual((D["flows"]["1"], D["flows"]["2"], D["per"]["1"]["payers"], D["per"]["2"]["payers"]), (2, 1, 1, 1))
        self.assertEqual(scope, {"channel": "appStore", "testers": 2, "unknown": 1})
        self.assertIn(U.limits_text(D, scope), line(block, "  limits:"))


class UnreadCheck(unittest.TestCase):
    # Wrong names in the exact families (screens, buttons, sources, networks, paywall time and leaves).
    # `walkthrough.skip` and `welcome.unlocked` are real words on the wrong screen.
    WRONG_EXACT = ("onboarding.screen.walkthru.shown", "onboarding.screen.walkthrough.leftApps",
                   "onboarding.screen.subscribe.contine", "onboarding.screen.subscribe.continue.quik", "onboarding.screen.welcome.unlocked",
                   "onboarding.screen.notifications.continue",
                   "paywall.shown.onboardingEnds", "purchase.monthly.from.onboardingEnds", "purchase.yearly.from.keep", "ads.sent.firebase.paid",
                   "ads.sent.facebook.tutorialCompleted", "paywall.seconds.dismissed.from.onboardingEnds", "paywall.timedClose.dismised.from.keep",
                   "paywall.leftApp.from.onboardingEnds", "paywall.leftAppp.from.keep", "paywall.leftApp.viaLink.terrms")
    MISSPELLED = WRONG_EXACT + ("onboarding.walkthrough.step.photosAndSettings", "onboarding.walkthrough.share.cancel", "onboarding.walkthrough.shareOpen", "onboarding.walkthrough.share.tiktoks", "paywall.dismissed.from.onboardingEnds", "firstPaid.monthly.from.nowhere",
                                "restore.restored", "onboarding.autoSkip.walkthru", "ads.sent.meta.tutorialComplete", "purchaseError.timeout", "ads.paid.missed.late")
    EXACT = ("onboarding.walkthrough.step.photosSettings", "onboarding.walkthrough.shareOpened", "onboarding.walkthrough.share.cancelled",
             "onboarding.walkthrough.share.instagram", "onboarding.walkthrough.share.airDrop", "firstPaid.lifetime.999", "restore.restored.from.onboardingEnd",
             "purchase.monthly.cancelFrom.keep", "ads.paid.missed.stale", "onboarding.resumedAt.walkthrough",
             "onboarding.screen.walkthrough.shown", "onboarding.screen.walkthrough.continue", "onboarding.screen.walkthrough.continue.quick",
             "onboarding.screen.subscribe.continue", "onboarding.screen.subscribe.unlocked", "onboarding.screen.notifications.leftAppSeconds",
             "onboarding.screen.notifications.skip", "onboarding.screen.notifications.enableNotifications.quick", "onboarding.screen.subscribe.tryItFirst",
             "onboarding.screen.welcome.timedAfterReturn", "paywall.shown.onboardingEnd", "paywall.shown.keep", "purchase.lifetime.from.onboardingEnd",
             "ads.sent.meta.paid", "ads.sent.tiktok.tutorialCompleted", "paywall.seconds.dismissed", "paywall.seconds.leftApp.viaLink",
             "paywall.timedClose.viaLink", "paywall.timedClose.unlockedElsewhere", "paywall.seconds.purchased.from.onboardingEnd",
             "paywall.timedClose.dismissed.from.settings", "paywall.leftApp", "paywall.leftApp.from.keep", "paywall.leftApp.viaLink.terms")

    def unread(self, counts=None, facts=None, kind="counts"):
        out, _ = run_report([sess("u", counts=counts, facts=facts)], ["--month", "2026-12"])
        return next((l for l in out.splitlines() if f"{kind} not read by this script:" in l), "")

    def test_misspelled_new_keys_show_as_unread(self):
        text = self.unread({k: 1 for k in self.MISSPELLED})
        for k in self.MISSPELLED:
            self.assertIn(f" {k}=", text)

    def test_exact_new_keys_are_read(self):
        self.assertEqual(self.unread({k: 1 for k in self.EXACT}), "")

    def test_an_exact_family_is_never_read_by_a_wildcard_or_a_prefix(self):
        named, scanned = {"onboarding.screen.*.*", "paywall.shown.*", "purchase.*.from.*", "ads.sent.*.paid", "keepSource.*.rail"}, ["paywall.leftApp", "paywall.seconds.", "setting."]
        for k in self.WRONG_EXACT:
            self.assertTrue(U.is_exact_family(k), k)
            self.assertFalse(U.count_is_read(k, named, scanned), k)
        for k in self.EXACT:
            self.assertTrue(U.count_is_read(k, set(), []), k)
        # Other families keep the older rule: a wildcard, a prefix or a plain name.
        self.assertTrue(U.count_is_read("keepSource.photos.rail", named, scanned))
        self.assertTrue(U.count_is_read("setting.anything", named, scanned))
        self.assertFalse(U.count_is_read("ads.sent.meta.paywallShown", named, scanned))
        self.assertFalse(U.is_exact_family("paywall.shownInSession"))
        self.assertFalse(U.is_exact_family("purchase.lifetime.fromMonthly"))

    def test_days_to_first_facts_are_an_exact_list(self):
        good = {f"daysToFirst.{w}": "0" for w in ("delete", "keep", "binEmpty", "paywall", "purchase", "paid", "paywallAfterOnboarding")}
        self.assertEqual(self.unread(facts=good, kind="facts"), "")
        text = self.unread(facts={**good, "daysToFirst.payed": "0", "daysToFirst.paywallAfterOnboardin": "1", "onboardingFlowVersions": "2"}, kind="facts")
        for k in ("daysToFirst.payed", "daysToFirst.paywallAfterOnboardin", "onboardingFlowVersions"):
            self.assertIn(k, text)
        self.assertNotIn("daysToFirst.paid ", text + " ")

    def test_tiers_are_printed(self):
        out, _ = run_report([sess("t", counts={"firstPaid.lifetime": 1, "firstPaid.lifetime.999": 1})], ["--month", "2026-12"])
        self.assertIn("clean payers by plan and price tier (installs): lifetime.999=1", out)


class Dashboard(unittest.TestCase):
    NAMES = ("onboarding_sessions", "onboarding_cut", "build_onboarding_change", "esc", "humanize", "SPECIAL_LABELS")

    def test_panel_reads_every_pulled_month_with_the_channel_filter(self):
        fn = ud_function("onboarding_sessions")
        raw = [dict(sess("a", day="2026-11-20"), effectiveChannel="appStore"), dict(sess("a", day="2026-12-02", counts={"x": 1, "x@1V": 1}), effectiveChannel="appStore"),
               dict(sess("b", day="2026-12-02"), effectiveChannel="testFlight"), dict(sess("a", day="2027-01-02"), effectiveChannel="appStore")]
        class A: month, channel, launch = "2026-12", "appStore", "2026-10-29"
        got, scope = fn(raw, A)
        self.assertEqual([r["day"] for r in got], ["2026-11-20", "2026-12-02"])
        self.assertEqual(got[1]["counts"], {"x": 1})
        self.assertEqual(raw[1]["counts"], {"x": 1, "x@1V": 1})       # the pulled data is not changed
        self.assertEqual((scope["testers"], scope["unknown"]), (0, 0))
        A.channel = "testFlight"
        self.assertEqual([r["install"] for r in fn(raw, A)[0]], ["b"])

    def test_panel_uses_the_tester_rule_of_the_report(self):
        fn = ud_function("onboarding_sessions")
        raw = tester_sessions(); U.tag_channels(raw)
        class A: month, channel, launch = "2026-12", "appStore", U.APP_STORE_LAUNCH
        got, scope = fn(raw, A)
        self.assertEqual(sorted({r["install"] for r in got}), ["a", "b", "u2"])
        self.assertEqual(scope, {"channel": "appStore", "testers": 2, "unknown": 1})

    def test_only_a_page_that_pulls_one_late_month_is_cut(self):
        cut = ud_function("onboarding_cut")
        class A: month, channel, launch = "2027-01", "appStore", "2026-10-29"
        self.assertIsNone(cut(A))                                     # the App Store page pulls from launch
        A.channel = "testFlight"
        self.assertEqual(cut(A), "2027-01-01")
        A.month = "2026-12"
        self.assertIsNone(cut(A))

    def cells(self, page, label):
        """The two number cells (flow 1, flow 2) of the bar row with this label."""
        row = re.search(r'<div class="label">' + re.escape(html.escape(label)) + r'</div>.*?<b class="v">([^<]*)</b><b class="p">([^<]*)</b>', page, re.S)
        self.assertIsNotNone(row, label)
        return row.group(1), row.group(2)

    def test_bars_show_flow_1_then_flow_2_and_too_early_in_words(self):
        build = ud_namespace(*self.NAMES)["build_onboarding_change"]
        S = [sess("a", counts={**WELCOME, "purchase.lifetime.success": 1, "onboarding.completed": 1}, facts={"daysToFirst.purchase": "0"}, day="2026-12-08"),
             sess("b", counts=WELCOME, day="2026-12-08"), sess("c", counts=WELCOME, day="2026-12-08"),
             sess("n1", app=NEW, facts={**F2, "daysToFirst.paid": "0"}, counts={"firstPaid.lifetime": 1, "onboarding.completed": 1}, day="2026-12-22"),
             sess("n2", app=NEW, facts=F2, counts={"onboarding.completed": 1}, day="2026-12-22"),
             sess("r", app=NEW, facts=F2, day="2026-12-23", dsi=30)]
        early = build(None, S, S, datetime.date(2026, 12, 24), {"channel": "appStore", "testers": 3, "unknown": 2}, None)
        self.assertEqual(self.cells(early, "Paid in 7 days (installs 7+ days old)"), ("1/3", "too early"))
        self.assertEqual(self.cells(early, "Reached the feed (all installs)"), ("1/3", "2/2"))
        self.assertNotIn("0/0", early)
        self.assertIn("gives too early (no install is 7+ days old yet)", early)
        self.assertIn("Returners (the install began on an older build and got the new onboarding later): 1.", early)
        self.assertIn("installs with channel unknown: 2; tester installs", early)
        self.assertIn("older than the App Store launch): 3.", early)
        self.assertNotIn("Warning: these numbers are wrong", early)
        later = build(None, S, S, datetime.date(2027, 1, 25), None, "2027-01-01")
        self.assertEqual(self.cells(later, "Paid in 7 days (installs 7+ days old)"), ("1/3", "1/2"))
        self.assertIn("gives 0/2 (0%) of installs 7+ days old", later)
        self.assertIn("Warning: these numbers are wrong", later)
        self.assertIn("pulled from 2027-01-01, but flow 1 began on 2026-12-07", later)

    def test_a_flow_with_no_installs_says_so(self):
        build = ud_namespace(*self.NAMES)["build_onboarding_change"]
        S = [sess("n1", app=NEW, facts=F2, day="2026-12-22")]
        page = build(None, S, S, datetime.date(2026, 12, 24))
        self.assertEqual(self.cells(page, "Paid in 7 days (installs 7+ days old)"), ("no installs yet", "too early"))
        self.assertEqual(self.cells(page, "Reached the feed (all installs)"), ("no installs yet", "0/1"))
        self.assertIn("<td>Flow 1 · old</td><td>0</td><td>0</td><td>0</td><td>no installs yet</td>", page)

    def test_money_column_matches_the_report_rule(self):
        build = ud_namespace(*self.NAMES)["build_onboarding_change"]
        S = [sess("a", counts={**WELCOME, "purchase.monthly.success": 1, "purchase.monthly.299.success": 1, "renewal.monthly": 3, "renewal.monthly.299": 3}, facts={"daysToFirst.purchase": "0"}, day="2026-12-08"),
             sess("n1", app=NEW, facts={**F2, "daysToFirst.paid": "0"}, counts={"firstPaid.monthly": 1}, day="2026-12-22")]
        page = build(None, S, S, datetime.date(2027, 1, 10))
        self.assertIn("<td>Flow 1 · old</td><td>1</td><td>0</td><td>1</td><td>$1196</td><td>1</td><td>1</td>", page)
        self.assertIn("<td>Flow 2 · new</td><td>1</td><td>0</td><td>1</td><td>too early</td><td>0</td><td>0</td>", page)
        self.assertIn("List-price money in the first 30 days per 100 installs (installs 30+ days old only)", page)
        self.assertIn("Money: Lifetime one time ($10.00 tier 1000, $9.99 tier 999, $29.99 tier 2999, $59.99 tier 5999), Monthly one time ($1.00 tier 100, $2.99 tier 299) plus each renewal at its tier, each only when it happened on day 0 to 30 after the install; flow 2 counts the first plan paid only.", page)
        self.assertNotIn("first payment only", page)
        self.assertIn("real length on average n/a", build(None, S + [sess("w", app=NEW, facts=F2, counts={"onboarding.screen.walkthrough.shown": 1})], None, datetime.date(2027, 1, 10)))



class Trails(unittest.TestCase):
    TRAIL = "welcome@0>welcome.continue@4>photos.full@9>wt.skip.keep@20>completed@40>swipe*14@43>left@90"

    def test_format_trail_is_one_arrow_line(self):
        self.assertEqual(U.format_trail(self.TRAIL),
                         "welcome 0s > welcome.continue 4s > photos.full 9s > wt.skip.keep 20s > completed 40s > swipe*14 43s > left 90s")

    def test_format_trail_keeps_the_cap_mark(self):
        self.assertEqual(U.format_trail("welcome@0>trunc"), "welcome 0s > trunc")

    def test_one_line_per_install_from_the_newest_session_that_has_it(self):
        old = sess("abcdef123", facts={"onboarding.trail": "welcome@0"}, at="2026-12-10T10:00:00.000Z")
        new = sess("abcdef123", facts={"onboarding.trail": "welcome@0>left@5"}, at="2026-12-10T11:00:00.000Z")
        none = sess("zzzzzz999")   # an install with no trail prints nothing
        other = sess("bbbbbb222", facts={"onboarding.trail": "welcome@0>autoSkip.notifications@3"}, at="2026-12-11T10:00:00.000Z")
        rows = U.trail_lines([new, old, none, other])
        self.assertEqual(rows, [("ABCDEF", "welcome 0s > left 5s"), ("BBBBBB", "welcome 0s > autoSkip.notifications 3s")])

    def test_skip_is_not_a_drop_out_and_gets_its_own_lines(self):
        shown = {"onboarding.screen.walkthrough.shown": 1}
        skipper = sess("sk1", app=NEW, counts={**shown, "onboarding.screen.walkthrough.skip": 1, "onboarding.walkthrough.skip": 1,
                                                "onboarding.walkthrough.skipAt.keep": 1, "onboarding.screen.notifications.shown": 1},
                       facts={"onboardingFlowVersion": "2", "onboarding.walkthrough.skipSeconds": "17"})
        quitter = sess("qt1", app=NEW, counts=dict(shown), facts={"onboardingFlowVersion": "2"})
        finisher = sess("fn1", app=NEW, counts={**shown, "onboarding.screen.walkthrough.continue": 1,
                                                "onboarding.walkthrough.shareLink.shown": 1, "onboarding.walkthrough.shareLink.tap": 1},
                        facts={"onboardingFlowVersion": "2"})
        W = U.onboarding_change([skipper, quitter, finisher])["walk"]
        self.assertEqual((W["n"], W["noContinue"], W["skipped"]), (3, 1, 1), "only the quitter dropped out")
        self.assertEqual(W["skipAt"]["keep"], 1)
        self.assertEqual(W["skipSeconds"], [17])
        self.assertEqual((W["linkShown"], W["linkTap"]), (1, 1))
        out = printed([skipper, quitter, finisher])
        self.assertIn("left before Continue (not counting Skip) 1/3", line(out, "  walk-through: shown to"))
        self.assertIn("avg seconds in: 17.0 s (of 1)", line(out, "  walk-through Skip:"))
        self.assertIn("tapped by 1/1", line(out, "  walk-through share link"))

    def test_skip_keys_match_the_known_patterns(self):
        for key in ("onboarding.screen.walkthrough.skip", "onboarding.screen.walkthrough.skip.quick", "onboarding.walkthrough.skip",
                    "onboarding.walkthrough.skipAt.keep", "onboarding.walkthrough.skipAt.none",
                    "onboarding.walkthrough.shareLink.shown", "onboarding.walkthrough.shareLink.tap"):
            self.assertTrue(any(p.match(key) for p in U.ONBOARDING_KEY_PATTERNS), key)
        self.assertFalse(any(p.match("onboarding.walkthrough.skipAt.end") for p in U.ONBOARDING_KEY_PATTERNS))

    def test_trails_are_not_flagged_as_an_unread_fact(self):
        self.assertIn("onboarding.trail", source_of("usage_report.py"))


class HardPaywallBlock(unittest.TestCase):
    """The "Hard paywall (1.3.3)" block of usage_report."""

    def test_block_is_empty_without_hard_keys(self):
        self.assertEqual(U.hard_paywall_lines({"paywall.shown.onboardingEnd": 5}), [])

    def test_block_prints_every_count(self):
        C = {"paywall.hard.shown": 10, "paywall.hard.reason.neverPaid": 8, "paywall.hard.reason.trialExpired": 2,
             "paywall.hard.trialStarted": 3, "paywall.hard.lifetimeBought": 1, "paywall.hard.restored": 1,
             "paywall.hard.leftApp": 4, "access.hardGate.unknownFailOpen": 2}
        text = "\n".join(U.hard_paywall_lines(C))
        self.assertIn("Hard paywall (1.3.3)", text)
        self.assertIn("shown=10", text)
        self.assertIn("neverPaid=8", text)
        self.assertIn("trial started=3 (30%)", text)
        self.assertIn("lifetime bought=1 (10%)", text)
        self.assertIn("restore=1", text)
        self.assertIn("left the app=4", text)
        self.assertIn("fail-open (gate due, no verified fact, stayed FULL)=2", text)

    def test_block_shows_with_only_a_fail_open(self):
        self.assertTrue(U.hard_paywall_lines({"access.hardGate.unknownFailOpen": 1}))

    def test_new_keys_count_as_read(self):
        for key in ("paywall.hard.shown", "paywall.hard.trialStarted", "paywall.hard.monthlyBought",
                    "paywall.hard.lifetimeBought", "paywall.hard.restored", "paywall.hard.leftApp",
                    "paywall.hard.reason.neverPaid", "paywall.hard.reason.trialExpired",
                    "access.hardGate.unknownFailOpen", "paywall.shown.hardGate", "purchase.monthly.from.hardGate"):
            self.assertTrue(U.is_onboarding_key(key), key)
        self.assertFalse(U.is_onboarding_key("paywall.hard.reason.other"))


if __name__ == "__main__":
    unittest.main()
