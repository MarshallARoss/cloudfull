# Date button opens the grid

## What it does
- The date on a video becomes a Liquid Glass button.
- A tap brings up the Duo-style grid under the video, with the videos around this one.
- The sort changes to Newest first. A tap on a tile zooms to that video.
- Up and down then move through the same list as the grid.
- A Reset button sits next to the filter button when sort or filters are not the default.
- In the filter menu, Reset moves to the first row.

## Screens
![](overview.png)
1. Feed: glass date button at bottom left; Reset next to the filter button.
2. Filter menu: Reset is the first row.
3. Grid over the lower part, video above, current tile marked, "Newest first".
4. Tapped tile zooms to full screen; swipe moves through the grid's list.

## How it fits in today's code
- Date line: `Cloudfull/Feed/FeedView.swift:3980` (`dateLine`), drawn at `:4015`, inside `captionZone` `:4097`.
- The caption has `.allowsHitTesting(false)` (`FeedView.swift:4146`, other poses `:4213` to `:4423`).
- So a tap on the date does nothing of its own today. A tap on the video stage toggles mute (`Cloudfull/Feed/PlayerPageView.swift:872`).
- Grid: `Cloudfull/Feed/DuoRightPage.swift:128` (`sameDayGrid`), tile `:249`; mounted only in the book pose (`FeedView.swift:619`).
- Use as is: three columns, tile look, duration pill, tap closure.
- Change: tile size math (`DuoRightPage.swift:165`) for a phone-width panel; add the current mark and scrolling.
- Change: data. `DuoContextQueries.sameDay` (`Cloudfull/Library/DuoContextQueries.swift:71`) gives at most 9 from one day or week, oldest first, without the current video.
- The new grid must read a slice of the sorted deck, so grid order and swipe order are the same list.
- Change: thumbnail cache is keyed by day and keeps 6 days (`DuoContextQueries.swift:361`); a long list needs a per-video limit.
- `insertNext` (`Cloudfull/Deck/DeckViewModel.swift:981`) splices one video into the deck. It is not enough here.
- Sorting: `apply(options:)` `DeckViewModel.swift:537` restarts a date sort at the top (`:572`).
- `rebuildSortedDeck(resumeAssetID:)` `:615` can already land on the current video.
- Filter menu: Reset is last (`Cloudfull/Feed/FilterMenuView.swift:56`), Sort first (`:32`).
- Photos have the same menu (`Cloudfull/Photos/PhotoFilterMenuView.swift:53`); the photo date is a header line (`Cloudfull/Photos/PhotoPostView.swift:783`).
- "Not default": `FeedOptions.isDefault`, `Cloudfull/Deck/FeedOptions.swift:156`. The store saves each change (`:349`).
- The app itself can turn Shrinkable on at a new install's first open (`:313`). Then Reset shows from the first video. That is right: it is the quick way out.
- The filter button has several call sites, one per layout (`FeedView.swift:1641` to `:2006`; Photos: `Cloudfull/Photos/PhotoTopBar.swift:128`, `:137`).

## Getting back
- Before the date tap changes anything, keep in memory: sort, filters, deck, current index.
- Close the grid without a tap: restore all of it. The person sees no change.
- After a tap on a tile: Reset restores the kept sort, filters, deck and place.
- On restore, drop videos that were kept, binned or deleted in the meantime.
- A date sort saves nothing as seen today (`DeckViewModel.swift:1024`), so videos watched from the grid come back in Random.
- Without this, going back to Random deals a new cycle and the place is lost (`DeckViewModel.swift:572`).

## Apple API
- Glass button: [`.buttonStyle(.glass)`](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass), iOS 26. The app also has `feedGlassButton(in:)` (`Cloudfull/Design/DesignSystem.swift:71`).
- System zoom: [`matchedTransitionSource(id:in:)`](https://developer.apple.com/documentation/swiftui/view/matchedtransitionsource(id:in:)) on the tile,
  [`navigationTransition(.zoom(sourceID:in:))`](https://developer.apple.com/documentation/swiftui/navigationtransition/zoom(sourceid:in:)) on the destination, iOS 18.
- Apple's page places `navigationTransition` in a `NavigationStack` or a sheet. `FeedView` has neither around the pager.
- In-place option: [`matchedGeometryEffect`](https://developer.apple.com/documentation/swiftui/view/matchedgeometryeffect(id:in:properties:anchor:issource:)).

## Build steps
1. Move Reset to the first menu row.
2. Add the Reset pill beside the filter button, as one view used by each layout.
3. Make the date a glass button that takes taps; keep the rest of the caption as it is.
4. Add keep-and-restore of sort, filters, deck and place to `DeckViewModel`.
5. Add the grid panel on the sorted deck, around the current video.
6. Add tile tap: move the pager to that video, then the zoom.
7. Check scrubbing, mute tap, VoiceOver and the Duo layouts.

## Open questions
1. System zoom or in-place? Recommended: in-place, so the one pager, rail and player stay.
2. Photos too? Recommended: videos first, as requested; photos get the Reset changes only.
3. Should the date sort be saved for the next launch? Recommended: no, until a tile is tapped.
4. Reset after a date tap: earlier view or plain default? Recommended: earlier view; a second tap gives default.
5. Which filters apply in the grid? Recommended: keep the current ones, so grid and feed match.
