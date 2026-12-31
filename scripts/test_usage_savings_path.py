#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for savings_path_lines() of scripts/usage_report.py. Fake sessions only.

Run: python3 -m unittest discover -s scripts -p 'test_usage_savings_path.py'
"""
import datetime, os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import sess  # noqa: E402

APP, DAY = "1.3.15 (1)", "2027-01-04"
ASOF = datetime.date(2027, 1, 20)   # DAY is 16 days old
VARIANTS = ("chat", "pile")
LAST = {"chat": "savingsChat", "pile": "savingsPile"}


def screens(variant, upto=None):
    """The screen counts of one full path (`upto`: stop after that many shown screens)."""
    names = ["savingsPay", "savingsGoal"] + (["savingsAmount"] if variant == "pile" else []) + [LAST[variant]]
    c = {}
    for i, name in enumerate(names[:upto]):
        c.update({f"onboarding.screen.{name}.shown": 1, f"onboarding.screen.{name}.timed": 1,
                  f"onboarding.screen.{name}.seconds": 4 + i})
        if upto is None or i < upto - 1:
            c[f"onboarding.screen.{name}.continue"] = 1
    return c


def inst(name, variant, counts=None, facts=None, day=DAY, dsi=0, source="onboardingEnd", plan="2TB"):
    f = {"savingsPath.variant": variant, "savingsPath.plan": plan, "savingsPath.outcome": "shown",
         "savingsPath.prices": "USA", **(facts or {})}
    c = {"savingsPath.due": 1, "savingsPath.shown": 1, f"savingsPath.shown.from.{source}": 1, **(counts or {})}
    return sess(name, app=APP, day=day, counts=c, facts=f, dsi=dsi)


def buy(tier="999", **more):
    return {"savingsPath.priceShown": 1, "purchase.lifetime.started": 1, "purchase.lifetime.success": 1,
            f"purchase.lifetime.{tier}.success": 1, **more}


def lines(S, asof=ASOF, **kw):
    return U.savings_path_lines(S, asof, **kw)


def row(S, label, **kw):
    """The [chat, pile] cells of the first row that starts with `label`."""
    l = next(l for l in lines(S, **kw) if l.strip().startswith(label))
    return l[42:60].strip(), l[60:].strip()


def cell(variant, pair):
    return pair[VARIANTS.index(variant)]


class SavingsPath(unittest.TestCase):
    def test_no_data_prints_nothing(self):
        self.assertEqual(lines([]), [])
        self.assertEqual(lines([sess("x", app=APP, day=DAY)]), [])

    def test_steps_reached_tapped_bought_and_money(self):
        for v in VARIANTS:
            S = [inst("buyer", v, {**screens(v), **buy()}),
                 inst("looker", v, {**screens(v), "savingsPath.priceShown": 1}),
                 inst("leaver", v, screens(v, upto=1))]
            self.assertEqual(cell(v, row(S, "saw step 1")), "3", v)
            self.assertEqual(cell(v, row(S, "1 pay")), "3 > 2  4 s", v)
            self.assertEqual(cell(v, row(S, "2 goal")), "2 > 2  5 s", v)
            self.assertEqual(cell(v, row(S, "3 amount")), "2 > 2  6 s" if v == "pile" else "-", v)
            self.assertEqual(cell(v, row(S, "4 chat or pile")), "2 > 2  " + ("7 s" if v == "pile" else "6 s"), v)
            self.assertEqual(cell(v, row(S, "reached the price")), "2 (67%)", v)
            self.assertEqual(cell(v, row(S, "tapped buy")), "1 (33%)", v)
            self.assertEqual(cell(v, row(S, "bought")), "1 (33%)", v)
            self.assertEqual(cell(v, row(S, "2 TB / 6 TB / 12 TB")), "1 / 0 / 0", v)
            self.assertEqual(cell(v, row(S, "money, US list price")), "$9.99", v)
            self.assertEqual(cell(v, row(S, "money per 100")), "$333.00", v)

    def test_each_tier_has_its_price_and_an_unknown_one_is_not_guessed(self):
        for v in VARIANTS:
            U.UNKNOWN_TIERS.clear()
            S = [inst("a", v, buy("2999"), plan="6TB"), inst("b", v, buy("5999"), plan="12TB"),
                 inst("c", v, buy("7999"), plan="12TB")]
            self.assertEqual(cell(v, row(S, "money, US list price")), "$89.98", v)
            self.assertEqual(cell(v, row(S, "2 TB / 6 TB / 12 TB")), "0 / 1 / 2", v)
            self.assertEqual(U.UNKNOWN_TIERS, {"lifetime.7999"})
            U.UNKNOWN_TIERS.clear()

    def test_day_0_is_the_day_the_path_first_showed(self):
        for v in VARIANTS:
            # Installed 60 days ago, met the path yesterday: not complete.
            old = [sess("o", app="1.3.13 (1)", day="2026-11-21"), inst("o", v, day="2027-01-19", dsi=59)]
            self.assertIn("chat 0 of 0, pile 0 of 0", "\n".join(lines(old)))
            # Bought on day 2 of the path: counted; on day 7: not in the 7 days.
            S = [inst("two", v, day="2027-01-04", dsi=60), inst("two", v, buy(), day="2027-01-06", dsi=62),
                 inst("seven", v, day="2027-01-04", dsi=60), inst("seven", v, buy(), day="2027-01-11", dsi=67)]
            text = "\n".join(lines(S))
            self.assertIn(("chat 1 of 2" if v == "chat" else "pile 1 of 2"), text, v)
            self.assertEqual(cell(v, row(S, "bought")), "2 (100%)", v)

    def test_only_own_purchases_count(self):
        for v in VARIANTS:
            for word, own in (("otherInstall", False), ("familyShared", False), ("thisInstall", True), ("noToken", True)):
                S = [inst("a", v, buy(**{f"purchaseElsewhere.lifetime.{word}": 1}))]
                self.assertEqual(cell(v, row(S, "bought")), "1 (100%)" if own else "0 (0%)", f"{v} {word}")
                self.assertEqual(cell(v, row(S, "money, US list price")), "$9.99" if own else "$0.00", f"{v} {word}")
                self.assertIn(f"no install token (counted): {1 if word == 'noToken' else 0}", "\n".join(lines(S)))
            # `firstPaid.lifetime` alone is not used: a person who paid before has none, and still counts.
            S = [inst("before", v, buy())]
            self.assertEqual(cell(v, row(S, "bought")), "1 (100%)", v)

    def test_a_purchase_before_the_path_is_not_counted(self):
        for v in VARIANTS:
            S = [sess("a", app=APP, day="2027-01-02", counts=buy()), inst("a", v, day=DAY)]
            self.assertEqual(cell(v, row(S, "bought")), "0 (0%)", v)

    def test_a_skipped_install_is_in_no_column(self):
        S = [inst("a", "chat"),
             sess("s", app=APP, day=DAY, counts={"savingsPath.due": 1, "savingsPath.skip.underTwoTB": 1},
                  facts={"savingsPath.outcome": "skip.underTwoTB"})]
        self.assertEqual(row(S, "saw step 1"), ("1", "0"))
        self.assertIn("Skipped, no variant: underTwoTB=1", "\n".join(lines(S)))

    def test_a_hard_replay_is_in_saw_step_1_and_not_in_the_step_rows(self):
        for v in VARIANTS:
            S = [inst("r", v, screens(v), source="hardReplay")]
            self.assertEqual(cell(v, row(S, "saw step 1")), "1", v)
            self.assertEqual(cell(v, row(S, "first run / hard replay")), "0 / 1", v)
            self.assertEqual(cell(v, row(S, "1 pay")), "0 > 0  -", v)

    def test_a_relaunch_that_shows_step_1_twice_counts_one(self):
        for v in VARIANTS:
            S = [inst("a", v, screens(v, upto=1)), inst("a", v, screens(v), day="2027-01-05", dsi=1)]
            self.assertEqual(cell(v, row(S, "saw step 1")), "1", v)
            self.assertEqual(cell(v, row(S, "1 pay")).split("  ")[0], "1 > 1", v)

    def test_scope(self):
        S = [inst("sim", "chat"), inst("legacy", "chat", facts={"entitlementAtOpen": "legacy"}),
             inst("flight", "chat", facts={"installChannel": "testFlight"})]
        S[0]["device"] = "arm64"
        for r in S: r["effectiveChannel"] = r["facts"]["installChannel"]
        self.assertEqual(lines(S), [])
        self.assertEqual(lines([inst("early", "pile", day="2026-12-20")], start="2027-01-01"), [])

    def test_verdict_needs_enough_complete_installs_and_names_the_higher(self):
        def many(v, n, buyers):
            return [inst(f"{v}{i}", v, buy() if i < buyers else None) for i in range(n)]
        self.assertIn("too early to say", "\n".join(lines(many("chat", 20, 1) + many("pile", 20, 15))))
        text = "\n".join(lines(many("chat", 120, 5) + many("pile", 120, 40)))
        self.assertIn("pile is higher than chat", text)
        self.assertIn("US list price is not proceeds.", text)

    def test_the_new_keys_are_read_by_name(self):
        keys = ["savingsPath.due", "savingsPath.priceShown", "savingsPath.shown", "savingsPath.shown.from.hardReplay",
                "paywall.savingsBand.later", "paywall.savingsBand.later.from.hardGate", "ads.planTier.6TB.sent",
                "ads.sent.meta.needs12TBPlan"]
        keys += [f"savingsPath.skip.{k}" for k in U.SAVINGS_PATH_SKIPS]
        for s in U.SAVINGS_PATH_SCREENS:
            keys += [f"onboarding.screen.{s}.{e}" for e in ("shown", "continue", "continue.quick", "seconds", "timed", "unlocked")]
        for k in keys:
            self.assertTrue(U.is_onboarding_key(k), k)
        for k in ("savingsPath.skip.typo", "onboarding.screen.savingsPays.shown", "onboarding.screen.savingsPay.startSaving"):
            self.assertFalse(U.is_onboarding_key(k), k)

    def test_tier_prices(self):
        self.assertEqual(U.TIER_PRICE["lifetime"]["2999"], 29.99)
        self.assertEqual(U.TIER_PRICE["lifetime"]["5999"], 59.99)


if __name__ == "__main__":
    unittest.main()
