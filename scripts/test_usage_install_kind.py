#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline test for install_kind_counts and install_kind_lines of scripts/usage_report.py. Fake sessions only.

Run: python3 -m unittest discover -s scripts -p 'test_usage_install_kind.py'
"""
import os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import sess  # noqa: E402

NEW_APP = "1.3.15 (1)"
OLD_APP = "1.3.14 (2)"
START = "2026-12-20"


def one(name, app=NEW_APP, kind=None, day="2026-12-25", dsi=0, facts=None, device=None):
    f = dict(facts or {})
    if kind: f["install.kind"] = kind
    s = sess(name, app=app, day=day, dsi=dsi, facts=f)
    if device: s["device"] = device
    return s


class InstallKindTest(unittest.TestCase):
    def test_exact_numbers(self):
        S = [
            one("n", kind="new"), one("b", kind="back"),
            one("none"),                                              # new build, no word: not known
            one("old", app=OLD_APP),                                  # older version only
            one("older-day", kind="new", day="2026-12-25", dsi=10),   # first day 12-15: before the pull
            one("buyer", kind="new", facts={"entitlement": "legacy"}),   # early buyer
            one("sim", kind="new", device="Simulator"),               # simulator
            one("upd", app=OLD_APP), one("upd", kind="back", day="2026-12-26"),   # updated: old build then new build
        ]
        S[-2]["daysSinceInstall"] = 0
        S[-1]["daysSinceInstall"] = 1
        self.assertEqual(U.install_kind_counts(S, START),
                         {"new": 1, "back": 2, "notKnown": 1, "olderVersion": 1})

    def test_line_shape(self):
        out = U.install_kind_lines([one("n", kind="new")], START)
        self.assertIn("new 1  back 0  not known 0  older version 0", out[-1])
        self.assertIn("early buyers left out", out[-1])

    def test_no_pull_start_counts_every_install(self):
        c = U.install_kind_counts([one("o", kind="new", dsi=10)], None)
        self.assertEqual(c["new"], 1)

if __name__ == "__main__":
    unittest.main()
