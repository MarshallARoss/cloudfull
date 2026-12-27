#!/usr/bin/env python3
"""Writes one-date-a-day.ics: one all-day entry for each date, Dec 28 2026 to Jan 31 2028.
Everybody who starts before the end of January 2027 gets a full year. No alarms, nobody is shown as busy.
The page text calls the date search a report, so the entries only say to try it.
The file is published at https://cloudfull.app/one-date-a-day.ics ."""
import os
import datetime as dt
START, END = dt.date(2026, 12, 28), dt.date(2028, 1, 31)
PAGE = "https://cloudfull.app/one-date-a-day/"
STAMP = "20261227T000000Z"

def esc(s):
    return s.replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,").replace("\n", "\\n")

def fold(line):
    b, out, n = line.encode(), [], 75
    while len(b) > n:
        cut = n
        while b[cut] & 0xC0 == 0x80:
            cut -= 1
        out.append(b[:cut].decode()); b = b[cut:]; n = 74
    out.append(b.decode())
    return "\r\n ".join(out)

L = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Cloudfull//One date a day//EN", "CALSCALE:GREGORIAN",
     "METHOD:PUBLISH", "NAME:One date a day", "X-WR-CALNAME:One date a day",
     "X-WR-CALDESC:" + esc("Clean your camera roll in a year. Each day has one date to look at."),
     "REFRESH-INTERVAL;VALUE=DURATION:P7D", "X-PUBLISHED-TTL:P7D"]
d, n = START, 0
while d <= END:
    name = f"{d:%B} {d.day}"
    L += ["BEGIN:VEVENT", f"UID:{d:%Y%m%d}-one-date-a-day@cloudfull.app", f"DTSTAMP:{STAMP}",
          f"DTSTART;VALUE=DATE:{d:%Y%m%d}", f"DTEND;VALUE=DATE:{d + dt.timedelta(days=1):%Y%m%d}",
          "SUMMARY:" + esc(f"Today's photos: {name}"),
          "DESCRIPTION:" + esc(f'Open Photos and try a search for "{name}", without the year. Delete what you do not need. Done for today.\n\n'
                               f"If the search shows nothing, the page has other ways.\nWith one button: Cloudfull, On this date.\n{PAGE}"),
          f"URL:{PAGE}", "TRANSP:TRANSPARENT", "CLASS:PUBLIC", "END:VEVENT"]
    d += dt.timedelta(days=1); n += 1
L.append("END:VCALENDAR")
open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "docs", "one-date-a-day.ics"), "w", newline="", encoding="utf8").write("\r\n".join(fold(x) for x in L) + "\r\n")
print(n, "dates", START, "to", END)
