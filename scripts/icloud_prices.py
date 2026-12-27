#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Rebuilds the bundled iCloud+ price table from Apple's support page.

The numbers screen (1.3.12) compares the size of the person's library with
Apple's published iCloud+ monthly prices for the person's App Store country.
The app reads the table from Cloudfull/Onboarding/Savings/icloud-prices.json.
This script writes that file.

What it does:
  * fetches https://support.apple.com/en-us/108047, or reads a saved HTML
    file (--html), and parses the price tables;
  * maps country names to ISO 3166-1 alpha-3 codes (the same codes as
    Storefront.countryCode), and prints each name it cannot map;
  * gives the euro-area storefronts that the page does not name the page's
    one "Euro" row, and gives Kosovo (XKS) its own row;
  * checks that each of the 175 App Store territory ids has a row, that no
    row has a key outside that list, that each row has a 50 GB and a 200 GB
    price, and that each currency is a three-letter code;
  * writes the JSON with prices as STRINGS, exactly as Apple prints them
    (for example "5.90"), or with --check compares and writes nothing.

Standard library only. No keys. Prices are public.

Usage:
  python3 scripts/icloud_prices.py                       # fetch, then write the bundled file
  python3 scripts/icloud_prices.py --html saved.html     # parse a saved page instead
  python3 scripts/icloud_prices.py --check                # fetch, compare, write nothing
  python3 scripts/icloud_prices.py --html saved.html --check --read-on 2026-12-26

--check exits 0 when the table matches the file (read_on is ignored), 1 when
it differs, 2 when a check fails. After a rebuild, set
ICloudPriceTable.pricesAsOf in ICloudPrices.swift to the new read_on. The unit
test fails until the two dates match.
"""
import argparse
import datetime
import html
import json
import os
import re
import sys
import urllib.request

URL = "https://support.apple.com/en-us/108047"
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_OUT = os.path.join(REPO, "Cloudfull", "Onboarding", "Savings", "icloud-prices.json")

# The five tiers on the page, in column order. The names are the app's analytics words.
TIERS = ("50GB", "200GB", "2TB", "6TB", "12TB")

# The 175 App Store territory ids (App Store Connect API, /v1/territories, 2026-12-26).
TERRITORIES = (
    "AFG AGO AIA ALB ARE ARG ARM ATG AUS AUT AZE BEL BEN BFA BGR BHR BHS BIH BLR BLZ BMU BOL BRA BRB BRN "
    "BTN BWA CAN CHE CHL CHN CIV CMR COD COG COL CPV CRI CYM CYP CZE DEU DMA DNK DOM DZA ECU EGY ESP EST "
    "FIN FJI FRA FSM GAB GBR GEO GHA GMB GNB GRC GRD GTM GUY HKG HND HRV HUN IDN IND IRL IRQ ISL ISR ITA "
    "JAM JOR JPN KAZ KEN KGZ KHM KNA KOR KWT LAO LBN LBR LBY LCA LKA LTU LUX LVA MAC MAR MDA MDG MDV MEX "
    "MKD MLI MLT MMR MNE MNG MOZ MRT MSR MUS MWI MYS NAM NER NGA NIC NLD NOR NPL NRU NZL OMN PAK PAN PER "
    "PHL PLW PNG POL PRT PRY QAT ROU RUS RWA SAU SEN SGP SLB SLE SLV SRB STP SUR SVK SVN SWE SWZ SYC TCA "
    "TCD THA TJK TKM TON TTO TUN TUR TWN TZA UGA UKR URY USA UZB VCT VEN VGB VNM VUT XKS YEM ZAF ZMB ZWE"
).split()

# Euro-area storefronts that the page does not name. The page covers them with its one "Euro" row.
# (Croatia is named on the page, so it is not in this list.)
EURO_AREA = {
    "AUT": "Austria", "BEL": "Belgium", "CYP": "Cyprus", "DEU": "Germany", "ESP": "Spain", "EST": "Estonia",
    "FIN": "Finland", "FRA": "France", "GRC": "Greece", "IRL": "Ireland", "ITA": "Italy", "LTU": "Lithuania",
    "LUX": "Luxembourg", "LVA": "Latvia", "MLT": "Malta", "NLD": "Netherlands", "PRT": "Portugal",
    "SVK": "Slovakia", "SVN": "Slovenia",
}

# Page names to alpha-3 codes. "Euro" and "Kosovo" are special rows and are not in this map.
A3 = {
    "Anguilla": "AIA", "Antigua and Barbuda": "ATG", "Argentina": "ARG", "Bahamas": "BHS", "Barbados": "BRB",
    "Belize": "BLZ", "Bermuda": "BMU", "Bolivia": "BOL", "Brazil": "BRA", "Canada": "CAN",
    "Cayman Islands": "CYM", "Chile": "CHL", "Colombia": "COL", "Costa Rica": "CRI", "Dominica": "DMA",
    "Dominican Republic": "DOM", "Ecuador": "ECU", "El Salvador": "SLV", "Grenada": "GRD", "Guatemala": "GTM",
    "Guyana": "GUY", "Honduras": "HND", "Jamaica": "JAM", "Mexico": "MEX", "Montserrat": "MSR",
    "Nicaragua": "NIC", "Panama": "PAN", "Paraguay": "PRY", "Peru": "PER", "Saint Lucia": "LCA",
    "St. Kitts and Nevis": "KNA", "St. Vincent and The Grenadines": "VCT", "Suriname": "SUR",
    "Trinidad and Tobago": "TTO", "Turks and Caicos": "TCA", "United States": "USA", "Uruguay": "URY",
    "Venezuela": "VEN", "Virgin Islands, British": "VGB",
    "Afghanistan": "AFG", "Albania": "ALB", "Algeria": "DZA", "Angola": "AGO", "Armenia": "ARM",
    "Azerbaijan": "AZE", "Bahrain": "BHR", "Belarus": "BLR", "Benin": "BEN", "Bosnia and Herzegovina": "BIH",
    "Botswana": "BWA", "Bulgaria": "BGR", "Burkina Faso": "BFA", "Cameroon": "CMR", "Cape Verde": "CPV",
    "Chad": "TCD", "Cote D'Ivoire": "CIV", "Croatia": "HRV", "Czechia": "CZE",
    "Democratic Republic of the Congo": "COD", "Denmark": "DNK", "Egypt": "EGY", "Eswatini": "SWZ",
    "Gabon": "GAB", "Gambia": "GMB", "Georgia": "GEO", "Ghana": "GHA", "Guinea-Bissau": "GNB",
    "Hungary": "HUN", "Iceland": "ISL", "Iraq": "IRQ", "Israel": "ISR", "Jordan": "JOR", "Kenya": "KEN",
    "Kuwait": "KWT", "Lebanon": "LBN", "Liberia": "LBR", "Libya": "LBY", "Madagascar": "MDG",
    "Malawi": "MWI", "Mali": "MLI", "Mauritania": "MRT", "Mauritius": "MUS", "Moldova": "MDA",
    "Montenegro": "MNE", "Morocco": "MAR", "Mozambique": "MOZ", "Namibia": "NAM", "Niger": "NER",
    "Nigeria": "NGA", "North Macedonia": "MKD", "Norway": "NOR", "Oman": "OMN", "Poland": "POL",
    "Qatar": "QAT", "Republic of Congo": "COG", "Romania": "ROU", "Russia": "RUS", "Rwanda": "RWA",
    "São Tomé and Príncipe": "STP", "Saudi Arabia": "SAU", "Senegal": "SEN", "Serbia": "SRB",
    "Seychelles": "SYC", "Sierra Leone": "SLE", "South Africa": "ZAF", "Sweden": "SWE", "Switzerland": "CHE",
    "Tanzania": "TZA", "Tunisia": "TUN", "Türkiye": "TUR", "Uganda": "UGA", "Ukraine": "UKR",
    "United Arab Emirates": "ARE", "United Kingdom": "GBR", "Yemen": "YEM", "Zambia": "ZMB", "Zimbabwe": "ZWE",
    "Australia": "AUS", "Bhutan": "BTN", "Brunei Darussalam": "BRN", "Cambodia": "KHM", "China mainland": "CHN",
    "Fiji": "FJI", "Hong Kong": "HKG", "India": "IND", "Indonesia": "IDN", "Japan": "JPN", "Kazakhstan": "KAZ",
    "Kyrgyzstan": "KGZ", "Laos": "LAO", "Macao": "MAC", "Malaysia": "MYS", "Maldives": "MDV",
    "Micronesia, Federated States of": "FSM", "Mongolia": "MNG", "Myanmar": "MMR", "Nauru": "NRU",
    "Nepal": "NPL", "New Zealand": "NZL", "Pakistan": "PAK", "Palau": "PLW", "Papua New Guinea": "PNG",
    "Philippines": "PHL", "Republic of Korea": "KOR", "Singapore": "SGP", "Solomon Islands": "SLB",
    "Sri Lanka": "LKA", "Taiwan": "TWN", "Tajikistan": "TJK", "Thailand": "THA", "Tonga": "TON",
    "Turkmenistan": "TKM", "Uzbekistan": "UZB", "Vanuatu": "VUT", "Vietnam": "VNM",
}

# Page currency labels that are not ISO 4217 codes.
CURRENCY_LABELS = {"Euro": "EUR"}


class TableError(Exception):
    """The page cannot be turned into a table (for example the Euro row is missing)."""


def txt(fragment):
    """Visible text of an HTML fragment, with tags removed and white space collapsed."""
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", fragment))).strip()


def parse_rows(page):
    """Return (page_date, rows, unparsed). A row is (name, currency, [printed price x 5])."""
    m = re.search(r"datePublished'>([^<]+)<", page)
    page_date = m.group(1).strip() if m else ""
    rows, unparsed = [], []
    for table in re.findall(r"<table.*?</table>", page, re.S):
        for tr in re.findall(r"<tr>(.*?)</tr>", table, re.S):
            cells = [txt(x) for x in re.findall(r"<t[hd][^>]*>(.*?)</t[hd]>", tr, re.S)]
            if not cells or cells[0].startswith("Country"):
                continue
            mm = re.match(r"^(.*?)[\s²³𝄒]*(?:\s(\d))?\s*[²³𝄒]*\s*\(([^)]+)\)$", cells[0])
            if not mm or len(cells) != 6:
                unparsed.append(cells[0])
                continue
            name = re.sub(r"[²³𝄒\s]+$", "", mm.group(1).strip())
            label = mm.group(3)
            currency = CURRENCY_LABELS.get(label, label)
            printed = []
            for cell in cells[1:]:
                found = re.search(r"\d[\d.,]*", cell)
                # A thousands separator would change the number: refuse the row.
                if not found or "," in found.group(0):
                    printed = None
                    break
                printed.append(found.group(0))
            if printed is None:
                unparsed.append(cells[0] + " (price)")
                continue
            rows.append((name, currency, printed))
    return page_date, rows, unparsed


def is_increasing(printed):
    """The five prices must be positive and strictly increasing."""
    values = [float(p) for p in printed]
    return values[0] > 0 and all(b > a for a, b in zip(values, values[1:]))


def entry(currency, printed, name=None, basis=None):
    out = {}
    if name:
        out["name"] = name
    out["currency"] = currency
    out["monthly"] = dict(zip(TIERS, printed))
    if basis:
        out["basis"] = basis
    return out


def build_table(page, read_on, territories=TERRITORIES):
    """Return (table, problems, unmapped). `problems` is a list of strings; an empty list means every check passed."""
    page_date, rows, unparsed = parse_rows(page)
    problems = ["row could not be parsed: " + u for u in unparsed]
    special, store, unmapped = {}, {}, []
    for name, currency, printed in rows:
        if name in ("Euro", "Kosovo"):
            special[name] = (currency, printed)
        elif name in A3:
            store[A3[name]] = entry(currency, printed, name=name)
        else:
            unmapped.append(name)
    for needed in ("Euro", "Kosovo"):
        if needed not in special:
            raise TableError("the page has no '%s' row" % needed)
    euro_currency, euro_printed = special["Euro"]
    for code, name in EURO_AREA.items():
        if code in store:
            problems.append("euro-area code %s is also named on the page" % code)
        store[code] = entry(euro_currency, euro_printed, name=name, basis="Euro row")
    kosovo_currency, kosovo_printed = special["Kosovo"]
    store["XKS"] = entry(kosovo_currency, kosovo_printed, name="Kosovo", basis="Kosovo row")

    problems += ["name has no code mapping: " + n for n in unmapped]
    missing = sorted(set(territories) - set(store))
    extra = sorted(set(store) - set(territories))
    if missing:
        problems.append("territory ids with no row: " + ", ".join(missing))
    if extra:
        problems.append("rows outside the territory list: " + ", ".join(extra))
    for code, row in sorted(store.items()):
        if not re.fullmatch(r"[A-Z]{3}", row["currency"]):
            problems.append("%s: currency '%s' is not a three-letter code" % (code, row["currency"]))
        for tier in ("50GB", "200GB"):
            if not row["monthly"].get(tier):
                problems.append("%s: no %s price" % (code, tier))
        if len(row["monthly"]) == 5 and not is_increasing(list(row["monthly"].values())):
            problems.append("%s: the five prices do not increase" % code)
    usa = store.get("USA")
    if usa is None:
        raise TableError("the page has no United States row")
    table = {
        "source": URL,
        "page_date": page_date,
        "read_on": read_on,
        "USD default": {"currency": usa["currency"], "monthly": dict(usa["monthly"])},
        "storefronts": dict(sorted(store.items())),
    }
    return table, problems, unmapped


def dump(table):
    return json.dumps(table, ensure_ascii=False, indent=1) + "\n"


def same_table(a, b):
    """Equal apart from read_on."""
    return {k: v for k, v in a.items() if k != "read_on"} == {k: v for k, v in b.items() if k != "read_on"}


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "icloud-prices-script"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return response.read().decode("utf-8")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Rebuild the bundled iCloud+ price table.")
    parser.add_argument("--html", help="read this saved HTML file instead of fetching the page")
    parser.add_argument("--out", default=DEFAULT_OUT, help="the JSON file to write or compare")
    parser.add_argument("--check", action="store_true", help="compare with the file and write nothing")
    parser.add_argument("--read-on", default=datetime.date.today().isoformat(),
                        help="the date the page was read (default: today)")
    args = parser.parse_args(argv)

    if args.html:
        with open(args.html, encoding="utf-8") as f:
            page = f.read()
    else:
        page = fetch(URL)
    try:
        table, problems, unmapped = build_table(page, args.read_on)
    except TableError as error:
        print("FAIL: %s" % error)
        return 2
    print("page date: %s | storefronts: %d | not mapped: %s" % (
        table["page_date"], len(table["storefronts"]), ", ".join(unmapped) or "none"))
    if problems:
        for p in problems:
            print("FAIL: " + p)
        return 2
    if args.check:
        try:
            with open(args.out, encoding="utf-8") as f:
                current = json.load(f)
        except (OSError, ValueError) as error:
            print("DIFFERS: cannot read %s (%s)" % (args.out, error))
            return 1
        if same_table(current, table):
            print("OK: %s matches the page (read_on %s)" % (args.out, current.get("read_on")))
            return 0
        print("DIFFERS: %s does not match the page" % args.out)
        return 1
    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        f.write(dump(table))
    print("wrote %s (read_on %s). Set ICloudPriceTable.pricesAsOf to the same date." % (args.out, args.read_on))
    return 0


if __name__ == "__main__":
    sys.exit(main())
