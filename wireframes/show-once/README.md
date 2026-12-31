# Show everything once

Status: a sketch and a plan. No app code. Line numbers match `main` at `f191917`.

## What it does

"only show once in the feed. I see a lot of repeat videos. Everything should be seen once before we repeat."

- The app already keeps a list of what was seen, one for videos and one for photos. The list has holes, and it is erased too early.
- The plan keeps the two lists, closes the holes, and erases only when the whole library was seen.
- Nothing new shows on the screen.

## Screens

![](overview.png)

1. Today: the letters A to G mark where something comes back too early.
2. With the seen record: one rule for both feeds, and which letters each part closes.
3. The feed, as it is today.

## How it fits in today's code

"Seen" today: a video gets its row when its player is ready (`Cloudfull/Feed/PlayerPageView.swift:2252`), a photo after 0.5 s as the current post (`Cloudfull/Photos/PhotoPostView.swift:716`). Rows: `SeenEntry` (`Cloudfull/Storage/Models.swift:89`) and `PhotoSeenEntry` (`Cloudfull/Photos/PhotoModels.swift:67`). In the table, `Deck` is `Cloudfull/Deck/DeckViewModel.swift` and `Photo` is `Cloudfull/Photos/PhotoDeck.swift`. The rows run from the likely biggest cause to the smallest. That order is a judgement, not a measurement.

| | Proved: why it comes back | Exact condition | How often | Proof |
|---|---|---|---|---|
| F | A finished video filter erases its rows and starts again | Last page in Random with a filter: `Deck:1294-1302`; at launch: `Deck:386-402`. Also the Shrinkable filter that the app sets on a new install with 10 or more shrinkable videos (`Cloudfull/Start/FirstOpenFilter.swift:15`) | Each time the filter ends: 15 matches means after 15 swipes | Code; `videoLaunchClearIsScopedToFilter` |
| C | Newest, Oldest and the daily reminder save nothing | `!isSortedMode`: `Deck:1024`, `Photo:599`; the reminder sets Oldest: `Cloudfull/Deck/FeedOptions.swift:282` | Every use of a date sort, every reminder tap | Code |
| A | The last video opens the feed again | First slot at or after the cursor: `Deck:431` | Each cold launch in Random, if the saved order still fits | `testResumesSavedPositionAfterRelaunch` expects it |
| D | Swiped away before the player is ready: no row | The load waits for the swipe to end, then it is cancelled: `PlayerPageView.swift:2193-2199` | Fast swipes and slow iCloud videos | Code; the rate is not measured |
| E | A shrunk copy is a new asset with a new id | `Cloudfull/Jobs/ShrinkService.swift:456`, then "new video": `Deck:1505`, `Deck:1598` | Each shrink | Code |
| B | Photos: the first 60 are picked before the list is read | `Photo:296-299`, its own comment at `Photo:332` | Each cold launch that opens Photos | Code |
| G | Photos: the round ends too early | Rows of kept, binned and deleted photos count (`Photo:899`) but the pool leaves them out (`Photo:810`) | With half kept or deleted, a round over 1,000 photos ends after about 670 | Code; the sum was run |

Smaller, also proved. The walk-through at the first open plays up to 3 of the person's own videos, mostly recent ones (`Cloudfull/Onboarding/Walkthrough/WalkthroughMedia.swift:40`) and saves none as seen, so they show again in the first round. A fully seen photo filter deals windows of 60 that avoid only the last 20 (`Photo:948-963`). A new video round avoids only what is in memory, so with 10 left it protects 10 (`Deck:1318`). A date sort starts at the top after a filter change or refresh (`Deck:579`), and in Photos at each launch (`Photo:1069`). A new phone: rows match on the local id only (`Cloudfull/Storage/SeenStore.swift:52`), which Apple defines "on a given device" (`PHObject.h`). Limited access: when all shared videos were seen, they are dealt again (`Deck:458`).

A new order is made by a filter or sort change, a refresh, or the first launch after Empty Bin (the digest no longer fits: `Deck:1890-1914`; checked with the real `ShuffleEngine`). This does not lose rows. It brings C, D and E back sooner.

The reverse also happens: the next video loads early and gets its row before anyone sees it (`PlayerPageView.swift:609`, `:2252`). It can miss its turn.

Checked, no repeat: new imports, undo from the bin, un-keep, the end page of On this date, a tapped tile on Duo (`insertNext`), and reading 100,000 rows. Suspected, not proved: the same clip saved twice in the library, and a kill in the second before the cursor is saved.

**The record.** Counts as seen: the current page for 0.5 s, in any sort and any filter. Key: `PHAsset.localIdentifier`. Place: the two SwiftData tables of today, on the device. A filter change hides items and erases nothing. A new video has no row, so it gets its turn. When every item in the library was seen, a new round starts. Size for 100,000 items: about 11 MB without cloud keys; reading all takes 1.0 s, asking about 120 ids 26 ms, a batch delete 0.3 s (measured on a Mac, not on an iPhone).

## Build steps

1. Write the tests first, in `CloudfullTests/SeenRuleTests.swift`. Each describes something that is wrong today:
   `filterEndKeepsTheRecord` (5 of 100 match, all 5 seen: 0 rows left today, 5 expected), `fullySeenFilterIsNotEmpty` (today "No videos match": `Deck:770`, `Cloudfull/Feed/FeedView.swift:971`), `appFilterComesOffWhenAllSeen`, `dateSortSavesSeen`, `neighbourIsNotSeen`, `shrunkCopyTakesTheMark`, `photoRoundCountsOnlyWhatIsLeft`, `firstPhotoWindowSkipsSeen`, `walkthroughVideosAreSeen`, `newRoundStartsWithTheOldest`.
2. Add one pure rule, `SeenRule.next(...)`: show unseen, take the app's filter off, play the filter again from memory, or start a new round. `performStart`, `dealFreshCycleForCurrentPool`, `extendDeckAfterExhaustion` and `PhotoDeck.dealWindow` ask it. Only a new round erases.
3. Save "seen" after 0.5 s on the current page in both feeds. Drop the date-sort guard. An item that was passed faster gets one extra turn per round, so a broken video cannot loop.
4. After a launch, step past videos that are in the record. Give a shrunk copy the mark of its original (new callback, wired in `Cloudfull/App/PermissionGateView.swift:550`). Save the walk-through's videos as seen.
5. Photos: check the first window against the table, and end a round only when a deal finds nothing.
6. New round: read `seenAt` (stored today) and put the items seen longest ago first, then erase.

Must stay green: `testScrollFiftyPagesNoEarlyRepeat`, `testPhotoFeedShowsEachPhotoOnceBeforeRepeating`. Must change: `videoLaunchClearIsScopedToFilter` (a filter clears nothing: 100 rows, not 95) and `testResumesSavedPositionAfterRelaunch` (question 2).

Analytics: no existing key changes. `postsSeen.<mode>` counts page changes, not rows (`Cloudfull/Feed/FeedView.swift:1219`). `start.firstFilter.dropped` means "no video matched", so step 2 needs its own key. `firstLoadMs.photos` can rise a little. Swipes and filter resets can shift from the release day on.

## Open questions

1. Do Newest and Oldest hide what was seen? Recommended: no, they list everything, but they save it as seen.
2. After a launch, the last video or the next one? Recommended: the next one, with the last one a swipe back.
3. Your own filter was fully seen: play it again or stop? Recommended: play it again and erase nothing, as Photos does.
4. Is 0.5 s on the poster enough for a video that did not play yet? Recommended: yes, the same as photos.
5. Should the record follow a person to a new phone? Recommended: later, in its own PR, with `PHCloudIdentifier`.
