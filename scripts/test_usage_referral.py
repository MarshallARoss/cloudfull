#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for the referral parts of scripts/usage_report.py and scripts/sales_report.py: the "Referral" block, the
server block, the "free month by code" group and the sales count. Fake sessions and fake answers only, no network.

Run: python3 -m unittest discover -s scripts -p 'test_usage_referral.py'
"""
import contextlib, datetime, io, os, sys, unittest
from decimal import Decimal
from unittest import mock

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
import sales_report as SR  # noqa: E402
# usage_dashboard reads its arguments when it is imported.
with mock.patch.object(sys, "argv", ["usage_dashboard.py", "--out", os.devnull, "--from-json", os.devnull]):
    import usage_dashboard as D  # noqa: E402
from test_usage_onboarding import sess  # noqa: E402

APP, DAY = "1.4 (1)", "2027-01-04"
ASOF = datetime.date(2027, 3, 1)
JOINED = {"referral.joined": "1"}
# A code month writes the success keys, no trial key (spec 6.3).
CODE = {"purchase.monthly.success": 1, "purchase.viaOfferCode": 1}


def friend(name="f", counts=None, facts=None, **kw):
    return sess(name, app=APP, day=kw.pop("day", DAY), counts={**CODE, **(counts or {})},
                facts={**JOINED, "onboardingFlowVersion": "2", **(facts or {})}, **kw)


def text(S, server=None): return "\n".join(U.referral_lines(S, server))


class ReferralLines(unittest.TestCase):
    def test_no_data_yet(self):
        out = U.referral_lines([sess("a", counts={"swipes.videos": 3})])
        self.assertEqual(out, ["Referral (give a month, get a month): no data yet (no install has a referral key)",
                               "  server numbers: not read", ""])

    def test_rows(self):
        S = [sess("secret-sharer", app=APP, counts={
                 "referral.gift.shown": 1, "referral.settings.opened": 2, "referral.share.tap.gift": 1, "referral.share.tap.settings": 2,
                 "referral.share.messages": 2, "referral.share.cancelled": 1, "referral.skip.gift": 1, "referral.reward.shown": 2,
                 "referral.reward.taken": 1, "referral.reward.cancelled": 1, "referral.reward.closed": 1, "referral.reward.waits": 1,
                 "referral.reward.months.3": 1, "referral.push.asked": 1, "referral.push.yes": 1, "notificationTap.friendPaid": 1},
                 facts={"referral.friendsJoined": "2", "referral.friendsPaid": "1", "referral.monthsEarned": "1", "referral.monthsUsed": "0"}),
             sess("secret-sharer", app=APP, day="2026-12-12", facts={"referral.friendsJoined": "5", "referral.friendsPaid": "3",
                                                                      "referral.monthsEarned": "3", "referral.monthsUsed": "1"}),
             friend("secret-friend", {"referral.code.open.paywall": 1, "referral.paste.tap": 2, "referral.paste.result.good": 1,
                                      "referral.paste.result.noCode": 1, "referral.code.source.paste": 1, "referral.hasApp.shown": 1},
                    {"referral.firstPaid": "1"})]
        t = text(S)
        self.assertNotIn("secret", t)
        for part in ("(2 installs)", "Gift screen shown: 1 (1 installs)   gift row tapped in Settings: 2",
                     "taps: gift=1  settings=2   skip taps: gift=1  settings=0",
                     "Shares by target: messages=2  cancelled=1",
                     "Code box opened: paywall=1  settings=0   Paste taps: 2",
                     "by source: link=0  paste=1  typed=0",
                     "results: good=1  noCode=1  badCode=0  ownCode=0  offline=0  hadPlan=0",
                     "shown: 1", "joined (free month started or set) 1 installs   first paid 1 installs",
                     "shown=2  taken=1  cancelled=1  closed=1  waiting=1", "1=0  2=0  3=1  6=0  12=0",
                     "asked=1  yes=1  no=0  off=0   taps: friendJoined=0  friendPaid=1",
                     "friends joined=5  friends paid=3  months earned=3  months used=1", "server numbers: not read"):
            self.assertIn(part, t)

    def test_early_buyer_stays_and_debug_is_left_out(self):
        S = [sess("early", counts={"referral.gift.shown": 1}, facts={"entitlement": "legacy"}),
             sess("dev", counts={"referral.gift.shown": 9}, facts={"entitlement": "debug"})]
        self.assertIn("(1 installs)", text(S))
        self.assertIn("Gift screen shown: 1 ", text(S))


class CodeMonthGroup(unittest.TestCase):
    def test_not_a_trial_and_not_a_buyer_until_a_real_charge(self):
        rs = [friend()]
        self.assertFalse(U.monthly_trial_only_install(rs))
        self.assertFalse(U.monthly_paid_install(rs))
        # Also a person who added the month in the free week (a trial key is there).
        week = [friend(counts={"purchase.monthly.trialStart": 1})]
        self.assertFalse(U.monthly_trial_only_install(week))
        self.assertTrue(U.monthly_paid_install([friend(counts={"firstPaid.monthly": 1})]))
        # Without the fact the same keys stay a trial, as before.
        plain = [sess("p", app=APP, counts=CODE)]
        self.assertTrue(U.monthly_trial_only_install(plain))

    def test_first_dollar_is_counted_one_time_in_30_day_money(self):
        rs = [friend(), friend(counts={"firstPaid.monthly": 1, "firstPaid.monthly.100": 1, "renewal.monthly.100": 1}, at="2027-02-03T10:00:00Z", dsi=30)]
        self.assertEqual(U._money_30(rs, "2"), 1.0)

    def test_out_of_the_7_day_rates_and_success_count(self):
        S = [friend(), sess("n", app=APP, day=DAY, facts={"onboardingFlowVersion": "2"}, counts={"onboarding.screen.welcome.shown": 1})]
        O = U.onboarding_change(S, ASOF)
        self.assertEqual((O["per"]["2"]["n"], O["per"]["2"]["mature7"]), (2, 1))
        self.assertEqual(O["pay"]["successInstalls"]["monthly"], 0)
        self.assertEqual(O["pay"]["trialOnlyInstalls"], 0)
        self.assertEqual(O["pay"]["codeMonthInstalls"], 1)

    def test_funnel_row_only_when_there_is_one(self):
        S = [friend(counts={"paywall.shown.onboardingEnd": 1}, facts={"onboardingPaywallResult": "purchased"}),
             friend("g", counts={"paywall.shown.onboardingEnd": 1, "firstPaid.monthly": 1})]
        F = U.first_paywall_funnel(S, datetime.date(2027, 1, 5))
        W = F["windows"]["yesterday"]
        self.assertEqual((W["rows"]["code_month"], W["rows"]["trial_started"], W["sum"], W["n"]), (2, 0, 2, 2))
        self.assertIn("Free month by code: 2 (100%)   of which paid a real charge: 1", "\n".join(U.funnel_lines(F)))
        old = [sess("o", app=APP, day=DAY, facts={"onboardingFlowVersion": "2"}, counts={"paywall.shown.onboardingEnd": 1})]
        self.assertNotIn("Free month by code", "\n".join(U.funnel_lines(U.first_paywall_funnel(old, datetime.date(2027, 1, 5)))))

    def test_start_test_leaves_them_out_and_says_how_many(self):
        S = [friend("f", facts={"start.path": "A"}), sess("a", app=APP, day=DAY, facts={"onboardingFlowVersion": "2", "start.path": "A"})]
        T = U.start_path_counts(S, ASOF)
        self.assertEqual((len(T["A"]), len(T["B"]), T["codeMonth"]), (1, 0, 1))
        self.assertIn("left out of both paths: 1 install(s) with a free month by code", "\n".join(U.start_path_lines(S, ASOF)))
        self.assertIn("(free month by code, left out: 1)", "\n".join(U.start_path_lines(S[:1], ASOF)))

    def test_numbers_screen_leaves_them_out(self):
        S = [friend(counts={"paywall.shown.onboardingEnd": 1}), sess("a", app=APP, day=DAY, counts={"paywall.shown.onboardingEnd": 1})]
        t = "\n".join(U.numbers_screen_lines(S))
        self.assertIn("free month by code (own group): 1", t)
        self.assertIn("installs   1", t)

    def test_streak_column(self):
        S = [friend(facts={"streak.best": "4"})]
        self.assertTrue([l for l in U.streak_lines(S) if " US " in l][0].endswith("code"))


class WholeReport(unittest.TestCase):
    def run_main(self, S):
        buf = io.StringIO()
        with mock.patch.object(U, "fetch", lambda env, m: [dict(r, counts=dict(r["counts"]), facts=dict(r["facts"])) for r in S]), \
             mock.patch.object(sys, "argv", ["u", "--month", "2027-01"]), mock.patch.dict(os.environ, {}, clear=False), \
             contextlib.redirect_stdout(buf):
            os.environ.pop("CLOUDFULL_REPORT_URL", None)
            U.main()
        return buf.getvalue()

    def test_block_plan_lines_and_every_key_is_read(self):
        counts = {k: 1 for k in ("referral.gift.shown", "referral.reward.months.6", "referral.code.source.link", "referral.push.off",
                                 "notificationTap.friendJoined")}
        facts = {k: "1" for k in ("referral.firstPaid", "referral.friendsJoined", "referral.friendsPaid", "referral.monthsEarned",
                                  "referral.monthsUsed")}
        out = self.run_main([friend(counts=counts, facts={**facts, "entitlement": "trial"})])
        self.assertIn("Referral (give a month, get a month) (1 installs)", out)
        self.assertIn("free month by code: 1 installs, 0 of them paid a real charge", out)
        self.assertIn("started a monthly trial, not charged yet: 0 installs", out)
        for l in out.splitlines():
            if "not read by this script" in l: self.assertNotIn("referral.", l)


ANSWER = {"totals": {"opened": 40, "getApp": 20, "card": 3, "other": 2, "claimed": 9, "joined": 4, "paid": 2, "given": 2, "sent": 3,
                     "orphans": 0, "errors": 0},
          "top": [{"code": "K7MWP4XR", "claimed": 9, "joined": 4, "paid": 2, "given": 2, "sent": 3, "flaggedOn": "2027-01-05"}],
          "alarms": [], "lastNoteAt": 1799064000}


class Server(unittest.TestCase):
    def test_lines(self):
        t = "\n".join(U.server_lines(ANSWER, 16, 7))
        for part in ("shares (app records)=7  opened=40", "claimed=9  joined=4  paid=2", "k factor: 0.25 (4 joined / 16 started)",
                     "K7MWP4XR", "FLAGGED 2027-01-05", "last Apple note: 2027-01-", "alarms: none"):
            self.assertIn(part, t)
        self.assertIn("ALARM orphans", "\n".join(U.server_lines({**ANSWER, "alarms": ["orphans"]}, 0, 0)))
        self.assertIn("k factor: - (4 joined / 0 started)", "\n".join(U.server_lines(ANSWER, 0, 0)))
        self.assertEqual(len(U.server_lines({}, 1, 1)), 1)

    def test_not_set_and_not_https(self):
        with mock.patch.dict(os.environ, {}, clear=True):
            self.assertEqual(U.server_block([], [], "2027-01-01", "2027-01-31"), ["  server numbers: not read"])
        with mock.patch.dict(os.environ, {"CLOUDFULL_REPORT_URL": "http://example.com", "CLOUDFULL_REPORT_TOKEN": "sekret"}), \
             mock.patch("urllib.request.urlopen", side_effect=AssertionError("network")):
            out = U.server_block([], [], "2027-01-01", "2027-01-31")
        self.assertEqual(out, ["  server numbers: not read (the address is not https)"])

    def test_call_and_failure_never_print_the_token(self):
        seen = []
        def ok(req, timeout=None):
            seen.append((req.full_url, req.get_header("Authorization")))
            return io.BytesIO(__import__("json").dumps(ANSWER).encode())
        env = {"CLOUDFULL_REPORT_URL": "https://example.invalid/", "CLOUDFULL_REPORT_TOKEN": "sekret"}
        with mock.patch.dict(os.environ, env):
            with mock.patch("urllib.request.urlopen", ok):
                t = "\n".join(U.server_block([], [], "2027-01-01", "2027-01-31"))
            with mock.patch("urllib.request.urlopen", side_effect=OSError("down")):
                down = U.server_block([], [], "2027-01-01", "2027-01-31")
        self.assertEqual(seen, [("https://example.invalid/v1/report?from=2027-01-01&to=2027-01-31", "Bearer sekret")])
        self.assertEqual(down, ["  server numbers: not read (no connection)"])
        self.assertNotIn("sekret", t + "".join(down))

    def test_started(self):
        S = [sess("a", day=DAY), sess("b", day=DAY, dsi=4), sess("c", day="2027-02-01"), sess("d", day=DAY, facts={"entitlement": "legacy"})]
        self.assertEqual(U.referral_started(S, "2027-01-01", "2027-01-31"), 1)


class HardPaywallBlock(unittest.TestCase):
    OLD = [sess("a%d" % i, app=APP, counts={"paywall.hard.shown": 1, "paywall.hard.trialStarted": 1}) for i in range(3)]

    def test_code_month_installs_are_out_of_the_trial_rate(self):
        base = U.hard_paywall_block(self.OLD)
        out = U.hard_paywall_block(self.OLD + [friend("f", {"paywall.hard.shown": 1}), friend("g", {"paywall.hard.shown": 1})])
        self.assertIn("trial started=3 (100%)", "\n".join(out))
        self.assertEqual([l for l in out if "left out" not in l], base)
        self.assertIn("  left out: 2 install(s) with a free month by code (not a 7-day trial)", out)

    def test_old_output_is_equal(self):
        C = {"paywall.hard.shown": 3, "paywall.hard.trialStarted": 3}
        self.assertEqual(U.hard_paywall_block(self.OLD), U.hard_paywall_lines(C))
        self.assertEqual(U.hard_paywall_block(self.OLD + [friend()]), U.hard_paywall_lines(C))   # it never saw the block

    def test_only_code_months(self):
        self.assertEqual(U.hard_paywall_block([friend("f", {"paywall.hard.shown": 1})]),
                         ["Hard paywall (1.3.3)", "  left out: 1 install(s) with a free month by code (not a 7-day trial)", ""])


class DashboardFunnel(unittest.TestCase):
    def page(self, S): return D.build_first_paywall_funnel(S, datetime.date(2027, 1, 5))

    def test_code_month_row_only_when_there_is_one(self):
        out = self.page([friend("f"), friend("g")])
        self.assertIn("<tr><td>Free month by code</td>", out)
        self.assertIn("<td>2 (100%)</td>", out)
        self.assertNotIn("Free month by code", self.page([sess("a", app=APP, day=DAY, facts={"onboardingFlowVersion": "2"})]))


def day_stats(header, *rows):
    tsv = "\n".join(["\t".join(header)] + ["\t".join(r) for r in rows]).encode()
    return SR._day_stats(SR._parse_tsv(tsv))


BASE = ["SKU", "Product Type Identifier", "Units", "Customer Price", "Subscription"]
MONTHLY = "com.cloudfull.app.unlock.monthly.100b"


class Sales(unittest.TestCase):
    def test_no_offer_column_counts_as_before(self):
        st = day_stats(BASE, [MONTHLY, "IAY", "3", "0", "New"])
        self.assertEqual((st["trial_starts"], st["free_months_by_code"], st["monthly_new"]), (3, 0, 3))

    def test_offer_or_promo_column(self):
        for column in ("Promo Code", "Offer Code Name"):
            st = day_stats(BASE + [column], [MONTHLY, "IAY", "3", "0", "New", " "], [MONTHLY, "IAY", "2", "0", "New", "friend-month"],
                           [MONTHLY, "IAY", "1", "0.99", "New", "friend-month"])
            self.assertEqual((st["trial_starts"], st["free_months_by_code"], st["monthly_new"]), (3, 2, 6), column)

    def test_order_type_names_the_offer(self):
        header = BASE + ["Promo Code", "Order Type"]
        for promo, order, trial, code in (("", "friend-month", 0, 1), ("", "Friend-Month ", 0, 1), ("WORD123456", "", 0, 1),
                                          ("CR-RW", "", 1, 0), ("GP", "", 1, 0), ("", "Pre-Order", 1, 0), ("", "", 1, 0)):
            st = day_stats(header, [MONTHLY, "IAY", "1", "0", "New", promo, order])
            self.assertEqual((st["trial_starts"], st["free_months_by_code"]), (trial, code), (promo, order))

    def test_output_only_when_there_is_one(self):
        day = datetime.date(2027, 1, 4)
        for n, shown in ((0, False), (2, True)):
            st = SR._empty_day_stats(); st["free_months_by_code"] = Decimal(n)
            totals, pending = SR._aggregate({day: st}, [day])
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf): SR._print_day(day, st); SR._print_totals("T", totals, pending)
            self.assertEqual("free months by code" in buf.getvalue(), shown)
            self.assertEqual("free_months_by_code" in SR._json_totals(totals), shown)


if __name__ == "__main__":
    unittest.main()
