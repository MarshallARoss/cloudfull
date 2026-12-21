#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests: a monthly BUYER is a real charge (`firstPaid.monthly`), never a trial start (1.3.5).
10 trials and 0 charges are 0 buyers and 10 trial starts.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""
import collections, os, re, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import sess, ud_namespace, run_report  # noqa: E402

TRIAL_APP = "1.3.4 (2)"
ENT = {"entitlement": "trial"}


def trial_install(i, extra=None):
    return sess(f"t{i}", app=TRIAL_APP, counts={"purchase.monthly.success": 1, "purchase.monthly.trialStart": 1, "paywall.shown.hardGate": 1,
                                                 "purchase.monthly.started": 1, **(extra or {})}, facts=dict(ENT))


def paid_install(i):
    return sess(f"p{i}", app=TRIAL_APP, counts={"purchase.monthly.success": 1, "purchase.monthly.trialStart": 1, "firstPaid.monthly": 1,
                                                 "paywall.shown.hardGate": 1, "purchase.monthly.started": 1}, facts={"entitlement": "monthly"})


class Helpers(unittest.TestCase):
    def test_trial_is_not_a_buyer(self):
        rs = [trial_install(1)]
        self.assertFalse(U.monthly_paid_install(rs))
        self.assertTrue(U.monthly_trial_only_install(rs))

    def test_a_real_charge_is_a_buyer_and_not_trial_only(self):
        rs = [paid_install(1)]
        self.assertTrue(U.monthly_paid_install(rs))
        self.assertFalse(U.monthly_trial_only_install(rs))

    def test_1_3_3_data_without_the_new_key_reads_the_older_trial_key(self):
        rs = [sess("a", app="1.3.3 (1)", counts={"purchase.monthly.success": 1, "paywall.hard.trialStarted": 1})]
        self.assertFalse(U.monthly_paid_install(rs))
        self.assertTrue(U.monthly_trial_only_install(rs))
        # No trial key at all on a trial-era build: a success with no charge is still a trial start.
        rs = [sess("b", app="1.3.4 (2)", counts={"purchase.monthly.success": 1})]
        self.assertFalse(U.monthly_paid_install(rs))
        self.assertTrue(U.monthly_trial_only_install(rs))

    def test_old_data_before_trials_keeps_a_success_as_a_payment(self):
        rs = [sess("c", app="1.1 (4)", counts={"purchase.monthly.success": 1})]
        self.assertTrue(U.monthly_paid_install(rs))
        self.assertFalse(U.monthly_trial_only_install(rs))

    def test_nothing_bought(self):
        rs = [sess("d", app=TRIAL_APP, counts={"paywall.shown.hardGate": 1})]
        self.assertFalse(U.monthly_paid_install(rs) or U.monthly_trial_only_install(rs))


class AppleAdsBuyers(unittest.TestCase):
    def test_ten_trials_zero_charges_are_zero_buyers(self):
        attr = {"appleAds.attribution": "true", "appleAds.campaignId": "111", "appleAds.conversionType": "Download", "appleAds.claimType": "Click"}
        S = [sess(f"t{i}", app=TRIAL_APP, counts={"purchase.monthly.success": 1, "purchase.monthly.trialStart": 1}, facts=dict(attr)) for i in range(10)]
        A = U.apple_ads_tables(S)
        self.assertEqual(A["buyersAttributed"], 0)
        self.assertEqual(A["byCampaign"]["111"]["buyers"], 0)
        self.assertEqual(A["byCampaign"]["111"]["monthly"], 0)
        S.append(sess("pay", app=TRIAL_APP, counts={"purchase.monthly.success": 1, "firstPaid.monthly": 1}, facts=dict(attr)))
        A = U.apple_ads_tables(S)
        self.assertEqual((A["buyersAttributed"], A["byCampaign"]["111"]["monthly"]), (1, 1))


class Report(unittest.TestCase):
    def test_report_lines_split_buyers_from_trial_starts(self):
        S = [trial_install(i) for i in range(10)]
        out, _ = run_report(S, ["--month", "2026-12"])
        m = re.search(r"bought monthly: (\d+) installs", out)
        self.assertIsNotNone(m, out[-2000:])
        self.assertEqual(m.group(1), "0")
        self.assertIn("started a monthly trial, not charged yet: 10 installs", out)
        self.assertIn("trial started, not charged: 10", out)
        out, _ = run_report(S + [paid_install(1)], ["--month", "2026-12"])
        self.assertEqual(re.search(r"bought monthly: (\d+) installs", out).group(1), "1")
        self.assertIn("started a monthly trial, not charged yet: 10 installs", out)


class Dashboard(unittest.TestCase):
    NAMES = ("build_paywall", "esc", "paywall_day_bucket", "PAYWALL_DAY_BUCKETS", "PAYWALL_PRODUCTS", "PAYWALL_SOURCES", "PAYWALL_SOURCE_LABELS")

    def test_funnel_bought_is_a_charge_and_trials_have_their_own_number(self):
        ns = ud_namespace(*self.NAMES)
        ns["collections"] = collections
        build = ns["build_paywall"]
        S = [trial_install(i) for i in range(10)]
        M = {"C": collections.Counter()}
        html, check = build(M, S)
        self.assertEqual((check["monthly"], check["trial"]), (0, 10))
        self.assertIn("Started a free trial, not charged: 10", html)
        html, check = build(M, S + [paid_install(1)])
        self.assertEqual((check["monthly"], check["trial"]), (1, 10))


if __name__ == "__main__":
    unittest.main()
