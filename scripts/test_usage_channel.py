#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for the effective install channel in scripts/usage_report.py.
No network, no keys.

Run: python3 -m unittest scripts/test_usage_channel.py -v
"""
import os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import usage_report as U  # noqa: E402


def sess(install, channel="__missing__", ads=None, counts=None):
    facts = {}
    if channel != "__missing__": facts["installChannel"] = channel
    if ads is not None: facts["ads.state"] = ads
    return {"install": install, "facts": facts, "counts": counts or {}, "day": "2026-12-09"}


class ResolveChannels(unittest.TestCase):
    def test_unknown_takes_appstore_of_same_install(self):
        self.assertEqual(U.resolve_channels([sess("a", "unknown"), sess("a", "appStore")]), ["appStore", "appStore"])

    def test_unknown_takes_testflight_of_same_install(self):
        self.assertEqual(U.resolve_channels([sess("a", "unknown"), sess("a", "testFlight")]), ["testFlight", "testFlight"])

    def test_lone_unknown_offgate_stays_unknown(self):
        self.assertEqual(U.resolve_channels([sess("a", "unknown", ads="offGate")]), ["unknown"])

    def test_lone_unknown_ads_on_is_appstore(self):
        self.assertEqual(U.resolve_channels([sess("a", "unknown", ads="on")]), ["appStore"])

    def test_conflicting_known_channels_stay_unknown(self):
        out = U.resolve_channels([sess("a", "appStore"), sess("a", "testFlight"), sess("a", "unknown", ads="offGate")])
        self.assertEqual(out, ["appStore", "testFlight", "unknown"])

    def test_missing_fact_is_like_unknown(self):
        self.assertEqual(U.resolve_channels([sess("a"), sess("a", "appStore")]), ["appStore", "appStore"])
        self.assertEqual(U.resolve_channels([sess("b", ads="on")]), ["appStore"])
        self.assertEqual(U.resolve_channels([sess("c")]), ["unknown"])

    def test_known_values_never_change(self):
        rows = [sess("a", "testFlight", ads="on"), sess("a", "appStore"), sess("b", "debug", ads="on")]
        self.assertEqual(U.resolve_channels(rows), ["testFlight", "appStore", "debug"])

    def test_other_installs_do_not_leak(self):
        self.assertEqual(U.resolve_channels([sess("a", "unknown", ads="offGate"), sess("b", "appStore")]), ["unknown", "appStore"])

    def test_stored_fact_is_not_changed(self):
        rows = [sess("a", "unknown"), sess("a", "appStore")]
        U.tag_channels(rows)
        self.assertEqual(rows[0]["facts"]["installChannel"], "unknown")
        self.assertEqual(rows[0]["effectiveChannel"], "appStore")

    def test_purchase_in_reassigned_session_counted_by_appstore_filter(self):
        rows = [sess("a", "unknown", ads="on", counts={"purchase.lifetime.success": 1}),
                sess("a", "appStore")]
        n = U.tag_channels(rows)
        S = [r for r in rows if r["effectiveChannel"] == "appStore"]
        self.assertEqual(n, 1)
        self.assertEqual(sum(r["counts"].get("purchase.lifetime.success", 0) for r in S), 1)


if __name__ == "__main__":
    unittest.main()
