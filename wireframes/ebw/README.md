# EBW: easy big storage wins

## What it does
After Empty Bin, "You cleared" shows storage savings, the streak and a link, "Easy big storage wins".
A paid person taps it: the app opens the menu and lights a new row, "EBW".
EBW is a checklist of ways to free a lot of storage. Each row shows the days since its check.
A person who has not paid sees the link greyed out with "Paid plans only".

## Screens
![](overview.png)
1. Paid: savings, streak and link on one screen.
2. Not paid: the same screen, link greyed out.
3. The menu, with a new section under the top card: "Journal", "EBW".
4. EBW: "Clear checklist", then rows with check box, title, age and type (article, recording, directions).

## How it fits in today's code
- Link: below `streakCard`, Cloudfull/Start/YouClearedView.swift:282. Share and Keep going stay (:349).
  The "You did it!" version has no streak card (:284). There the link goes above the note.
- The screen is a cover on the bin sheet: Cloudfull/Trash/TrashView.swift:164. It closes at :294,
  which shows the bin again if items are left. The link must always close the bin sheet too.
- Menu: `AppModeStore.select(.settings)`, Cloudfull/App/AppMode.swift:64.
- New section: after `topCardSection`, Cloudfull/Settings/SettingsView.swift:154.
- "Paid": `AccessGate.provesPayment`, Cloudfull/Store/Access.swift:248 (a trial is not a payment).
  It is also false for `.fork`, a self-built copy. Count that as paid.
  Offline, use `everPaid` (Cloudfull/Store/Entitlements.swift:211) while `access` is `.unknown`.
- Check dates: `UserDefaults` on the phone, one day key per win (`ebw.checked.<id>`).
  Count days with `StreakDay.daysBetween`, Cloudfull/Streak/StreakStore.swift:45.
  "Clear checklist" removes these keys. No sync in this sketch.

## The animation (times are proposals)
1. Tap the link. Set a pending "show EBW" flag.
2. "You cleared" and the bin sheet close together (system dismiss). Skip the rating ask (TrashView.swift:196).
3. When the sheet is gone (FeedView.swift:862 or PhotoFeedView.swift:707), switch to the menu, 0.25 s fade.
4. The EBW row fills with sky color in 0.3 s, holds 1 s, then fades. A tap opens the list.
- Reduce Motion: no fade or fill animation. Switch at once and show the row already lit.

## First wins (Apple and WhatsApp help pages)
| Win | Help page | Frees |
|---|---|---|
| Empty Recently Deleted in Photos | [104967](https://support.apple.com/en-us/104967), [108922](https://support.apple.com/en-us/108922) | iPhone |
| Optimize iPhone Storage for Photos | [105061](https://support.apple.com/en-us/105061) | iPhone |
| Big attachments in Messages | [guide](https://support.apple.com/guide/iphone/delete-messages-and-attachments-iph2c9c4bfcb/ios), [108922](https://support.apple.com/en-us/108922) | both* |
| Keep Messages: 30 days or 1 year | [guide](https://support.apple.com/guide/iphone/delete-messages-and-attachments-iph2c9c4bfcb/ios) | both* |
| Unused apps (offload or delete) | [108429](https://support.apple.com/en-us/108429) | iPhone |
| Old device backups | [108922](https://support.apple.com/en-us/108922) | iCloud |
| Big files in iCloud Drive | [108922](https://support.apple.com/en-us/108922), [104953](https://support.apple.com/en-us/104953) | both |
| Voice memos | [108922](https://support.apple.com/en-us/108922) | both |
| Downloaded music | [102344](https://support.apple.com/en-us/102344) | iPhone |
| Downloaded podcasts | [102243](https://support.apple.com/en-us/102243) | iPhone** |
| Apple TV downloads | [118410](https://support.apple.com/en-us/118410) | iPhone** |
| WhatsApp media | [WhatsApp help](https://faq.whatsapp.com/5503646096388294/?cms_platform=iphone) | iPhone |

\* iCloud only with Messages in iCloud. \*\* The page gives the removal steps but does not mention storage.

## Build steps
1. `Cloudfull/EBW/`: the win list and a small store for check dates, with unit tests.
2. The checklist view and one detail view (directions plus the help link).
3. The menu section (shared with "Journal").
4. The link on "You cleared": paid and greyed states. Check that it fits a small iPhone.
5. The route and animation from the link to the menu. Then translations and analytics.

## Open questions
1. Does a free trial count as paid? Recommended: no, grey until the first payment.
2. What does a tap on the greyed link do? Recommended: nothing for now.
3. Does the menu show "EBW" to people who have not paid? Recommended: no.
4. Who makes the recordings? Recommended: ship written directions and help links first.
5. Should "Clear checklist" ask first? Recommended: yes, one confirm.
