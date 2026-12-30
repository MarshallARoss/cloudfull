#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for the "Plan messages" lines of scripts/usage_report.py. Fake sessions only.

Run: python3 -m unittest discover -s scripts -p 'test_usage_plan_reminder.py'
"""
import os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import sess  # noqa: E402


def at(day, hour=10): return f"2026-12-{day:02d}T{hour:02d}:00:00.000Z"


def fixtures():
    on, off = {"planReminderSetting": "1"}, {"planReminderSetting": "0"}
    return [
        # a: consent in onboarding, tapped the trial message, trial from the tap
        sess("a", at=at(1), counts={"planReminder.consent.onboarding": 1, "planReminder.set.trial": 1}, facts=on),
        sess("a", at=at(2), counts={"planReminder.due.trial": 1, "notificationTap.planTrial": 1,
                                    "purchase.monthly.from.planTrial": 1, "purchase.monthly.trialStart": 1},
             facts={**on, "notificationKind": "planTrial"}),
        # b: no tap, trial 20 h after due
        sess("b", at=at(1), counts={"planReminder.consent.replay": 1, "planReminder.set.trial": 1}, facts=on),
        sess("b", at=at(2), counts={"planReminder.due.trial": 1}, facts=on),
        sess("b", at=at(3, 6), counts={"purchase.monthly.trialStart": 1}, facts=on),
        # c: no tap, trial 25 h after due: not counted
        sess("c", at=at(2), counts={"planReminder.consent.settings": 1, "planReminder.due.trial": 1}, facts=on),
        sess("c", at=at(3, 11), counts={"purchase.monthly.trialStart": 1}, facts=on),
        # d: skipped, then turned it on in Settings: consent, not skipped
        sess("d", at=at(1), counts={"planReminder.skipped": 1}, facts=off),
        sess("d", at=at(2), counts={"planReminder.consent.settings": 1, "planReminder.off": 1}, facts=off),
        # e: skipped only
        sess("e", at=at(1), counts={"planReminder.skipped": 1}, facts=off),
        # f: month message, sheet, button, offer-code purchase in a later session
        sess("f", at=at(5), counts={"planReminder.set.month": 1, "planReminder.due.month": 1, "notificationTap.planMonth": 1,
                                    "planReminder.month.shown": 1, "planReminder.month.start": 1},
             facts={**on, "notificationKind": "planMonth"}),
        sess("f", at=at(6), counts={"purchase.viaOfferCode": 1}, facts=on),
        # g: saw the sheet and closed it; an offer code with no button press is not a free month start
        sess("g", at=at(5), counts={"planReminder.month.shown": 1, "planReminder.month.closed": 1, "purchase.viaOfferCode": 1}),
        # h: nothing about plan messages
        sess("h", at=at(1), counts={"purchase.monthly.trialStart": 1}),
    ]


class PlanMessages(unittest.TestCase):
    def line(self, prefix, sessions=None):
        lines = U.plan_message_lines(fixtures() if sessions is None else sessions)
        return next(l for l in lines if l.strip().startswith(prefix))

    def test_consent_line(self):
        l = self.line("asked=")
        self.assertIn("asked=5", l)
        self.assertIn("consent yes=4 (onboarding=1  replay=1  settings=2)", l)
        self.assertIn("skipped=1  turned off=1", l)

    def test_trial_line(self):
        l = self.line("trial:")
        self.assertIn("set=2  due=3  tapped=1  opened by it=1", l)
        self.assertIn("trial starts from the tap=1", l)
        self.assertIn("no tap=1", l)

    def test_month_and_sheet_lines(self):
        self.assertIn("set=1  due=1  tapped=1  opened by it=1", self.line("month:"))
        self.assertIn("shown=2  button=1  closed=1   free months started=1", self.line("free month sheet"))

    def test_legacy_installs_are_left_out_and_no_data_gives_no_lines(self):
        legacy = [sess("z", counts={"planReminder.skipped": 1}, facts={"entitlement": "legacy"})]
        self.assertEqual(U.plan_message_lines(legacy), [])
        self.assertEqual(U.plan_message_lines([sess("h")]), [])

    def test_every_new_key_counts_as_read(self):
        keys = (["planReminder.consent." + s for s in ("onboarding", "replay", "settings")]
                + ["planReminder.skipped", "planReminder.off"]
                + [f"planReminder.{a}.{m}" for a in ("set", "due") for m in ("trial", "month")]
                + ["planReminder.month." + w for w in ("shown", "start", "closed")])
        for source in ("planTrial", "planMonth"):
            keys += [f"paywall.shown.{source}", f"purchase.monthly.from.{source}", f"purchase.lifetime.from.{source}",
                     f"paywall.dismissed.from.{source}"]
        for k in keys:
            self.assertTrue(U.count_is_read(k, set(), []), k)

    def test_a_misspelled_key_is_not_read_even_with_a_wildcard(self):
        for k in ("planReminder.set.tiral", "planReminder.consent.nowhere", "planReminder.month.started"):
            self.assertFalse(U.count_is_read(k, {"planReminder.*"}, ["planReminder."]), k)


if __name__ == "__main__":
    unittest.main()
