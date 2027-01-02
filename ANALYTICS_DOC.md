# Cloudfull Analytics

This document lists exactly what Cloudfull's anonymous usage analytics send.
It is generated from the app's analytics code, not from a design plan, so it
describes what the app actually does.

## Summary

Cloudfull sends one small analytics record per session. A session runs from
the moment the app comes to the foreground until it goes to the background,
and the record is sent at that point. The record goes to a CloudKit public
database container that belongs to the app's developer, Marshall Ross. Each
record carries a random ID that the app generates once when it is first
installed. This ID does not identify a person: it is not linked to a name, an
email address, or an Apple Account. The app does not send a record when it
runs in the iOS Simulator, and it does not send one during an automated UI
test run. A copy of the app built with a different bundle ID (a fork) never sends
one. A record also never reaches the developer if the phone is not
signed into iCloud, because it has nowhere to go. On the iPhone Duo, many
counters also carry a twin tagged with the physical pose the phone was in
when the event happened (for example `action.videos.keep@1V`), so the
report can break a count down by pose.

## What is sent

Every value below comes straight from a counter or a stored fact in the
app's analytics code. A counter is a running total for the session. A fact is
a single value, written once or updated as it changes. Numbers are exact —
the code does not round or bucket them, except where a value is noted as
rounded for display (such as free space in GB).

Some key names include a placeholder in angle brackets, such as `<mode>`.
The placeholder stands for one of a small, fixed set of values, listed next
to the key.

### Device & app

| Key | Description | Type / format |
|---|---|---|
| `installId` | Random ID for this install of the app. | Random UUID string. |
| `id` | Random ID for this one session record. | Random UUID string. |
| `schema` | Version number of the record's own format. Value `4` marks a record that also carries phone-shape and pose data (see Phone shape and pose). | Exact integer. |
| `app` | App version and build number. | String, e.g. `1.2 (34)`. |
| `ios` | iOS version. | String, e.g. `26.0`. |
| `device` | Hardware model identifier. | String, e.g. `iPhone15,2`. |
| `coldStart` | Whether the session began with a fresh app launch. | Boolean, `0` or `1`. |
| `daysSinceInstall` | Days since the app was first opened on this phone. | Exact integer. |
| `sessionsBefore` | Number of sessions started on this phone before this one. | Exact integer. |
| `appIconSetting` | Which app icon the user has chosen. | One of a fixed set of icon names. |
| `defaultTabSetting` | Which feed (Videos or Photos) opens by default. | One of a fixed set of names. |
| `openMutedSetting` | Whether videos open muted by default. | Boolean, `0` or `1`. |
| `liveDefaultSetting` | Whether Live Photos autoplay by default. | Boolean, `0` or `1`. |
| `dailyReminderSetting` | Whether the daily reminder notification is on. | Boolean, `0` or `1`. |
| `dailyReminderHourSetting` | The hour set for the daily reminder, if it is on. | Exact integer, 0–23. |
| `keepsAlbumSetting` | Whether Keep also adds the item to a "Cloudfull keeps" album. | Boolean, `0` or `1`. |
| `albumSort` | The album picker's sort order (Recent or Alphabetical). | One of a fixed set of names. |
| `endReason` | Why the session record was closed. | One of `background`, `crashOrKill`, `reopen`. |
| `startedAt` / `endedAt` | When the session began and ended. | Exact timestamps. |
| `openedFromNotification` | Whether this session was opened by tapping a notification. | Boolean, `0` or `1`. |
| `notificationKind` | Which notification type opened the session. | Fixed value, `daily`. |
| `runsOn` | What kind of hardware the app runs on. | One of `iPhone`, `iPadCompat` (an iPad running the iPhone app in compatibility mode), `mac`, `other`. |
| `installChannel` | Where this copy of the app came from. | One of `appStore`, `testFlight`, `debug` (a Debug build run from Xcode), `unknown`. `unknown` can be replaced by the known value later in the same session. A session that ends before the app becomes active gets the value at its end when it is known. |
| `appleAds.attribution` | Whether Apple's AdServices says an Apple Ads tap or view brought this install. Asked once per install, and written into every later session like `installChannel`. Absent until Apple answers. | `true` or `false`. |
| `appleAds.campaignId` | The Apple Ads campaign that brought this install. Only when `appleAds.attribution` is `true`. | Apple's campaign number, as text. |
| `appleAds.adGroupId` | The Apple Ads ad group. Only when `appleAds.attribution` is `true`. | Apple's ad group number, as text. |
| `appleAds.keywordId` | The Apple Ads keyword. Absent with Search Match and with Apple Ads Basic. | Apple's keyword number, as text. |
| `appleAds.claimType` | How the ad reached the person: a tap or a view. | Apple's word, such as `Click` or `Impression`. |
| `appleAds.conversionType` | The kind of conversion Apple counted. | Apple's word, such as `Download`, `Redownload` or `PreOrder`. |
| `appleAds.supplyPlacement` | Where the ad showed. | Apple's word, such as `APPSTORE_SEARCH_RESULTS`. |
| `leftHandedSetting` | Whether the Left-handed controls setting is on. Read only when `foldable` is `0`; the Duo hides this setting. | Boolean, `0` or `1`. |
| `foldable` | Whether this phone is an iPhone Duo. | Boolean, `0` or `1`. |

### Library

| Key | Description | Type / format |
|---|---|---|
| `libraryCount` | Number of items in the user's Photos library, read once at the end of the session. | Exact integer, or `-1` if photo access was not granted. |

### Storage

| Key | Description | Type / format |
|---|---|---|
| `freeSpaceGBAtStart` / `freeSpaceGBAtEnd` | Free storage space on the phone, at the start and end of the session. | Exact value in GB, shown to one decimal place. |
| `binItemsAtEnd` | Items sitting in the Bin when the app goes to the background. | Exact integer. |
| `binBytesAtEnd` | Total bytes those bin items would free. | Exact integer, bytes. |
| `bytesFreed.byDelete` / `bytesFreed.byShrink` / `bytesFreed.total` | Bytes freed this session by deleting, by shrinking, and by either. | Exact integer, bytes, running total for the session. |
| `bin.emptied.<mode>.itemCount` | Items cleared by "Empty Bin", by feed (`videos` or `photos`). | Exact integer, running total. |
| `bin.emptied.<mode>.sizedItemCount` | Of those, how many had a known size. | Exact integer, running total. |
| `bin.emptied.<mode>.bytesSum` | Total bytes of the sized items cleared. | Exact integer, bytes, running total. |
| `bin.emptiedOldestDaysMax` | The longest any item sat in the Bin before an empty, in days. | Exact integer, the highest value seen this session. |
| `deleted.videos.durationMsSum` / `deleted.videos.durationCount` | Total length and count of deleted videos. | Exact integer milliseconds / count, running total. |

### Session

| Key | Description | Type / format |
|---|---|---|
| `sessionSeconds` | Length of the session. | Exact integer, seconds. |
| `secondsToFirstAction` | Time from open to the user's first keep, delete, share, album, or shrink. | Exact integer, seconds. |
| `lastEventSeconds` | Time from open to the last counted event. | Exact integer, seconds. |
| `notificationToFirstAction` | Time from a notification tap to the first action, when the app was opened that way. | Exact integer, seconds. |
| `startHour` / `startWeekday` | The hour and weekday the session began, in the phone's local time. | Exact integer. |
| `utcOffsetMinutes` | The phone's time zone offset from UTC. | Exact integer, minutes. |
| `secondsIn.<mode>` | Seconds spent in the Videos feed vs. the Photos feed (`mode` = `videos` or `photos`). | Exact integer, seconds, running total. |
| `firstLoadMs.<mode>` | Time to the first post shown on screen, per feed. After 1.1, a first run deals the feed behind the last onboarding screens, so on those sessions the value is the deal time, not a wait the person saw. See `onboarding.feedRevealed.<mode>.<state>`. From 1.3.15 new B deals the feed behind "Keep the best". | Exact integer, milliseconds. |
| `firstLoadSpannedSessions.<mode>` | Counted instead of `firstLoadMs` when the load began in an earlier session. | Exact integer, running total. |
| `daysToFirst.<what>` | Days from install to the first-ever delete, keep, or bin-empty (`what` = `delete`, `keep`, or `binEmpty`). Written once per phone. (`daysToFirst.paywall` is described under Feature counters.) | Exact integer. |
| `gateScreen.<gate>.seconds` | Seconds spent on a permission gate (`gate` = `welcome`, `limited`, or `denied`). Meaning shift for `welcome`, after 1.1: the seconds from the first onboarding screen to "Continue" on the "Allow full access" screen (screens 1 to 4). Up to 1.1 it was the one welcome screen. Fix, after 1.1: up to 1.1, no gate's value was recorded when the gate was shown at a cold first launch, because the session start cleared the clock. After 1.1, all three gates record it. Seconds count only when the gate is shown and left in the same session. | Exact integer, seconds, running total. |
| `onboarding.screen.<screen>.seconds` | Seconds on one first-run onboarding screen, from shown to the button that left it (`screen` as in `onboarding.screen.<screen>.shown`). Whole seconds, truncated. Counted only when the screen is shown and left in the same session. For an average, divide by `onboarding.screen.<screen>.timed`, not by `shown`: a person who drops off, or who leaves the app on the screen, adds to `shown` but adds no seconds. New after 1.1. After 1.2: on `subscribe` the seconds are the read time before one `Continue`, not the time to choose between two buttons. Meaning shift, after 1.3.1 (1.3.2): a `walkthrough` visit that ends with `Skip` is included, so the average visit gets shorter than a full demo. | Exact integer, seconds, running total. |
| `onboarding.screen.<screen>.timed` | The number of visits to a first-run onboarding screen that recorded seconds (the divisor for `onboarding.screen.<screen>.seconds`). Not a user event. Not counted in a replay. New after 1.1 (added in a fix after the first build of the onboarding). Meaning shift, after 1.3.1 (1.3.2): `walkthrough` visits that end with `Skip` count too. | Exact integer, running total. |
| `photoPermission.seconds` | Seconds taken to answer the system photo-permission prompt. | Exact integer, seconds. |

### Locale

| Key | Description | Type / format |
|---|---|---|
| `country` | Region code from the phone's locale. | Fixed code, e.g. `US`. |
| `language` | Two-letter language code from the phone's preferred language. | Fixed code, e.g. `en`. |
| `timeZone` | The phone's time zone name. | String, e.g. `America/Chicago`. |

### Network

| Key | Description | Type / format |
|---|---|---|
| `networkAtStart` / `networkAtEnd` | Kind of network connection. | One of `wifi`, `5G`, `LTE`, `3G`, `2G`, `cell`, `wired`, `other`, `none`. |
| `networkChanges` | Number of times the network kind changed during the session. | Exact integer, running total. |
| `networkExpensive` | Whether iOS marks the connection "expensive" (for example, a cellular hotspot). | Boolean, `0` or `1`. |
| `lowDataMode` | Whether Low Data Mode is on. | Boolean, `0` or `1`. |

### Display & accessibility

| Key | Description | Type / format |
|---|---|---|
| `darkModeSetting` | Whether the app is displayed in dark mode. The code that reads it did not change after 1.1. Note: after 1.1 the onboarding screens and the two photo-access gates are light (the rest of the app is dark). A session that starts on one of those screens may read a different value than before, because the value is read at the session start. This is not verified on a device. | Boolean, `0` or `1`. |
| `reduceMotion` | Whether Reduce Motion is on. | Boolean, `0` or `1`. |
| `textSize` | The user's preferred text size category. | One of a fixed set, e.g. `L`, `XL`. |
| `lowPowerAtStart` | Whether Low Power Mode was on at the start of the session. | Boolean, `0` or `1`. |

### Audio

| Key | Description | Type / format |
|---|---|---|
| `volumeAtStart` | The phone's output volume at the start of the session. | Exact value, `0.00`–`1.00`. |
| `audioRouteAtStart` / `audioRouteAtEnd` | Where sound plays. | One of `speaker`, `wired`, `bluetooth`, `airplay`, `car`, or another system-reported name. |
| `audioRouteChanges` | Number of times the audio route changed during the session. | Exact integer, running total. |
| `muteButton.muted` / `muteButton.unmuted` | Taps on the mute button, by the state it left the video in. | Exact integer, running total. |
| `liveSwitch.turnedOn` / `liveSwitch.turnedOff` | Taps on the Live Photo on/off switch. | Exact integer, running total. |
| `livePlay.tap` / `livePlay.auto` | Live Photo plays, by whether the user tapped or it auto-played. | Exact integer, running total. |

### Phone shape and pose

On the iPhone Duo, the app tracks which physical shape the phone is folded
or opened into. A new shape must hold for 1 second before it counts as a
change, so a short frame in the middle of a fold or an unfold is not
recorded as its own shape. On a regular iPhone the shape itself never
changes. The exact new keys a regular iPhone's record carries are
`secondsInPose.phone`, `foldable`, `startPose`, `runsOn`,
`leftHandedSetting`, and `modeSwitcherCancelled`. A crash or a kill loses the seconds
of whichever shape was current when it happened, the same way a crash
loses the last few seconds of `secondsIn.<mode>` — both are credited only
on a change of shape/mode or at the end of a session.

| Pose value | What it means |
|---|---|
| `phone` | A regular iPhone, not a Duo. |
| `1V` | The Duo closed, held upright. |
| `1H` | The Duo closed, held sideways. |
| `tent` | The Duo standing in a tent shape. Tent is only detected on the Videos tab; a tent that starts while Photos or Settings shows reads as `1H` until Videos reports it. |
| `3` | The Duo open wide, side by side. |
| `4` | The Duo open like a book. |
| `5` | The Duo open tall, one above the other. |
| `6` | The Duo open flat, like a laptop. |
| `splitL` / `splitR` | A Split View half on the open Duo, next to another app. `splitL` = Cloudfull on the left half; `splitR` = on the right half. |

| Key | Description | Type / format |
|---|---|---|
| `secondsInPose.<pose>` | Seconds spent in each phone shape. | Exact integer, seconds, running total. |
| `poseChange.<from>.<to>` | A change from one phone shape to another, such as a fold or an unfold. | Exact integer, running total. |
| `<key>@<pose>` | A twin of a single real user event above, recorded only on the iPhone Duo. Gives the same count broken down by phone shape. Never added for a running total of any kind (bytes, seconds, or a count of several items, such as `secondsIn.<mode>` or `bin.emptied.<mode>.itemCount`), for `raise`/`set` facts, or for a key starting with `deleted.` or `shareTargetRaw.`. | Exact integer, running total. |
| `startPose` | The phone shape the session started in. | One of the pose values above. |
| `foldPlayback.<from>.<to>.kept` / `.stopped` | After a fold or an unfold while a video was playing on the Videos tab, whether that video was still playing 1 second later (`stopped` if not). | Exact integer, running total. |
| `foldResumeSeconds.<bucket>` | Of the plays marked `stopped` above, how long after the fold the video played again (`bucket` = `lt2`, `lt5`, `ge5`, `never`, or `left`, each measured from the fold itself, not from the 1-second `stopped` check; `left` is a measurement cut short by a swipe away, the page disappearing, or the app leaving the foreground). Every `foldPlayback.*.stopped` count above is covered by exactly one of these five buckets, so they add up to it. | Exact integer, running total. |

### Feature counters

| Key | Description | Type / format |
|---|---|---|
| `action.<mode>.<kind>` | An action taken on an item, by feed and kind (`kind` = `keep`, `unkeep`, `delete`, `share`, `album`, `shrink`). After 1.2: `keep` is the cloud button; the heart is gone. The key is the same. | Exact integer, running total. |
| `keepSource.<mode>.<source>` | A Keep, by how it was done (`source` = `rail` or `doubleTap`). | Exact integer, running total. |
| `keepTapOnAlreadyKept.<mode>` | A double tap to Keep on an item that is already kept, so nothing changed (`mode` = `videos`, `photos`). | Exact integer, running total. |
| `afterPhotoKeep.<result>` | What the user did right after a photo Keep (`result` = `swipe`, `stay`, `back`). | Exact integer, running total. |
| `modeSwitch.<via>` | A switch between the Videos and Photos feeds, by how it was triggered (`via` = `chin`, `quickAction`, `notification`, `endPage`). | Exact integer, running total. |
| `modeSwitchTo.<mode>` | Which feed a mode switch landed on. | Exact integer, running total. |
| `modeSwitcherOpened` | The feed switcher was opened. | Exact integer, running total. |
| `modeSwitcherCancelled` | The feed switcher was opened and the tab already showing was tapped again, so nothing changed. A pick of another tab is counted by `modeSwitch.chin`, `modeSwitchTo.<mode>`, or `settingsOpened`. | Exact integer, running total. |
| `quickAction.<mode>` | The app was opened using a Home Screen quick action, by feed. | Exact integer, running total. |
| `quickAction.onThisDate` | The app was opened using the "On this date" Home Screen quick action (default feed, On this date filter on). | Exact integer, running total. |
| `filterOn.<mode>.<name>` / `filterOff.<mode>.<name>` | A filter was turned on or off, by feed and filter name. | Exact integer, running total. |
| `sortChanged.<mode>.<name>` | The sort order was changed, by feed and the new sort's name. | Exact integer, running total. |
| `filterChange.<mode>` | A filter set was changed, by feed. | Exact integer, running total. |
| `filterReset.<mode>` | The filters were reset to default, by feed. | Exact integer, running total. |
| `postsSeenBeforeFilterReset.<mode>` | Posts seen since the last filter change, at the point of a reset. | Exact integer, running total. |
| `sort.<mode>` | The exact sort order in force when the app opened (only for a feed that has a sort). | One of a fixed set of names. |
| `filters.<mode>` | The exact filters in force when the app opened, as a joined list of names. | String, comma-separated fixed names. |
| `types.<mode>` | The exact media type filters in force when the app opened. | String, comma-separated fixed names. |
| `onThisDateEndPage.<mode>.reached` | The "On This Date" end-of-feed page was reached. | Exact integer, running total. |
| `onThisDateEndPage.<mode>.<tap>` | A button tapped on that end page (`tap` = `keepScrolling`, `toPhotos`, `toVideos`). | Exact integer, running total. |
| `seenAllPage.<mode>.reached` | The last page of a feed (everything was seen once) came up, by feed. It can count more than once in a session. It also counts when the last item was flicked past and the page goes away again. New in: next version (not released). | Exact integer, running total. |
| `seenAllPage.<mode>.startAgain` | "Start again" was tapped on that page. New in: next version (not released). | Exact integer, running total. |
| `seenAllPage.videos.toPhotos`, `seenAllPage.photos.toVideos` | The second button on that page ("Go to Photos" or "Go to Videos") was tapped. Also counted as `modeSwitch.endPage`. New in: next version (not released). | Exact integer, running total. |
| `dailyReminderAsk.<at>.<answer>` | The daily reminder opt-in prompt was answered (`at` = `firstDelete` or `endPage`; `answer` = `yes` or `notNow`). Unchanged after 1.1, and never sent after "Enable notifications" on the onboarding screen "Daily clean up", which marks this prompt answered for good. | Exact integer, running total. |
| `notificationPermission.allowed` / `notificationPermission.denied` | The system notification-permission prompt was answered. Unchanged after 1.1, and now also sent from "Enable notifications" on the onboarding screen "Daily clean up". | Exact integer, running total. |
| `notificationTap.<kind>` | A notification was tapped, by kind (`kind` = `daily`). | Exact integer, running total. |
| `openedNearDailyReminder` | The app was opened within an hour of the set daily reminder time. | Exact integer, running total. |
| `pullRefresh.<mode>` | The feed was pulled to refresh. | Exact integer, running total. |
| `photoPinchZoom` | A pinch-to-zoom gesture on a photo. | Exact integer, running total. |
| `video.fastForwardHold` | A fast-forward hold gesture on a video. | Exact integer, running total. |
| `video.scrub` | A scrub gesture on a video's timeline. | Exact integer, running total. |
| `video.rotatedToFullscreen` | A video was rotated into fullscreen. | Exact integer, running total. |
| `video.rotatedToFullscreenIn.<pose>` | The same event, split by the iPhone Duo phone shape it happened in. Not written on a regular iPhone, where it would only repeat `video.rotatedToFullscreen`. | Exact integer, running total. |
| `laptopPager.next` / `.previous` | The Duo's laptop pose (6) Previous/Next button was tapped. | Exact integer, running total. |
| `duoGrid.tap.day` / `.tap.week` | A tap on a tile in the Duo book pose's (4) right-page grid, by whether the grid fell back from "Same day" to "Same week". | Exact integer, running total. |
| `duoGrid.scroll` | A drag on the Duo book pose's (4) right-page grid. | Exact integer, running total. |
| `video.served.<W>x<H>` | The pixel size of a video actually played, exact width and height. | Exact integer counter keyed by resolution, e.g. `video.served.1920x1080`. |
| `video.clipsLogged` / `video.secondsLogged` | Clips finished on screen, and total seconds watched. | Exact integer, running total. |
| `video.logStalls` / `video.droppedFrames` / `video.clipsWithTrouble` | Playback stalls and dropped frames reported by the player, and clips that had either. | Exact integer, running total. |
| `video.clipsNoLog` | A clip that played with no playback log at all. | Exact integer, running total. |
| `video.stalledMidPlay` | A clip ran out of buffered data while playing. | Exact integer, running total. |
| `video.loops` | A feed video reached its end and looped while still on screen. | Exact integer, running total. |
| `deleted.<mode>.sizeUnknown` | An item was deleted before its size could be read. | Exact integer, running total. |
| `deleted.<mode>.res.<W>x<H>` | The exact pixel size of a deleted item, by feed. | Exact integer counter keyed by resolution, e.g. `deleted.videos.res.1920x1080`. |
| `postsSeen.<mode>` | Posts seen in the feed. | Exact integer, running total. |
| `swipes.<mode>` / `swipesBack.<mode>` | Swipes in the feed, and swipes that went backward. A page move made by a button (the trash button, pose 6's Previous/Next, Play Next) is not a swipe. | Exact integer, running total. |
| `afterDelete.<mode>.back` / `.swipe` / `.stay` | What happened in the 5 seconds after a delete: swiped back, swiped on, or stayed. On the Duo's laptop pose (6), the Previous/Next buttons count here too, alongside a swipe. | Exact integer, running total. |
| `afterDeleteByButton.<mode>.back` / `.swipe` | Of the above, the ones closed by a laptop-pose (6) Previous/Next button instead of a swipe. | Exact integer, running total. |
| `bin.open` / `bin.preview` | The Bin was opened, or a bin item was previewed. | Exact integer, running total. |
| `bin.emptyTapped` | "Empty Bin" was tapped (before the system confirms). | Exact integer, running total. |
| `bin.emptiedCount` | An empty of the Bin was confirmed. | Exact integer, running total. |
| `bin.restore` | An item was restored from the Bin. The total; equals `bin.restore.shrunk` + `bin.restore.deleted`. | Exact integer, running total. |
| `bin.restore.shrunk` / `bin.restore.deleted` | The same restore, split by whether the item was a shrunk original (`replacementBytes > 0`) or a plain delete. | Exact integer, running total. |
| `keepPulledFromBin.<mode>` | A Keep pulled an item back out of the Bin queue. | Exact integer, running total. |
| `unqueuedInFeed.<mode>` | A second trash tap took an item back out, without opening the Bin. | Exact integer, running total. |
| `shrink.sheet` / `shrink.cancel` | The Shrink sheet was opened, or cancelled. | Exact integer, running total. |
| `shrink.<outcome>` | How a started shrink ended (`outcome` = `done`, `failed`, `originalKept.liked`, `originalKept.cancelled`, `originalKept.queueRefused`). | Exact integer, running total. |
| `shareSheetOpened.<mode>` | The share sheet was opened, by feed. | Exact integer, running total. |
| `shareTarget.<target>` | Where a share finished, from a fixed list of apps and system actions (for example `messages`, `mail`, `airDrop`, `instagram`, `whatsapp`, `cancelled`, `other`). | Exact integer, running total. |
| `shareTargetRaw.<id>` | The exact system identifier of the share target app, up to 64 characters, alongside the mapped name above. | String key, a system activity or app identifier, not user-typed text. |
| `shareFailed` | A share attempt failed. | Exact integer, running total. |
| `shareKind.<kind>` | What kind of file was shared (`kind` = `movie`, `still`, `live`, `liveMovie`). | Exact integer, running total. |
| `album.new` / `album.existing` | An item was added to a new album, or an existing one. | Exact integer, running total. |
| `album.cancel` | The album picker was cancelled. | Exact integer, running total. |
| `album.sortChanged` | The album picker's sort order was changed. | Exact integer, running total. |
| `appIcon.<name>` | An app icon was chosen, by name. | Exact integer, running total. |
| `appIcon.failed` | Setting the app icon failed. | Exact integer, running total. |
| `keepAlbum.added` / `.alreadyThere` / `.removed` / `.failed` | The "Cloudfull keeps" album was updated, or the update failed. | Exact integer, running total. |
| `gateScreen.<gate>.shown` | A permission gate screen was shown (`gate` = `welcome`, `limited`, `denied`). Meaning shift for `welcome`, after 1.1: the first-run onboarding started (or started again after a quit) while photo access was not yet asked. It is the first onboarding screen. Up to 1.1 it was the one welcome screen. | Exact integer, running total. |
| `gateScreen.<gate>.<via>` | How the user left a gate screen (`via` = `continue` or `openSettings`). Meaning shift for `welcome.continue`, after 1.1: "Continue" on the "Allow full access" screen, which raises the iOS photo prompt. Up to 1.1 it was "Continue" on the one welcome screen. | Exact integer, running total. |
| `photoPermission.<name>` | The photo-permission prompt was answered this session, by the choice made. | Exact integer, running total. |
| `photoPermissionAtStart` / `photoPermissionAfterSettings` | The app's photo access level at session start, and after a return from the Settings app. | One of `full`, `limited`, `denied`, `restricted`, `notAsked`, `other`. |
| `onboarding.<step>` | First-run onboarding progress (`step` = `shown`, `completed`, or `resumed`). Meaning shift, after 1.1: `shown` is a person who started the onboarding on this build and gave full photo access, so the screens after the photo question follow (up to 1.1: the old tour after the photo question appeared). `completed` is the onboarding handing over to the feed, after the last screen or after the skips (up to 1.1: "Continue" on the old tour). `resumed` is new after 1.1: a launch continued unfinished screens after the photo question. Meaning shift for replays, after 1.1: up to 1.1, "Show onboarding again" in Settings also counted `shown` and `completed`, because it showed the old tour again. After 1.1, a replay counts none of the `onboarding.*` keys. It counts `onboardingReplay.finished`, and a "Subscribe now" in a replay while locked counts as a paywall from `settings` (see the `paywall.shown.<source>` row). After 1.2: `completed` follows the paywall for each locked person (it closes), and a new screen, `walkthrough`, can come before it. | Exact integer, running total. |
| `onboarding.screen.<screen>.shown` | A first-run onboarding screen was shown (`screen` = `welcome`, `whatItDoes`, `howItWorks`, `allowAccess`, `notifications`, `subscribe`). Not counted in a replay from Settings. New after 1.1. After 1.2: `screen` also takes `walkthrough` (shown only when the person gave photo access and the library has 3 or more videos). | Exact integer, running total. Meaning shift (1.3.6): `onboarding.screen.notifications.shown` now includes people whose iOS notification status is denied (our one popup was used); before 1.3.6 they never saw the screen. |
| `onboarding.screen.subscribe.unlocked` | Screen 6 (`subscribe`) was shown, and then closed with no tap because a settled unlock arrived while it showed. Not a user event. Not counted in a replay. New after 1.1. | Exact integer, running total. |
| `onboarding.screen.<screen>.<button>` | A button on a first-run onboarding screen was tapped (`button` = `continue`, `enableNotifications`, `skip`, `subscribeNow`, `tryItFirst`). `continue` is on screens `welcome` to `allowAccess`, `enableNotifications` and `skip` on `notifications`, `subscribeNow` and `tryItFirst` on `subscribe`. Not counted in a replay. New after 1.1. After 1.2: `continue` is also on `walkthrough` and on `subscribe`; `subscribeNow` and `tryItFirst` stop on a new flow. On `notifications` the two buttons swap places (`skip` above `enableNotifications`), so the split moves by design. From 1.3.15, `skip` on `notifications` reads "I like overpaying"; the key names of both buttons are the same. | Exact integer, running total. Meaning shift (1.3.6): `onboarding.screen.notifications.enableNotifications` and `.skip` now also come from denied people (Enable then opens the iOS notification settings, counted in `onboarding.notifications.openedSettings`, and the screen is left only when the person skips or comes back allowed). |
| `onboarding.autoSkip.<screen>` | A first-run screen was skipped without being shown: `notifications` when iOS already had a notification answer, `subscribe` when the app was already unlocked before screen 6 showed (a screen 6 that was shown and then closed by an unlock counts `onboarding.screen.subscribe.unlocked` instead). Not a user event. New after 1.1. After 1.2: `screen` also takes `walkthrough`. | Exact integer, running total. Meaning shift (1.3.6): `onboarding.autoSkip.notifications` now counts ALLOWED people only (iOS status authorized, provisional or ephemeral). Before 1.3.6 it counted allowed AND denied people, so it falls after 1.3.6 by the denied share. |
| `onboarding.feedRevealed.<mode>.<state>` | At the end of the first-run onboarding, the feed under it was already loaded (`state` = `ready`) or still loading (`loading`), by feed (`mode` = `videos`, `photos`). `ready` means the first deck is dealt and the active page is primed. It does not mean that the neighbour pages are buffered: while the onboarding holds the feed, neighbour pre-roll waits. Not a user event. Not counted in a replay. A flow that finishes inside the store's init, before the feed reports its state (stored stage `subscribe`, full photo access, and the purchase already known as unlocked from the cache, for example a purchase from screen 6 that finished before a quit), records `onboarding.completed` but no `onboarding.feedRevealed`. A flow that finishes a moment later with no screen shown (for example from the notification answer) does record it. New after 1.1. After 1.2: it is counted after the paywall for each locked person, and after the new walk-through screen. From 1.3.15 new B: it is written at `Continue` on "Keep the best", and `loading` = the feed was not ready at that tap; most of these people then saw "Loading videos…". | Exact integer, running total. |
| `onboardingReplay.finished` | A replay of the onboarding from Settings reached its end. New after 1.1. | Exact integer, running total. |
| `onboarding.screen.walkthrough.shown` / `onboarding.screen.walkthrough.continue` / `onboarding.screen.walkthrough.seconds` / `onboarding.screen.walkthrough.timed` | The new walk-through screen (`walkthrough`, between `allowAccess` and `notifications`) was shown, left by `Continue`, and the seconds and timed visits behind it, like the other first-run screens. Not counted in a replay from Settings. New after 1.2 (item V1). | Exact integer, running total. |
| `onboarding.autoSkip.walkthrough` | The walk-through was skipped without being shown, because the library holds fewer than 3 videos (`walkthrough.videosFound` says how many). Also counted when the 3 videos could not load after the screen showed; then `onboarding.screen.walkthrough.shown` and `onboarding.walkthrough.mediaFailed` are there too. Not a user event. New after 1.2 (item V2). | Exact integer, running total. |
| `onboarding.screen.subscribe.continue` | `Continue` on the last onboarding screen, "Keep the best". It is the one button of that screen after 1.2; `subscribeNow` and `tryItFirst` stop on a new flow. New after 1.2 (item V3). From 1.3.15 new B: "Keep the best" comes right after Allow access, before the feed, and its `Continue` opens the feed. So the `onboarding.screen.subscribe.*` numbers of new B are not comparable with 1.3.14, with A or with old B. | Exact integer, running total. |
| `onboarding.walkthrough.step.<step>` | A part of the walk-through started (`step` = `delete`, `shrink`, `emptyBin`, `photosSettings`, `keep`, `share`; `end` = `Continue` appears, after the real share sheet closes). Planned starts: 0, 3.75, 7.70, 14.25, 19.45 and 22.20 s; the sheet shows at 24.0 s. Not counted in a replay. New after 1.2 (item K1). Meaning shift, after 1.3.1 (1.3.2): `end` is now the end of the demo (about 24 s), when `Continue` and the share link show, with no share sheet before it. | Exact integer, running total. |
| `onboarding.walkthrough.shareOpened` | The last part of the walk-through shows the app's real share sheet (for video 3, with the "sent from cloudfull.app" line, no paywall). This counts when the sheet appears. Not counted in a replay from Settings. The old share keys do not count this share. New after 1.2 (item K30). Meaning shift, after 1.3.1 (1.3.2): the sheet opens only after a tap on "Share with a friend" (`onboarding.walkthrough.shareLink.tap`), not by itself at 24 s, so far fewer installs count it. | Exact integer, running total. |
| `onboarding.walkthrough.share.<target>` | Where the walk-through's real share sheet went (`target` = the same families as `shareTarget.<target>`: `messages`, `mail`, `save`, `airDrop`, `copy`, `album`, `cancelled`, `instagram`, `whatsapp`, `telegram`, `signal`, `facebook`, `messenger`, `snapchat`, `tiktok`, `x`, `threads`, `discord`, `slack`, `reddit`, `pinterest`, `notes`, `files`, `print`, `reminders`, `shortcuts`, `markup`, `other`; `cancelled` = the person closed the sheet with no share). Not counted in a replay from Settings. `shareSheetOpened.<mode>`, `shareTarget.<target>`, `shareTargetRaw.<id>`, `action.<mode>.share` and `shareKind.<kind>` do not count this share, and it sends no ad event. New after 1.2 (item K31). | Exact integer, running total. |
| `onboarding.walkthrough.tapDuringPlay.<step>` | A tap on the screen during a part, before `Continue` shows (`step` as in `onboarding.walkthrough.step.<step>`, without `end`). Not counted in a replay. New after 1.2 (item K2). | Exact integer, running total. |
| `onboarding.walkthrough.secondsToContinue` / `onboarding.walkthrough.timedContinue` | Whole seconds from `Continue` appearing to the tap on it, in the same session, and the number of taps behind it (the divisor). New after 1.2 (item K3). Meaning shift, after 1.3.1 (1.3.2): the wait before the `Continue` tap now includes the time in the share sheet when the person opened it from "Share with a friend" (it was the time after the sheet closed before). | Exact integer, running total. |
| `onboarding.walkthrough.leftAppAt.<step>` | The app went to the background during the walk-through, by the part that was playing (`step` as in `onboarding.walkthrough.step.<step>`; `end` = `Continue` showed and was not tapped). First run only. New after 1.2 (item K4). Meaning shift, after 1.3.1 (1.3.2): `end` now also holds the time in the share sheet opened from the link (the demo has ended then), and `share` is only the last part of the demo before the end; before, `share` held the share-sheet time. | Exact integer, running total. |
| `onboarding.walkthrough.mediaFailed` | One of the chosen videos did not load in time (for example a video that lives only in iCloud). New after 1.2 (item K5). | Exact integer, running total. |
| `walkthrough.videosFound` | How many videos the walk-through route found when it decided to show or skip the screen. Written once, in the session that decided. New after 1.2 (item F1). | One of `0`, `1`, `2`, `3plus`. |
| `onboarding.walkthrough.skip` | The person tapped the light `Skip` under the walk-through, before its end. It leaves like `Continue` (next screen: notifications) and is never counted as the end or as the ad event "tutorial complete". Not counted in a replay. New in 1.3.2. | Exact integer, running total. |
| `onboarding.walkthrough.skipAt.<step>` | The part of the walk-through that was playing at the `Skip` tap (`step` = `delete`, `shrink`, `emptyBin`, `photosSettings`, `keep`, `share`, or `none`). `end` cannot happen. Not counted in a replay. New in 1.3.2. `none` = no part had started yet (a `Skip` tap while the videos still load). | Exact integer, running total. |
| `onboarding.walkthrough.skipSeconds` | Whole seconds from the walk-through's first frame to the `Skip` tap. Not written when no frame had played. Last value wins. New in 1.3.2. | Exact integer, seconds. |
| `onboarding.walkthrough.shareLink.shown` | The walk-through reached its end and showed the "Share with a friend" link above `Continue`. Not a user event. Not counted in a replay. New in 1.3.2. | Exact integer, running total. |
| `onboarding.walkthrough.shareLink.tap` | The person tapped "Share with a friend". The real share sheet opens only from this tap; `onboarding.walkthrough.shareOpened` and `onboarding.walkthrough.share.<target>` still record after it. Not counted in a replay. New in 1.3.2. | Exact integer, running total. |
| `onboarding.screen.walkthrough.skip` (and `onboarding.screen.walkthrough.skip.quick`) | The generic screen-button key (`button` = `skip`) now also exists for the `walkthrough` screen: a `Skip` tap leaves the screen, and `.quick` is a tap less than 2 seconds after the slide into the screen ended. The visit's seconds count in `onboarding.screen.walkthrough.seconds` and `.timed` like any visit. There are no `.skip.seconds` keys. New in 1.3.2. | Exact integer, running total. |
| `onboarding.trail` | An ordered record of one install's first run, as one install fact (written into every session of the install, so every later session carries the trail so far). Tokens are `word@seconds` joined by `>`, the seconds counted from the first onboarding screen, for example `welcome@0>welcome.continue@4>photos.full@9>wt.skip.keep@20>completed@40>swipe*14@43>left@90`. It starts at the first onboarding screen (or at a launch that resumes an unfinished onboarding, so an install that finished its onboarding before 1.3.2 has no trail), covers the onboarding, then the feed after it. It stops at the end of the first session with feed use after the completion (the app goes to the background), or at 120 tokens (the last token is then `trunc`). Words (all fixed, never an id, a file name or typed text): onboarding screens `welcome`, `whatItDoes`, `howItWorks`, `allowAccess`, `walkthrough`, `notifications`, `subscribe` (shown), from 1.3.15 `savingsPay`, `savingsGoal`, `savingsAmount`, `savingsChat`, `savingsPile` and `savingsPath.skip.<reason>` and `<screen>.<button>` (a tap: `continue`, `enableNotifications`, `skip`, `subscribeNow`, `tryItFirst`); `autoSkip.<screen>`; `<screen>.unlocked`; `postPhotos`; `resumed`; `resumedAt.<stage>`; `photos.full` / `photos.limited` / `photos.denied` (the iOS answer); `videos.<0\|1\|2\|3plus>`; `countTimeout`; walk-through `wt.<step>`, `wt.tap.<step>`, `wt.skip.<step>`, `wt.mediaFailed`, `wt.linkShown`, `wt.linkTap`, `wt.shareOpened`, `wt.share.<target>`; `notif.allowed` / `notif.denied`; (1.3.12) `paywall.messageSheet` (the "Message me" sheet showed), `messageSheet.message`, `messageSheet.trial`, `messageSheet.closed`; `paywall.<source>`, `plan.monthly` / `plan.lifetime` (the plan tap, which is when Apple's sheet opens), `paid` / `trial` (a purchase that started an introductory free trial; the plan is not paid yet) / `cancelled` / `pending` / `failed` / `unverified` (the purchase result), `paywallClose.<outcome>`; `completed`; after it `swipe` (a run is one token with a count, `swipe*14`, with the time of the first swipe), `keep` / `unkeep` / `delete` / `share` / `album` / `shrink` (an action button tap), `mode.videos` / `mode.photos`; and `left` / `back` (the app left the foreground, and came back). Not recorded in a replay from Settings after the trail stopped. The same word repeated back to back is one token with a count (`wt.tap.delete*12@20`). Saving: the trail is kept in memory per event and written to the phone by the session's save loop (at most 2 seconds later), when the app goes to the background and when a session ends, so a kill loses at most the last 2 seconds of tokens. `skipAt.none` and `wt.skip.none` mean no part had started. A Settings replay adds nothing. Longest possible value: 5,999 characters (120 tokens of at most 49 characters plus separators; a word is cut at 36 characters; a hard guard cuts the line at 6,000). New in 1.3.2. | A string, up to 5,999 characters. |
| `walkthrough.countTimedOut` | The video count did not answer within 5 seconds, so the walk-through was skipped (`walkthrough.videosFound` then reads `0`). First run only. Not a user event. New after 1.3 (version 1.3.1). | Exact integer, running total. |
| `walkthrough.countMs` | Milliseconds the video count took to answer. Not written when the count timed out. First run only. New after 1.3 (version 1.3.1). | Exact integer, milliseconds. |
| `onboarding.notifications.openedSettings` | On the onboarding Notifications screen the iOS status was `denied` (our one popup was already used), and the person tapped Enable: the app's iOS notification settings opened. First run only. Not a user event. The trail word is `notif.settings`. New in 1.3.6. | Exact integer, running total. |
| `onboarding.notifications.allowedFromSettings` | The person came back from iOS Settings with notifications on, and the onboarding went on as allowed. It also counts when iOS ended the app while the person was in Settings: a flag saved on the phone at the Enable tap brings the visit back at the next launch. First run only. Not a user event. The trail word is `notif.allowedFromSettings`. New in 1.3.6. Rule from 1.3.6: allowed (authorized, provisional, ephemeral) skips the screen (`onboarding.autoSkip.notifications`, as before); not decided shows the iOS popup; denied now SHOWS the screen (before 1.3.6 it was skipped) and Enable opens the settings. Skip works as before. | Exact integer, running total. |
| `walkthrough.recount` / `walkthrough.recountFound.<0\|1\|2\|3plus>` | The first video count was 0, so the app waited 1.5 seconds and counted the library again (PhotoKit can answer 0 right after the access grant, before the library has loaded). `walkthrough.recount` counts each second count that answered; `walkthrough.recountFound.<bucket>` is what it found. `walkthrough.videosFound` holds the SECOND answer. `walkthrough.countMs` keeps its meaning (the first count's time). A second count that times out writes only `walkthrough.countTimedOut`. The recount runs only when 1.5 seconds still fit before the 5 second time-out (a first 0 that comes later is delivered as before, so `walkthrough.countTimedOut` keeps its meaning). When the second count finds videos, the early candidate read is started again, so the walk-through never plays on an empty first read; a load that settles with no videos skips the walk-through at once (`onboarding.walkthrough.mediaFailed`, `onboarding.autoSkip.walkthrough`). First run only. Not a user event. New in 1.3.5. | Exact integer, running total. |
| `onboarding.screen.savings.<shown\|startSaving\|startSaving.quick\|seconds\|timed\|leftApp\|leftAppSeconds\|returnedTo\|unlocked>` | The generic screen keys for the numbers screen (`screen` = `savings`, 1.3.12). It shows after "Keep the best" and before the hard paywall, for a settled never-paid person whose library is above 50 GB. `startSaving` is its one button. `unlocked`: a settled unlock closed the screen with no tap (expect 0). First run only: a hard replay uses the `savings.*` keys below. Trail words `savings`, `savings.startSaving`, `savings.unlocked`. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `savings.paywallDue` | The paywall was due from "Keep the best" for a settled never-paid person (hard gate), whether the numbers screen showed or was skipped. First run and hard replay. A person who has access never reaches this point. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `savings.skip.<underFifty\|overMax\|noFullAccess\|notReady>` | The paywall was due and the numbers screen was skipped: the library is 50 GB or less; no iCloud tier is big enough (above 12 TB); Photos access is not full; the estimate was not ready when the paywall was due (still running, too few samples, past the 30 second safety limit, or no storefront answer yet in the first 4 seconds). The trail word is `savings.skip.<reason>`. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `savings.shown.replay` / `savings.startSaving.replay` | The same two moments in a hard replay (a never-paid person gets the onboarding again at a cold launch). A hard replay writes no `onboarding.screen.savings.*` key. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `savings.years.<1\|5\|10>` / `savings.startSaving.years.<1\|5\|10>` | A tap that changed the year segment on the numbers screen (the same segment again counts nothing), and the segment that was selected at "Start saving". The trail word for a change is `savings.y<n>`. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `savings.estimate.timedOut` / `savings.estimate.fewSamples` | Why a skip was `notReady`: `timedOut` = the estimate was still running when the paywall was due, or at the 30 second safety limit (counted once); `fewSamples` = too few file sizes could be read from the sample. The estimate starts when Photos access is allowed (in a hard replay, at the restart) and has no 4 second limit. A first read with no photos or too few sizes is read once more after 1.5 seconds, so `fewSamples` is about the second read. A flow that ends with no paywall stops the estimate and counts no `timedOut`. Not counted for a person who already has access (while access is not yet known, the count waits). New in 1.3.12. | Exact integer, running total. |
| `savings.estimateMs` | Milliseconds the library size estimate took (a sample of file sizes, no walk of the library: at most 72 before 1.3.15, at most 1400 from 1.3.15; when the bin's run is shared, the time of that run, without the time it was paused because the bin was closed). When the library was read twice, the time of the second read. A session fact. Not sent for a person who already has access, or for a run that was cancelled (for example when the paywall was due). New in 1.3.12. | Exact integer, milliseconds. |
| `paywall.savingsBand.shown` / `paywall.savingsBand.shown.from.<onboardingEnd\|hardReplay>` / `paywall.savingsBand.droppedCompact` | The onboarding paywall showed with the saving band (once per visit; under the monthly card before 1.3.15, inside the one-time card from 1.3.15, and then only for the visit the savings path raised), by source; and the band was dropped on a short screen. The trail word is `paywall.band`. New in 1.3.12. | Exact integer, running total. |
| `paywall.messageSheet.shown` / `paywall.messageSheet.shown.from.<source>` | The small "Message me" sheet showed. It shows once per install, after a person closes Apple's payment sheet for the MONTHLY free trial without buying (a never-paid person who is eligible for the trial, with no plan and no other alert or sheet up). `<source>` is the paywall that raised it (`onboardingEnd`, `hardGate`, `hardReplay`, ...). The trail word is `paywall.messageSheet`. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `paywall.messageSheet.message` | "Message Marshall" was tapped in the sheet (a mail draft opens; the price screen's own `paywall.link.support` counts the same tap too). The trail word is `messageSheet.message`. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `paywall.messageSheet.trial` | The trial button was tapped in the sheet (Apple's payment sheet opens; `purchase.monthly.started` and `purchase.monthly.startFrom.<source>` count that start once). The trail word is `messageSheet.trial`. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `paywall.messageSheet.closed` | The sheet was closed by the swipe down with no tap on either button (the sheet has no other close control). The trail word is `messageSheet.closed`. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `purchase.monthly.trialStart.fromMessageSheet` | A free trial start whose Apple sheet was opened by the sheet's trial button. An extra count: `purchase.monthly.trialStart` still counts every trial. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `purchase.monthly.cancelled.fromMessageSheet` | Apple's payment sheet, opened by the sheet's trial button, was closed without a purchase. An extra count: `purchase.monthly.cancelled` and `purchase.monthly.cancelFrom.<source>` count it too. The sheet stays open and never shows again. New in 1.3.12. **Stops in 1.3.15.** | Exact integer, running total. |
| `purchase.monthly.trialStart.afterSavings` / `purchase.lifetime.success.afterSavings` | A trial start / a lifetime sale on a paywall visit that showed the band. The existing `purchase.monthly.trialStart` and `purchase.lifetime.success` keep their meaning and still count the same sale. New in 1.3.12. **`purchase.monthly.trialStart.afterSavings` stops in 1.3.15** (the price screen sells no monthly plan); `purchase.lifetime.success.afterSavings` goes on: the visit the savings path raised. | Exact integer, running total. |
| `walkthrough.startMs` | Milliseconds from the walk-through shown to its first frame playing. New after 1.2 (item F2). | Exact integer, milliseconds. |
| `walkthrough.secondsToEnd` | Whole seconds from the first frame to `end` (`Continue` appears). The real share sheet shows at 24.0 s; the time the person spends in it adds. A stall makes it longer. New after 1.2 (item F7). Meaning shift, after 1.3.1 (1.3.2): the demo ends at 24 s with no share sheet, so the time a person spends in a share sheet no longer adds. | Exact integer, seconds. |
| `onboarding.screen.<screen>.leftApp` | The app went to the background while a first-run onboarding screen was up. Not counted in a replay or while the paywall is up. New after 1.2 (item K6). | Exact integer, running total. |
| `onboarding.screen.<screen>.returnedTo` | The app came back to the same first-run screen in the same process. New after 1.2 (item K7). | Exact integer, running total. |
| `onboarding.screen.<screen>.leftAppSeconds` | Seconds on the screen at the moment of the background, summed. New after 1.2 (item K8). | Exact integer, seconds, running total. |
| `onboarding.screen.<screen>.secondsAfterReturn` / `onboarding.screen.<screen>.timedAfterReturn` | Seconds from a return to the button that left the screen, and the number of such visits (the divisor). A second clock: `onboarding.screen.<screen>.seconds` keeps its old meaning. New after 1.2 (item K9). | Exact integer, seconds, running total. |
| `onboarding.screen.<screen>.<button>.quick` | A button was tapped less than 2 seconds after the slide into the screen ended (a mis-tap after the swap of the two notification buttons, for example). New after 1.2 (item K10). | Exact integer, running total. |
| `onboarding.resumedAt.<stage>` | A launch continued an unfinished first-run flow, by the stage it restarted at. `onboarding.resumed` stays the total. New after 1.2 (item K11). From 1.3.15 new B has no new stage for "Keep the best": `walkthrough` means that the person came back on "Keep the best". | Exact integer, running total. |
| `onboardingFlowVersion` | Which first-run flow this install had: `2` = the flow started on the new build; `1.5` = the flow was at `notifications` or `subscribe` at the update; `1` = the flow was done earlier. An install that stopped before the photo answer on an older build and comes back on the new build also gets `2`. The report does not count such a returner in flow 2: flow 2 is an install whose first `2` session has `daysSinceInstall` `0` and that has no session on an older version. An install fact (see Install facts below). New after 1.2 (item F3). | One of `2`, `1.5`, `1`. |
| `loadingTaps.<mode>` | A tap on the loading state, by feed. After 1.1, the loading state is hidden behind the onboarding on a first run. | Exact integer, running total. |
| `photoLoadFailedCount` / `videoLoadFailedCount` | A photo or video failed to load. From 1.3.15 a video that failed loads again on its own when a sheet over it closes, or at the end of the onboarding, so one video can add more than 1 to `videoLoadFailedCount`. | Exact integer, running total. |
| `slowDownloadCount` | An iCloud download was slow to arrive. | Exact integer, running total. |
| `settingsOpened` | The Settings screen was opened. | Exact integer, running total. |
| `setting.<name>` | A setting was changed, by name (`name` = `keepsAlbum`, `defaultTab`, `openMuted`, `dailyReminder`, `dailyReminderHour`, `leftHandedControls`). | Exact integer, running total. |
| `settingsLink.<name>` | A link row was tapped in Settings, by which link (`name` = `website`, `contact`, `privacy`, `sourceCode`, `terms`, `feelsMusic`, `guestBets`, `carlyAndTheUniverse`, `tabzTech`, `barkBarkBark`, `instagram`). Caught by one handler for every link on the screen; never the raw URL. | Exact integer, running total. |
| `showWelcomeTapped` | "Show welcome screen" was tapped in Settings. Sent up to 1.1. The button was removed after 1.1, so the app no longer sends this key. Old records keep it. | Exact integer, running total. |
| `showOnboardingAgainTapped` | "Show onboarding again" was tapped in Settings. Meaning shift, after 1.1: it starts a replay of all six onboarding screens. Up to 1.1 it showed the old tour again. | Exact integer, running total. |
| `settingsOpenIOSSettingsTapped` | "Turn on notifications in iOS Settings" was tapped in Settings (shown only after the daily reminder's notification permission is denied). | Exact integer, running total. |
| `settings.language.tapped` | The Language row was tapped in Settings. It opens the app's page in the iOS Settings app, where the person picks the app language. | Exact integer, running total. |
| `settings.rate.tapped` | The "Rate Cloudfull on the App Store" row was tapped in Settings. It opens the App Store's write-review page. New in 1.3.10. | Exact integer, running total. |
| `review.requested.binEmptied` | The app asked iOS for the App Store rating prompt after an Empty Bin that freed 100 MB or more (decimal), once the bin sheet closed. iOS decides whether the prompt shows; the app cannot see the result. Only for a person on a trial or a paid plan, 24 hours or more after install, at most once per app version and 30 days apart. Not a user event. New in 1.3.10. | Exact integer, running total. |
| `review.requested.shrinkFinished` | The same request, after a shrink saved the smaller copy and queued the original. Same rules. Not a user event. New in 1.3.10. | Exact integer, running total. |
| `review.requested.historyEnd` | The same request, after the "That's history" page showed at the end of a feed (Videos or Photos). Same rules. Not a user event. New in 1.3.10. | Exact integer, running total. |
| `tip.tapped.<tier>` | A tip jar button was tapped, by price tier (`tier` = `1`, `10`, `100`). Never the product's actual price or currency. | Exact integer, running total. |
| `tip.outcome.<tier>.<outcome>` | How a tapped tip purchase ended (`outcome` = `success`, `cancelled`, `pending`). | Exact integer, running total. |
| `tip.unavailable.<reason>` | The tip jar had no products to show (`reason` = `loadFailed` when StoreKit's load threw, `empty` when it returned zero products). | Exact integer, running total. |
| `paywall.shown.<source>` | The paywall was raised, by what required it (`source` = `keep`, `unkeep`, `delete`, `share`, `album`, `shrink`, `emptyBin`, `settings`, `onboarding`). `onboarding` is "Subscribe now" on the last onboarding screen (after 1.1). This paywall raise is sent to the ad SDKs like every other paywall raise (the ad paywall event is called for this source too). Meaning shift, after 1.1: `settings` also counts "Subscribe now" on screen 6, while locked, of a replay started from Settings ("Show onboarding again"). After 1.2: `source` also takes `onboardingEnd` (the paywall raised by `Continue`); `onboarding` stops on a new flow. `ads.sent.<network>.paywallShown`, Meta `ViewContent` and fine conversion value 10 now happen for almost every new install. | Exact integer, running total. |
| Binary paywall rule: keys NOT WRITTEN from 1.3.3 | From 1.3.3 a person either sees the paywall (no close button) or does not (owner: "a paywall with an X shouldn't exist"). A rail tap or a Settings row never raises a paywall. These keys keep their old meaning in old data and are simply no longer written: `paywall.shown.<keep\|unkeep\|delete\|share\|album\|shrink\|emptyBin\|settings\|onboarding>`, `paywall.dismissed`, `paywall.dismissed.from.<source>`, `paywall.quickDismiss.from.<source>`, `paywall.reopened`, `paywall.link.close`, `paywall.seconds.dismissed` / `paywall.timedClose.dismissed` (and their `.from.<source>` forms), and `onboardingPaywallResult` = `dismissed`, `dismissedNoPlans`, `dismissedPending`. `paywall.shown.onboardingEnd` is raised only for a person the gate keeps out (HARD) and `paywall.shown.hardGate` / `paywall.shown.hardReplay` are the other two sources. New in 1.3.3. **Exception, the start test (path B only, 1.3.14 build 2):** the price has a close button until the first Empty Bin, so for `start.path` = `B` these are written again with their old meaning: `paywall.quickDismiss.from.<source>`, `paywall.seconds.dismissed` / `paywall.timedClose.dismissed` (and their `.from.<source>` forms), and, for `onboardingEnd`, `onboardingPaywallResult` = `dismissed`, `dismissedNoPlans`, `dismissedPending`. The close with the X is `paywall.timedClose.dismissed.from.<source>`. No code writes `paywall.dismissed`, `paywall.dismissed.from.<source>` or `paywall.reopened` since 1.3.3, on path B too. | Not written on path A and by older installs. |
| Dead keys NOT WRITTEN from 1.3.5 | `postsSeenAfterPaywallDismiss.<mode>` and `daysToFirst.paywallAfterOnboarding` (and `paywall.reopened`, already listed above) depended on a paywall that can be closed or raised from a rail button; since 1.3.3 neither exists, so the code that wrote them was removed in 1.3.5. Old data keeps its meaning and the reports still read it. | Not written. |
| `paywall.shown.onboardingEnd` and the ad `paywallShown` event: meaning from 1.3.3 (2026-12-18) | Same keys, same event: the onboarding-end paywall showed. From 1.3.3 that paywall shows only to a person with no current plan (nearly every new install); a person whose facts never settle (the money-part wait ends after about 10 s) is let in and sees none. No key was renamed or removed. A person who is let in this way has `onboardingPaywallResult` = `failOpen` (new value; first run only). `purchase.lifetime.from.settings` is now the direct Apple purchase sheet from Settings > Buy Lifetime (no paywall screen is involved). New in 1.3.3. | Exact integer, running total (counts); a string (the fact). From 1.3.5 the ad `paywallShown` event (`ads.sent.<network>.paywallShown`, Meta `ViewContent`) goes ONCE PER PERSON for every paywall source: a flag saved on the phone (`store.adPaywallShown.v1`, seeded true without a send at the first 1.3.5 launch for a person who already finished the onboarding, so 1.3.4 users send no extra event) replaces the earlier once-per-launch rule, because the hard paywall comes back at every cold launch and counted the same person again. The `paywall.shown.<source>` keys are unchanged and still count every raise. New in 1.3.5. |
| `paywall.deadEnd.askToBuyPending.from.<source>` and `paywall.upgradePrompt.cancelTapped`: meaning from 1.3.3 (2026-12-18) | `paywall.deadEnd.askToBuyPending.from.<source>` still counts once per visit when the paywall shows the Ask to Buy note, but the note no longer replaces the plan cards: the plan buttons and Restore stay (a declined request sends no event). `paywall.upgradePrompt.cancelTapped` is now also counted from the cancel-monthly alert that Settings > Buy Lifetime shows after a lifetime purchase while the monthly plan still renews (it used to come only from the paywall). No key was renamed or removed. New in 1.3.3. | Exact integer, running total. |
| `paywall.shownInSession` | The most paywall raises seen in one session. After 1.2: one onboarding raise (`onboardingEnd`) is added for each new person, so a first session that later hits a lock reaches 2. | Exact integer, running max for the session. |
| `paywall.dismissed` | The paywall was closed without a purchase. After 1.2: one onboarding close is added for each new person, so the count is no longer mostly rail raises. | Exact integer, running total. |
| `paywall.shown.onboardingEnd` / `purchase.<product>.from.onboardingEnd` | The paywall that `Continue` raises at the end of the onboarding (a new `source` value), and a purchase made on it. After 1.2 every new person who is not unlocked sees it. `paywall.shown.onboarding` and `purchase.<product>.from.onboarding` keep their old meaning (the opt-in "Subscribe now") and stop on a new flow. New after 1.2 (item V4). | Exact integer, running total. |
| `paywall.reopened` | The paywall was raised again after already being dismissed once this session. After 1.1, a paywall closed on the last onboarding screen counts as the first visit, so a rail-tap paywall later in that session counts as reopened. After 1.2: it is still counted only in the same session; `daysToFirst.paywallAfterOnboarding` covers later sessions. | Exact integer, running total. |
| `paywall.dismissed.from.<source>` | The paywall was closed by the close button, by what raised it (`source` = `keep`, `unkeep`, `delete`, `share`, `album`, `shrink`, `emptyBin`, `settings`, `onboarding`, `onboardingEnd`). `paywall.dismissed` stays the total. New after 1.2 (item K12). | Exact integer, running total. |
| `paywall.seconds.<outcome>.from.<source>` / `paywall.timedClose.<outcome>.from.<source>` | Seconds of a timed paywall visit and the number of timed visits behind it, by outcome (as in `paywall.timedClose.<outcome>`) and source. The keys without a source stay the totals. New after 1.2 (item K13). | Exact integer, running total. |
| `paywall.leftApp.from.<source>` / `paywall.returnedTo.from.<source>` | The app went to the background while the paywall was up, and came back to it, by source. The keys without a source stay the totals. New after 1.2 (item K14). | Exact integer, running total. |
| `paywall.quickDismiss.from.<source>` | The close button was tapped under 3 seconds after the paywall showed, on a visit with no leave and return. New after 1.2 (item K15). | Exact integer, running total. |
| `paywall.scrolled.from.<source>` | The paywall scroll view moved. One time for each visit. Shows the plans below the fold. New after 1.2 (item K16). | Exact integer, running total. |
| `paywall.deadEnd.<reason>.from.<source>` | A dead end showed on the paywall (`reason` = `productsFailed`, `paymentsOff`, `askToBuyPending`). One time for each visit and reason. New after 1.2 (item K20). | Exact integer, running total. |
| `paywall.cardUnavailable.<plan>` | One plan card of the paywall showed a failure or an unavailable state (`plan` = `monthly`, `lifetime`). One time for each visit. New after 1.2 (item K21). | Exact integer, running total. |
| `paywall.cardsNotReady` | The paywall showed while the store had no products yet (the fallback cards were used). New after 1.2 (item K22). | Exact integer, running total. |
| `paywall.link.<name>` | A link row on the paywall itself was tapped (`name` = `terms`, `privacy`, `support` (the mail link), `supportPage` (the website support page), `restore`, `close`, `tryAgain` (the "Try again" button on the price-load dead end)). | Exact integer, running total. |
| `paywall.seconds.dismissed` | Seconds a timed paywall visit was on screen, for visits that ended with the close button (a full-screen cover has no swipe). Whole seconds, truncated. Not timed: a visit raised from Settings by someone already unlocked (access `unknown` at launch counts as unlocked), and a close caused by lost photo access. An Ask to Buy child who closes the dead end counts here as dismissed; read it with `purchase.<product>.pending`. After 1.2: one onboarding visit is added for each new person. | Exact integer, seconds, running total. |
| `paywall.seconds.purchased` | Seconds a timed paywall visit was on screen, for visits that ended with a purchase completed on this visit (a verified purchase from Apple's sheet, or an unlock that arrived while that purchase was still in progress). Seconds are never negative. The clock stops when the paywall closes. A paywall shown again while the clock runs keeps the first start. The cancel-monthly prompt is not here: those buyers are already unlocked, so their visit is not timed. | Exact integer, seconds, running total. |
| `paywall.seconds.unlockedElsewhere` | Seconds a timed paywall visit was on screen, for visits that ended because access unlocked without a purchase on this visit (Ask to Buy approval, Family Sharing, offer code, or a late StoreKit refresh). A trial found by Restore Purchases counts under `restored`, not here. | Exact integer, seconds, running total. |
| `paywall.seconds.restored` | Seconds a timed paywall visit was on screen, for visits that ended because Restore Purchases found the unlock (the close after the "Welcome back" alert). | Exact integer, seconds, running total. |
| `paywall.timedClose.<outcome>` | Timed paywall visits that ended, by outcome (`dismissed`, `purchased`, `restored`, `unlockedElsewhere`, `leftApp`, `viaLink`). Each is the count behind the matching `paywall.seconds.*` key, so seconds divided by this count is the average. Counted only when a clock was running. A leave and return splits one visit into two legs, so these count legs; `paywall.returnedTo` counts the returned-to legs. After 1.2: one onboarding visit is added for each new person. | Exact integer, running total. |
| `paywall.leftApp` | The app went to the background (another app, a quit, or a screen lock; iOS cannot tell them apart) while a timed paywall was up, and no paywall link was just tapped. | Exact integer, running total. |
| `paywall.seconds.leftApp` | Seconds on the paywall before such a background, counted in the session that ended. | Exact integer, seconds, running total. |
| `paywall.leftApp.viaLink.<name>` | The app went to the background within 5 seconds of a tap on a paywall link (`name` = `terms`, `privacy`, `support`, `supportPage`). Counted instead of `paywall.leftApp`. | Exact integer, running total. |
| `paywall.seconds.leftApp.viaLink` | Seconds on the paywall before leaving through a link row, counted instead of `paywall.seconds.leftApp`. | Exact integer, seconds, running total. |
| `paywall.returnedTo` | The app came back to a paywall that was still up (after `paywall.leftApp` or a link). A new clock starts and later counts in the seconds of whatever outcome ends it (`dismissed`, `purchased`, `restored`, `unlockedElsewhere`, `leftApp` or `viaLink`). | Exact integer, running total. |
| `paywall.upgradePrompt.cancelTapped` | A tap on "cancel my monthly plan" in the prompt after a lifetime purchase (`manageSubscriptionOpened` also counts this tap). | Exact integer, running total. |
| `paywall.shown.hardGate` / `purchase.<product>.from.hardGate` / `paywall.dismissed.from.hardGate` | New `source` value `hardGate` (new in 1.3.3): the hard paywall that the app raises on its own, over the feed, for a person who is proven to have never paid. It has no close button, so `paywall.dismissed.from.hardGate` stays at 0 (it can count only a system close). The onboarding-end paywall is also a hard one when the same rule holds; it keeps source `onboardingEnd`. All the `.from.<source>` families (seconds, timed close, left app, scrolled, dead ends, `restore.<outcome>.from.<source>`) take `hardGate` too. | Exact integer, running total. |
| `paywall.hard.shown` | A paywall was raised while the hard paywall rule held (source `hardGate` or `onboardingEnd`). The rule: access is locked, this launch read a verified app transaction, and the person never paid (no paid monthly, no lifetime, not legacy, no lapsed paid subscription). A trial that ended with no charge counts as never paid. New in 1.3.3. | Exact integer, running total. |
| `paywall.hard.reason.<reason>` | Why a hard paywall showed (`reason` = `neverPaid`, `trialExpired` (a free trial ended unpaid), `lapsed` (a plan that was paid once has ended: expired, or billing retry without grace), `refunded` (the person's own refund), `familyEnded` (a Family Sharing plan was revoked)). `lapsed`, `refunded` and `familyEnded` are new reason words (1.3.3). Counted with `paywall.hard.shown`. New in 1.3.3. | Exact integer, running total. |
| `paywall.hard.<outcome>` | How a hard paywall visit ended (`outcome` = `trialStarted` (a purchase that began the 7-day free trial; no money moved), `monthlyBought`, `lifetimeBought`, `restored` (Restore Purchases found the unlock), `leftApp` (the app went to the background while it was up)). `trialStarted`, `monthlyBought`, `lifetimeBought` and `restored` count once per visit. `leftApp` can count more than once per visit. Never a price. New in 1.3.3. | Exact integer, running total. |
| `access.hardGate.unknownFailOpen` | The app was due to show the hard paywall (access locked, no paid record) but this launch had no verified app transaction (offline, unverified, or no answer), so the person stayed FULL (the app was open, no paywall). Once per app launch. A person who counts here is not locked out. New in 1.3.3. | Exact integer, running total. |
| `onboarding.trail` words `paywall.hard` and `hardGate.failOpen` | Two new trail words (new in 1.3.3). `paywall.hard` marks a raise of a hard paywall (it follows the `paywall.<source>` word). `hardGate.failOpen` marks the fail-open above. A trial start stays the word `trial` (never `paid`), and a free trial start sends no Meta `Paid` event. | A word inside the `onboarding.trail` string. |
| `onboarding.replay` (count) and trail word `onboarding.replay` | The onboarding started again from the first page for a person who never paid (counted when the restart's end paywall shows, not at the launch), because the hard paywall rule held (live settled facts) or a saved never-paid verdict said so at a cold launch. Once per app launch, never on a return from the background. It ends on the paywall with source `hardReplay`, which uses the live gate (it shows only for a person the gate keeps out). A person with full photo access skips the Allow access screen. Not for a paid, trial, legacy, lifetime or lapsed person, nor when the facts were not settled and no verdict was saved. The restart counts none of the `onboarding.screen.*` keys, never `onboardingReplay.finished`, and none of the `paywall.*.onboardingEnd` or `onboardingPaywallResult` keys; its paywall is `paywall.shown.hardReplay`, `purchase.<product>.from.hardReplay`, `paywall.dismissed.from.hardReplay`, and every other `.from.<source>` family. The trail word is written only while the trail is still open. A saved verdict is cleared by any look that finds a payment. New in 1.3.3. | Exact integer, running total. |
| `purchase.lifetime.fromMonthly` | A lifetime purchase made while a paid monthly plan was live (auto-renew on or off). Read at the start of the purchase. | Exact integer, running total. |
| `purchase.lifetime.fromTrial` | A lifetime purchase made while a monthly free trial was live. | Exact integer, running total. |
| `postsSeenBeforeFirstPaywall` | Posts seen in the feed before the first paywall raise of the session. After 1.1, when the first paywall of the session came from the onboarding, the value counts the post dealt behind the onboarding screens (usually `1`, can be `0` if the deal is not done yet), not posts the person saw. After 1.2: it is `0` for each new person, because the paywall comes at the end of the onboarding. | Exact integer, written once per session, at the first paywall. |
| `postsSeenAfterPaywallDismiss.<mode>` | Posts seen after the paywall was dismissed, for the rest of the session, by feed. After 1.1, this also counts posts after a paywall closed on the last onboarding screen. After 1.2: it counts nearly each post of the first session, because each new person closes the onboarding paywall first. | Exact integer, running total. |
| `purchase.<product>.<outcome>` | How a purchase attempt of an unlock plan ended (`product` = `monthly`, `lifetime`; `outcome` = `started`, `success`, `cancelled`, `pending`, `failed`, `unverified`). Never the product's price, currency, or full id. | Exact integer, running total. |
| `purchase.<product>.<tier>.<outcome>` | The same outcome, split by the product's price tier (`tier` = the last part of the product id, `299` for `com.cloudfull.app.unlock.monthly.299`, `999` for `com.cloudfull.app.unlock.lifetime.999`; later price tests add tiers such as `399`). Written next to `purchase.<product>.<outcome>`, which stays the total. Not written when the tier is unknown. Never the localized price, currency, or amount paid. From 1.3.3 the tier values are `100` and `1000` (the offered plans) as well as `299` and `999` (earlier buyers). New values in 1.3.3. From 1.3.15 the price screen also sells `2999` and `5999`. | Exact integer, running total. |
| `purchase.monthly.trialStart` / `purchase.monthly.<tier>.trialStart` | A free-trial start of the monthly plan: the same moment `purchase.monthly.success` counts, but only for a trial (the introductory offer), never a paid month. Since 1.3.3 `purchase.monthly.success` includes trial starts, which changed what that key means for a report; it keeps that meaning, and this key counts the trial starts alone. A BUYER is not read from this key or from `purchase.<product>.success`: a buyer has `firstPaid.<product>` (a real payment). A trial that is never charged has `purchase.monthly.trialStart` and no `firstPaid.monthly`. The reports count a monthly BUYER from `firstPaid.monthly` only (the Apple Ads buyer table, the "bought monthly" line, the dashboard funnel "Bought"); data from before trials existed (no session on 1.3.3 or later) keeps `purchase.monthly.success` as a payment. A trial start with no charge is shown on its own line ("started a monthly trial, not charged yet", the dashboard "Started a free trial, not charged"): `purchase.monthly.trialStart`, or for 1.3.3 and 1.3.4 data `paywall.hard.trialStarted`, or a monthly success with no `firstPaid.monthly`. The list-price money also reads it so a trial's first charge (a renewal) is not added twice. Lifetime is unchanged. New in 1.3.5. | Exact integer, running total. |
| `purchase.<product>.from.<source>` | A completed in-app purchase, by what raised the paywall it came from (`source` = the locked action `keep`, `unkeep`, `delete`, `share`, `album`, `shrink`, `emptyBin`, or the Settings rows `settings`, or `onboarding` for "Subscribe now" on the last onboarding screen, after 1.1). Meaning shift, after 1.1: `settings` also counts "Subscribe now" on screen 6, while locked, of a replay started from Settings ("Show onboarding again"). Purchases that arrive through Apple outside the app (Ask to Buy approval, another device, an offer code) count in `purchase.<product>.success` but have no source, so the `from.*` sum can be lower. After 1.2: `source` also takes `onboardingEnd`; `onboarding` stops on a new flow; the paywall has the onboarding look for every source. | Exact integer, running total. |
| `purchase.<product>.startFrom.<source>` | The Apple purchase sheet was started for a plan, by what raised the paywall (`source` = `keep`, `unkeep`, `delete`, `share`, `album`, `shrink`, `emptyBin`, `settings`, `onboarding`, `onboardingEnd`). It does not end in `.success` or `.started`, so the old sums do not read it. New after 1.2 (item K17). | Exact integer, running total. |
| `purchase.<product>.cancelFrom.<source>` / `purchase.<product>.pendingFrom.<source>` / `purchase.<product>.unverifiedFrom.<source>` | How the Apple sheet ended with no unlock: the person cancelled, Ask to Buy is pending, or the transaction was not verified, by source. New after 1.2 (item K18). | Exact integer, running total. |
| `restore.<outcome>.from.<source>` | Restore Purchases ended with a paywall up (`outcome` = `restored`, `nothingFound`, `failed`), by source. A cancelled restore is not counted. New after 1.2 (item K19). | Exact integer, running total. |
| `purchaseError.<reason>` | Why a purchase failed, next to each `purchase.<product>.failed` (`reason` = `network`, `notAvailableInStorefront`, `systemError`, `notEntitled`, `unsupported`, `other`). New after 1.2 (item K23). | Exact integer, running total. |
| `purchaseElsewhere.<product>.<owner>` | An unlock reached the app through Apple's listener, not through a purchase made here, by who owns it (`owner` = `thisInstall`, `otherInstall`, `noToken`, `familyShared`). It is kept in a session that is closed. New after 1.2 (item K24). | Exact integer, running total. |
| `firstPaid.<product>` / `firstPaid.<product>.<tier>` | The first real payment of this install (not a free trial, not revoked, bought here), one time for each install (`product` = `monthly`, `lifetime`; `tier` as in `purchase.<product>.<tier>.<outcome>`, with `2999` and `5999` from 1.3.15). The clean payer key: read it instead of `purchase.<product>.success`. New after 1.2 (item K25). | Exact integer, running total. |
| `firstPaid.<product>.from.<source>` | The first payment, by what raised the paywall (`source` = `keep`, `unkeep`, `delete`, `share`, `album`, `shrink`, `emptyBin`, `settings`, `onboarding`, `onboardingEnd`, or `none` when no paywall was up). A free trial's first paid renewal has no paywall up: it credits the paywall where this install started the trial. One time for each install. New after 1.2 (item K26). | Exact integer, running total. |
| `firstPaid.seededAtUpdate` | The first-payment marker was set to `preUpdate` at the first settled start of the new build, because the install had paid before: a current Lifetime or paid Monthly, the early paid-app unlock, or any paid unlock in the App Store purchase history (also a Monthly that has lapsed). These installs never send the `Paid` ad event. One time for each install. New after 1.2 (item K27). | Exact integer, running total. |
| `onboardingPaywallResult` | How the last visit to the onboarding paywall (`onboardingEnd`) ended: `purchased`, `dismissed`, `dismissedNoPlans` (closed at a dead end `productsFailed` or `paymentsOff`), `dismissedPending` (closed after Ask to Buy), `restored`, `unlockedElsewhere`, `lost`, `autoSkipped`. An install fact; the last visit wins. New after 1.2 (item F4). | One of the values listed. |
| `daysToFirst.paywallAfterOnboarding` | Days from install to the first paywall raised by a rail button (`keep`, `unkeep`, `delete`, `share`, `album`, `shrink`, `emptyBin`) after `onboardingPaywallResult` was set. An install fact, written once. New after 1.2 (item F6). | Exact integer. |
| `daysToFirst.paid` | Days from install to the first real payment (the day stored with the first-payment marker). An install fact, written into every session. `daysToFirst.purchase` fires on any listener success and is not this. New after 1.2 (item F5). | Exact integer. |
| `purchase.viaOfferCode` | A purchase was completed by redeeming an App Store offer code. Never the code itself. | Exact integer, running total. |
| `restore.<outcome>` | How a tap on "Restore Purchases" ended (`outcome` = `tapped`, `restored`, `nothingFound`, `failed`). | Exact integer, running total. |
| `manageSubscriptionOpened` | The system "Manage Subscription" sheet was opened. | Exact integer, running total. |
| `renewal.monthly` | A monthly plan renewed: a verified monthly unlock transaction with the reason `renewal`, not revoked, bought by this install (its `appAccountToken` is this install's) and not shared through Family Sharing. Each transaction id is counted one time only, also across launches. A first purchase, a restore, a lifetime purchase and a tip do not count. Never the transaction id, price, or currency. | Exact integer, running total. |
| `renewal.monthly.<tier>` | The same renewal, split by the product's price tier (`tier` = `299`; see `purchase.<product>.<tier>.<outcome>`). Written next to `renewal.monthly`, which stays the total. Not written when the tier is unknown. From 1.3.3 the tier values are `100` and `1000` (the offered plans) as well as `299` and `999` (earlier buyers). New values in 1.3.3. | Exact integer, running total. |
| `renewalOtherInstall.monthly` | The same kind of renewal, seen on an install that did not make the purchase (the buyer's other device: the transaction carries another install's token). Kept apart so one renewal is not counted once for each device of the buyer. After a reinstall (or a phone set up without a backup) the install makes a new token, so the buyer's own renewals count here too. A report adds `renewal.monthly`, `renewalOtherInstall.monthly` and `renewalNoToken.monthly` for a total. | Exact integer, running total. |
| `renewalNoToken.monthly` | The same kind of renewal when the transaction has no `appAccountToken`: a plan bought before the paywall attached the token, or an offer code redeemed in the App Store app. It cannot be tied to one install, so each device of the buyer counts it. | Exact integer, running total. |
| `refund.<product>` | An unlock purchase was refunded or revoked: a verified unlock transaction (`product` = `monthly`, `lifetime`) that has a revocation date, bought by this install (its `appAccountToken` is this install's) and not shared through Family Sharing (ending a share is not a refund). Each transaction id is counted one time only, also across launches. Never the transaction id, price, or currency. | Exact integer, running total. |
| `refund.<product>.<tier>` | The same refund, split by the product's price tier. Written next to `refund.<product>`, which stays the total. Not written when the tier is unknown. | Exact integer, running total. |
| `refundOtherInstall.<product>` | The same kind of refund, seen on an install that did not make the purchase (the transaction carries another install's token). No tier split. After a reinstall the buyer's own refunds count here too. A report adds `refund.<product>`, `refundOtherInstall.<product>` and `refundNoToken.<product>` for a total. | Exact integer, running total. |
| `refundNoToken.<product>` | The same kind of refund when the transaction has no `appAccountToken`. No tier split. | Exact integer, running total. |
| `entitlement` | The access state the app resolved to for this session (`unknown`, `fork`, `debug`, `legacy`, `trial`, `monthly`, `lifetime`, `none`). | One of a fixed set of names. |
| `entitlementTier` | The price tier of the product that gives access now (`299`, `999`; the last part of the product id). Written only while `entitlement` is `trial`, `monthly`, or `lifetime`, and only when the tier is known. Cleared (absent) for `none`, `legacy`, `unknown`, `fork`, and `debug`. Never the localized price or currency. From 1.3.3 the tier values are `100` and `1000` (the offered plans) as well as `299` and `999` (earlier buyers). New values in 1.3.3. New values `2999` and `5999` in 1.3.15. | A number as text, such as `299`. |
| `entitlementAtOpen` | The first access state of the session, written once. A session that starts locked and then buys keeps `none` here while `entitlement` moves on, so the locked-session funnel still counts it. | One of the same fixed set of names. |
| `subscription.ageDays` | Days since the monthly plan was first bought, on a session with an active monthly plan. Apple keeps the first purchase date across a lapse and a resubscribe, so this is days since the first-ever subscription, not unbroken tenure. | Exact integer. |
| `subscription.autoRenew` | Whether the monthly plan will renew (`true`/`false`). `false` with a rising `subscription.ageDays` is a canceller running out the clock. | `true` or `false`. |
| `subscription.inGracePeriod` | Whether the monthly plan is in Apple's billing grace period: the payment failed and the plan still works. Written on a session with an active monthly plan, next to `subscription.autoRenew`. | `true` or `false`. |
| `trial.daysLeft` | Days left in a free trial, written only while `entitlement` is `trial`. | Exact integer. |
| `storefront` | The App Store country code of the account (StoreKit's `Storefront`, three letters such as `USA`). It is read at launch, after the ad gate checks that need no Apple answer, and written into each later session of the same process. A storefront change later in the process does not update it. This is the value the ad region rule reads. The `country` fact is the phone's locale region and is a different value. | Fixed code, e.g. `USA`. |
| `ads.state` | What the ad gate did in this session, for comparing the app's own counts with the ad networks' numbers. | One of `on` (the ad SDKs started), `waiting` (the storefront is not known yet), `offGate` (a production condition failed: not a Release build, a fork, the simulator, a test host, or not a verified production App Store install), `offKeys` (the build has no ad key), `offRegion` (the storefront or the device region is in the EEA, the UK or Switzerland). `offGate` also covers an answer from Apple that did not come yet. Read it together with `ads.gateRead`: `offGate` with `failed` means no answer yet. A later value can replace `offGate` in the same session when the answer arrives late. |
| `ads.sinks` | Which ad SDKs started in this session, in the fixed order Meta, Google, TikTok. | `meta`, `google`, `tiktok` joined with `+` (for example `meta+google+tiktok`), or `none`. |
| `ads.gateRead` | How the ad gate got Apple's AppTransaction in this launch. | `first` (the first read gave it), `late` (the first read failed; a later read or the store code gave it), or `failed` (no answer yet). `first` and `late` say that an answer came, also when the answer keeps the gate closed (TestFlight, an unverified result). The key is absent when the launch stops at the static checks (Debug, the simulator, a fork, a test host). A Debug build with the ad test argument can show `failed` with an open gate. |
| `ads.conversionWriter` | Who writes Apple's conversion value for this install in this session. | One of `meta` (Meta's SDK), `app` (the app itself), `none`. |
| `ads.conversionValue` | The fine conversion value the app itself holds for this install: the highest single step that happened (never a sum). 0 = installed, 10 = the purchase screen was shown (any paywall raise, including the one "Subscribe now" raises on the last onboarding screen), 20 = a monthly purchase was started, 30 = a lifetime purchase was started, 35 = a free trial was started, 40 = the monthly plan was paid for (the first payment after a free trial counts), 50 = the lifetime unlock was bought. Meaning shift, after 1.1: a first-run person who taps "Subscribe now" on the last onboarding screen adds a `paywallShown` and reaches value 10 before any rail tap; up to 1.1 the first paywall could only come from a rail tap or Settings. The numbers have gaps so a later step fits into a free number. Computed from the app's own stored facts, and written once the app or Meta is sending. When `ads.conversionWriter` is `meta`, this is not the value Meta wrote to Apple; read the two facts together. After 1.2: value 10 is reached by almost every new install (the onboarding paywall), so it no longer separates people who hit a lock. | `0`, `10`, `20`, `30`, `35`, `40` or `50`. |
| `ads.sent.<network>.<event>` | One event was handed to an ad SDK (`network` = `meta`, `google`, `tiktok`; `event` = `paywallShown`, `checkoutStarted`, `trialStarted`, `subscribed`, `lifetimePurchased`). Counted at the call to the SDK, so it equals what that SDK was given, not what the network accepted. The paywall raised by "Subscribe now" on the last onboarding screen (`paywall.shown.onboarding`) also calls the SDKs, so it adds a `paywallShown` like any other paywall raise. Meaning shift, after 1.1: a first-run person who taps "Subscribe now" on the last onboarding screen adds a `paywallShown` and reaches value 10 before any rail tap; up to 1.1 the first paywall could only come from a rail tap or Settings. The Google `subscribed` and `lifetimePurchased` events count only when the verified transaction is present. Never the price, currency, or transaction id. After 1.2: `event` also takes `paid` and `tutorialCompleted` (see their own rows). | Exact integer, running total. |
| `ads.purchase.<outcome>` | What the app did with one verified purchase for ad measurement. One outcome is counted for each call, so the sum is not a number of sales. `held` (the App Store country is not known yet) and `heldEarly` (before the launch decision) are intermediate: the purchase counts its final outcome later, and a process that ends while it waits leaves a `held` or a `heldEarly` with no final outcome. A launch whose AppTransaction answer never comes keeps `heldEarly` (or `droppedFull`) as the last outcome. Sum only the final outcomes: `sent`, `droppedFull` (the hold list is full), `droppedAfterWait` (a held purchase was forgotten because the ad SDKs stayed off), `off` (the ad SDKs are off), and one for each rule that stops a send: `notPurchase`, `notFirstPaid` (a monthly renewal that is not the first payment after a free trial this install started), `revoked`, `familyShared`, `upgraded`, `otherInstall`, `stale`, `duplicate`. A purchase that reaches the app twice counts `sent` and then `duplicate`. Never the transaction id, price, or currency. | Exact integer, running total. |
| `ads.sent.<network>.paid` | The `Paid` event was handed to an ad SDK (`network` = `meta`, `google`, `tiktok`). Match Meta's count of `Paid` with this key, not with `ads.paid.accepted`. See Ad events `Paid` and `Complete Tutorial` below. New after 1.2 (item V5). | Exact integer, running total. |
| `ads.sent.<network>.tutorialCompleted` | The `Complete Tutorial` event was handed to an ad SDK. First run only, one time for each install. New after 1.2 (item V6). Meaning shift, 1.3.2: people who tap Skip never send it, and it fires at the end of the demo with no share-sheet close before it. From 1.3.15 a new install (new B) sends it at the first Empty Bin, together with `firstEmptyBin`, because new B has no walk-through. | Exact integer, running total. |
| `ads.sent.<network>.firstItemInBin`, `ads.sent.<network>.firstEmptyBin` | The `FirstItemInBin` or `FirstEmptyBin` ad event was handed to an ad SDK (`network` = `meta`, `google`, `tiktok`). See Ad events `FirstItemInBin` and `FirstEmptyBin` below. New in 1.3.15. | Exact integer, running total. |
| `ads.sent.<network>.libraryOver5k`, `...libraryOver10k`, `...libraryOver25k`, `...libraryOver50k`, `...libraryOver100k` | A library size tier event was handed to an ad SDK (`network` = `meta`, `google`, `tiktok`). Names at the networks: Meta and TikTok `LibraryOver5k` / `LibraryOver10k` / `LibraryOver25k` / `LibraryOver50k` / `LibraryOver100k`; Firebase `library_over_5k` / `library_over_10k` / `library_over_25k` / `library_over_50k` / `library_over_100k`. A tier is met when the photo library has 5,000 / 10,000 / 25,000 / 50,000 / 100,000 items or more, and a library fires every tier it meets. Yes or no only: no count, no value, no currency. Once per tier per install. FULL photo access only (Limited access sends nothing). Same gate as every ad event. New in 1.3.7. | Exact integer, running total. |
| `ads.libraryTier.<tier>.sent` | A library size tier was sent to the ad SDKs (`tier` = `Over5k`, `Over10k`, `Over25k`, `Over50k`, `Over100k`). One count for each tier per install, whatever the number of networks. Equals one `ads.sent.<network>.libraryOver…` count for each network that started. New in 1.3.7. | Exact integer, running total. |
| `ads.planTier.<2TB\|6TB\|12TB>.sent` | The iCloud plan this library needs was sent to the ad SDKs as yes or no. A library that needs a plan sends that tier and every smaller one. Once per tier per install. New in 1.3.15. | Exact integer, running total. |
| `ads.sent.<network>.needs2TBPlan`, `...needs6TBPlan`, `...needs12TBPlan` | That event was handed to an ad SDK (`network` = `meta`, `google`, `tiktok`). Names at the networks: Meta and TikTok `Needs2TBPlan` / `Needs6TBPlan` / `Needs12TBPlan`; Firebase `needs_2tb_plan` / `needs_6tb_plan` / `needs_12tb_plan`. No size, no value, no currency. FULL photo access only, and the same gate as every ad event. New in 1.3.15. | Exact integer, running total. |
| `ads.photosAllowed.sent` | The `PhotosAllowed` ad event was handed to the ad SDKs: the person gave FULL photo library access (Meta and TikTok `PhotosAllowed`, Firebase `photos_allowed`). Once per install, never for Limited or Denied, no value. A person who already had full access before this build sends it once at the first launch that sees it. `ads.sent.<network>.photosAllowed` counts each network. New in 1.3.7. | Exact integer, running total. |
| `ads.paid.<outcome>` | What the app did with an accepted payment for the `Paid` event (`outcome` = `accepted`: it was the first payment and `Paid` was handed to the sinks; `notFirst`: any other accepted payment). New after 1.2 (item K28). | Exact integer, running total. |
| `ads.paid.missed.<outcome>` | The first payment's ad fact was skipped or dropped, so `Paid` can never be sent for this install (`outcome` = `off`, `stale`, `droppedFull`, `droppedAfterWait`, `otherSkip`). New after 1.2 (item K29). | Exact integer, running total. |
| `trial.started` | A free trial of the monthly plan was started by this install and reported to the ad code: a verified monthly transaction whose offer is a free trial, bought here, fresh, not shared through Family Sharing. Counted one time for each original transaction, also across launches. Counted only where the ad code runs (a production App Store build, any region). Never the transaction id, price, or currency. | Exact integer, running total. |
| `trial.converted` | The first payment after a free trial this install started was reported to the ad code (a monthly renewal with no offer, not revoked, not shared, no later than 35 days after its purchase date). Counted one time for each original transaction. Never the transaction id, price, or currency. | Exact integer, running total. |
| `daysToFirst.paywall` / `daysToFirst.purchase` | Days from install to the first paywall raise, and to the first successful purchase, each written once ever. `daysToFirst.paywall` is usually `0` when the first paywall came from the onboarding (after 1.1); a screen 6 that is resumed on a later day gives that day. After 1.2: `daysToFirst.paywall` is `0` for each new person (the onboarding paywall). From 1.3.15 the sentence "`0` for each new person" is not true for new B: the first price comes after the first Empty Bin, or at an open 48 h or more after the first feed, so the value is often above `0`, or missing. | Exact integer, written once per phone. |
| `mainThreadStallsOver250ms` | Main-thread stalls longer than 250ms this session. Written only in DEBUG builds, never in the App Store build. | Exact integer. |
| `install.kind` | Whether this Apple Account had the app before. `new` = first download of this Apple Account. `back` = the account had the app before (deleted and downloaded again, or a second device set up without a copy). Missing = not known (not the App Store, not verified, or no date). Written once per install from the fresh purchase record, as a word only: never the Apple date, the transaction id or a hash of them. An install fact. **Rule: new people of a period = `install.kind` = `new` AND the first day of the install is inside that period.** A person who updates also gets the word, and it describes the original install. **Limits:** a delete and a new download inside 1 hour of the first download shows `new`. A download that takes more than 1 hour, or a phone clock more than 1 hour ahead, can show `back` for a new person. Early buyers are left out of the report line. No CloudKit field is added. | `new` or `back`. |
| `start.path` | The letter of this new install in the start test (`A`: tutorial, then the price with no close button; `B`: price with a close button, tips, then the price with no close button after the first Empty Bin). An install fact. From 1.3.15 `B` has two meanings, told apart by `start.pathSource`: old B (`apple` or `coin`, 1.3.14, as above) and new B (`all`: see New B below). | `A` or `B`. |
| `start.pathSource` | What decided the letter: Apple's number of the download (`apple`), or a coin when that number was not there in time (`coin`). From 1.3.15 `all`: every new install of the official build gets `B` at once. A 1.3.14 install that got no letter (it stopped before Allow access, or was offline) gets `B` with `all` after the update. A saved letter and its word never change. An install fact. | `apple`, `coin` or `all`. |
| `start.firstFilter` | Both paths, new installs: the first feed opened with the Shrinkable filter on (`shrinkable`) or without it (`none`). An install fact. On new B it can be missing, with `walkthrough.videosFound`, for a person who tapped `Continue` on "Keep the best" before the video count and closed the app in that wait. | `shrinkable` or `none`. |
| `start.tip.<swipe\|keep\|share\|shrink\|delete\|filter\|bin\|emptyBin>` | Path B: the person used what the tip pointed at, so the tip went away. `start.tip.swipe` shows alone, first, and also counts a drag to the end page. `start.tip.filter` also counts a person who opened the filter menu at its tip and closed it without a choice (also a tap on the button with no menu seen after 3 s, and a seen menu that ends at the next touch in the app or at an app switch); a change is still visible in the older filter keys. | Exact integer, once per install. |
| `start.cleared.shown` | Path B: the "You cleared" screen showed after the first Empty Bin. | Exact integer, once per install. |
| `start.cleared.closed` | Path B: the person left the "You cleared" screen. | Exact integer, once per install. |
| `paywall.shown.eachOpen`, `purchase.<product>.from.eachOpen` | Path B, before the first Empty Bin: the price with the close button that a person who has not paid sees each time the app opens (a start or a return from the background). The first price stays `onboardingEnd`. From 1.3.15 on new B only after the price behind the first Empty Bin, for at most 48 h; the first price there is `onboardingEnd` or `hardGate`. If the X goes while a price is up, the visit keeps its source. | Exact integer. |
| `paywall.shown.settings`, `purchase.<product>.from.settings` | Written again (they stopped in 1.3.3, see the "Binary paywall rule" row): a person with no plan tapped "Unlock Cloudfull…" in Settings and the price screen with the close button came up. It works at any time, also before the first Empty Bin, and starts no 48 h clock. Counted once per opening, when the screen is on screen. The same `.from.settings` families as every source. `purchase.lifetime.from.settings` also still counts the direct Buy Lifetime sheet. The ad `paywallShown` event stays once per person. New in: next version (not released). | Exact integer, running total. |
| `start.firstFilter.dropped` | The app took its own Shrinkable filter off again because no video matched. | Exact integer, running total. |
| `start.firstFilter.finished` | The app took its own Shrinkable filter off because everything in it was seen, kept or binned. New in: next version (not released). | Exact integer, running total. |
| `onboarding.trail` words `tip.<name>` and `cleared` | Path B trail words: `tip.<name>` goes with `start.tip.<name>`, and `cleared` goes with `start.cleared.shown`. | A word inside the `onboarding.trail` string. |

### New B: the price comes later (1.3.15)

New B (`start.path` = `B` and `start.pathSource` = `all`) has three start
screens, then "Keep the best", then the feed. "Keep the best" comes right after
Allow access, and the feed loads behind it. The app shows no price until the
first Empty Bin. After it comes the tail: You cleared, Notifications, the savings
screens and a price with a close button. That button stays for 48 h from that price,
also at each later open; then the price has none. A person who never empties the
bin gets the price with no close button at the first open 48 h or more after the
first feed. All keys below are new in 1.3.15. They add no CloudKit field.

"Reached the feed" is `onboarding.completed`, never `postsSeen.*`: the feed
behind "Keep the best" can count a post that the person did not see. The report
puts a new B install in the row "Keep the best" when it has
`onboarding.screen.subscribe.shown` and no sign of the feed. It puts it in the
row "answered Notifications, quit before Savings or the price" when
`start.later.stage` is `subscribe` and there is no savings screen and no price
(also a person who already allowed notifications, so that screen was skipped).

| Key | Description | Type / format |
|---|---|---|
| `start.freeTime.over` | New B: an open came 48 h or more after the first feed, and the bin was never emptied. From here the price shows, with no close button. Before it this person saw no price. A person who has a plan by then counts too; `paywall.shown.hardGate` tells them apart. Not a user event. | Exact integer, once per install. |
| `start.afterBin.over` | New B: an open came 48 h or more after the first price behind the bin, so no price has a close button from here. A person who has a plan by then counts too. Not a user event. | Exact integer, once per install. |
| `start.noBin.hardPrice.shown` | The price with no close button was on screen for that reason. Not a user event. | Exact integer, each time. |
| `start.later.started` | The tail began (Notifications due after You cleared). Not a user event. | Exact integer, once per install. |
| `start.later.resumedAt.<notifications\|subscribe>` | A launch continued an unfinished tail, and where. The tail does not write `onboarding.resumed` or `onboarding.resumedAt.*`. Not a user event. `subscribe` = it came back at the money step (after Notifications, before the savings screens or the price). | Exact integer, running total. |
| `start.later.done` | The tail ended in the app: the price of the tail was closed or bought, the person already has a plan, or the store never answered. A person who leaves the app at the price of the tail does NOT get it. Not a user event. | Exact integer, once per install. |
| `start.later.stage` | The furthest step of the tail. It only moves forward. An install fact. `subscribe` = Notifications is answered and the money step started. It has no screen. | `notifications`, `subscribe`, `savings`, `price` or `done`. |
| `onboarding.notifications.timePicked` | "Daily clean up": the person moved the time wheel, so the two buttons came. `onboarding.screen.notifications.shown` minus this is the people who stop at the wheel. Not counted in a replay from Settings. | Exact integer, once per showing. |
| `onboarding.trail` words `later` and `later.<stage>` | `later` goes with `start.later.started`, `later.<stage>` with `start.later.stage` and with a resumed tail. The trail normally stopped before the tail, so they are rare. | A word inside the `onboarding.trail` string. |

From 1.3.15, new installs:

| Old keys | New B |
|---|---|
| `onboarding.screen.howItWorks.*` | Stops: the screen is not shown. |
| `onboarding.screen.walkthrough.*`, `onboarding.walkthrough.*` | Stops: there is no tutorial (as on old B). The video count keys (`walkthrough.videosFound`, `walkthrough.countMs`, `walkthrough.countTimedOut`, `walkthrough.recount*`, `onboarding.autoSkip.walkthrough`) stay. |
| `onboarding.completed`, `onboarding.feedRevealed.*` | Moves to `Continue` on "Keep the best", once. The meaning stays: the first run reached the feed. |
| `onboarding.screen.notifications.*`, `notificationPermission.*`, `onboarding.autoSkip.notifications`, `onboarding.notifications.*` | Moves after the first Empty Bin. |
| `onboarding.screen.subscribe.*` | "Keep the best": moves right after Allow access, before the feed. Not comparable with 1.3.14. |
| `onboarding.autoSkip.subscribe` | Stays after the first Empty Bin: the person already has a plan at the money step, so no price shows. |
| `onboarding.screen.savings.*`, `savings.*`, `paywall.savingsBand.*`, `...afterSavings` | Moves after the first Empty Bin. The library is measured after that Empty Bin. From 1.3.15 the savings path keys take their place (see Savings path). |
| `paywall.shown.onboardingEnd`, `purchase.*.from.onboardingEnd`, `onboardingPaywallResult`, `paywall.hard.*` | Moves to the price of the tail, which has a close button. The source name stays `onboardingEnd`. `paywall.hard.*` does not count at this price for a person who never paid, because it has a close button. |

### Savings path (1.3.15)

The numbers screen becomes a path of a few screens for a library that needs
the 2 TB, 6 TB or 12 TB plan. It shows after "Keep the best" and before the
price, in the first run and in a hard replay. On new B it shows after
Notifications, after the first Empty Bin. Two variants, half each:
`chat` (`savingsPay`, `savingsGoal`, `savingsChat`) and `pile` (`savingsPay`,
`savingsGoal`, `savingsAmount`, `savingsPile`). No key holds a library size,
a money amount or an Apple number. All keys below are new in 1.3.15. None is a
user event, and none adds a CloudKit field.

| Key | Description | Type / format |
|---|---|---|
| `savingsPath.variant` | The variant of this install. Written once, when the first screen shows for the first time. An install fact. | `chat` or `pile`. |
| `savingsPath.plan` | The iCloud plan the last path showed: the plan the library needs. It is not the price sold: a person who saw a lower price before keeps it (the saved word `savings.path.plan.v1`), so a `6TB` or `12TB` path can sell the lower product. Read the price sold, and money, from `purchase.lifetime.<999\|2999\|5999\|1000>.success`. An install fact. | `2TB`, `6TB` or `12TB`. |
| `savingsPath.prices` | The price-table row of that path (as `savings.prices`). An install fact. | A storefront code, `euro` or `default`. |
| `savingsPath.outcome` | What this install met. `shown` replaces a skip; a skip never replaces `shown`. An install fact. | `shown` or `skip.<reason>`. |
| `savingsPath.due` | The price was due from "Keep the best". First run and hard replay. On new B the price is due after Notifications. | Exact integer, running total. |
| `savingsPath.skip.<underFifty\|underTwoTB\|overMax\|noFullAccess\|notReady\|noProduct\|otherCurrency>` | The price was due and the path was skipped: the library is 50 GB or less; it fits a plan below 2 TB; it is above 12 TB; Photos access is not full; the estimate was not ready; the one-time product did not load; the product's currency is not the price table's. | Exact integer, running total. |
| `savingsPath.shown` / `savingsPath.shown.from.<onboardingEnd\|hardReplay>` | The first screen of the path showed. | Exact integer, running total. |
| `savingsPath.priceShown` | The price behind the last screen of the path was on screen, once per visit, with or without room for the band. | Exact integer, running total. |
| `onboarding.screen.<savingsPay\|savingsGoal\|savingsAmount\|savingsChat\|savingsPile>.<shown\|continue\|continue.quick\|seconds\|timed\|leftApp\|leftAppSeconds\|returnedTo\|secondsAfterReturn\|timedAfterReturn\|unlocked>` | The generic screen keys for the screens of the path. First run and tail only, as for every screen. | Exact integer, running total. |
| `paywall.savingsBand.later` / `paywall.savingsBand.later.from.<source>` | The band was on a price screen that the path did not raise in this visit (a person who saw the path once). | Exact integer, running total. |

Tapped buy, bought and money need no new key: `purchase.lifetime.started`,
`purchase.lifetime.success` and `purchase.lifetime.<999|2999|5999|1000>.success`.
The report puts `chat` next to `pile` ("Savings path A/B"). Day 0 there is the
day the install first carried `savingsPath.variant`, and only its own purchases
count.

These keys stop in 1.3.15 and are never used again: `savings.paywallDue`,
`savings.outcome`, `savings.tier`, `savings.prices`, `savings.libraryGB`,
`savings.deleteGB`, `savings.skip.*`, `savings.shown.replay`,
`savings.startSaving.*`, `savings.years.*`, `onboarding.screen.savings.*`,
`paywall.messageSheet*`, `purchase.monthly.*.fromMessageSheet` and
`purchase.monthly.trialStart.afterSavings`. The "Message me" sheet and the
monthly plan on the price screen are gone, so `purchase.monthly.started`,
`.success`, `.cancelled`, `.trialStart` and `trial.started` go quiet for new
people and stay in the app for those who have a plan. Old installs keep
sending the facts they already hold. `savings.estimateMs`,
`savings.estimate.timedOut` and `savings.estimate.fewSamples` go on.
`savings.estimateMs` is not written for a run that began as the early run,
which the ad events or the one-time price of a person with no plan ask for.


### Streak, next plan and bin tip

These keys come with the daily streak, the bar to the next iCloud plan and the bin tip. They add no new field. Library sizes and the estimate stay in memory and are never written to disk or sent; only the `cleared.gbToGo` band is sent.

| Key | Description | Type / format |
|---|---|---|
| `streak.current` | The days in a row the person has opened the app, as of the newest open. An install fact, written into every session record. A person who missed a day starts again at 1. New in: next version (not released). | Exact integer, last value wins. |
| `streak.best` | The longest run of days in a row for this install. An install fact, written into every session record. New in: next version (not released). | Exact integer, last value wins. |
| `streak.brokenCount` | How many times a run of days in a row ended because a day was missed. An install fact, written into every session record. New in: next version (not released). | Exact integer, last value wins. |
| `streak.brokenLength` | Session fact. The length of the run that ended, written in the session where the app opened after a missed day. New in: next version (not released). | Exact integer, days. |
| `streak.daysAway` | Session fact. The whole calendar days between the last open and this open, written in the session where a run ended. New in: next version (not released). | Exact integer, days. |
| `streak.pill.shown` | The small "days in a row" message showed at the top of the feed (a normal day or the first day). Not a user event. New in: next version (not released). | Exact integer, running total. |
| `streak.pill.tapped` | The person tapped the small streak message, and the app opened Settings. The same pill also counts in `streak.pill.shown`, also when the tap came before 0.5 s. New in: next version (not released). | Exact integer, running total. |
| `streak.bigDay.shown.<3\|7\|30\|100>` | The full-screen message for day 3, 7, 30 or 100 showed. Not a user event. New in: next version (not released). | Exact integer, running total. |
| `streak.bigDay.share` | The person tapped Share on a full-screen streak message. New in: next version (not released). | Exact integer, running total. |
| `streak.welcomeBack.shown` | The full-screen "Welcome back" message showed after a missed day. Not a user event. New in: next version (not released). | Exact integer, running total. |
| `streak.broken` | The app opened after a missed day, so the run of days in a row started again at 1. New in: next version (not released). | Exact integer, running total. |
| `binTip.shown` | The bubble under the bin button showed, because the bin held the set size or more. At most once a calendar day. Not a user event. New in: next version (not released). | Exact integer, running total. |
| `binTip.tapped` | The person tapped that bubble. New in: next version (not released). | Exact integer, running total. |
| `binCard.shown` | The progress card at the top of the bin list showed. Not a user event. New in: next version (not released). | Exact integer, running total. |
| `cleared.shown.<plan\|near\|total\|reached>` | The screen after Empty Bin showed, by kind: `plan` = bar to the next iCloud plan, `near` = bar to a near goal of cleared GB, `total` = a small library or no estimate (also: the person closed the screen or left the app before the estimate was ready, or it was not ready after 10 seconds), `reached` = the iCloud plan size was reached (when the estimate comes while the screen is up, this is a full bar and counts as `plan`; the next empty shows `reached`). On path B the first empty also writes the old `start.cleared.*` keys. Not a user event. New in: next version (not released). | Exact integer, running total. |
| `cleared.closed` | The person closed the screen after Empty Bin ("Keep going"). New in: next version (not released). | Exact integer, running total. |
| `cleared.share` | The person tapped Share on the screen after Empty Bin. The shared picture holds only the cleared size, no photos and no library numbers. New in: next version (not released). | Exact integer, running total. |
| `cleared.gbToGo` | Session fact. How far the person is from the next goal, as a band only, never the number: `0-10`, `10-25`, `25-50` or `50+` (GB). The library size is never written to disk. New in: next version (not released). | One of 4 fixed names. |
| `nextPlan.reached.<50GB\|200GB\|2TB\|6TB>` | The person reached that iCloud plan size by emptying the bin. Once per size. New in: next version (not released). | Exact integer, running total. |
| `nextPlan.showMeHow` | The person tapped "Show me how" on the reached screen, which opens the steps page. New in: next version (not released). | Exact integer, running total. |
| `nextPlan.planLink` | The person tapped the iCloud plan link on the reached screen. New in: next version (not released). | Exact integer, running total. |
| `nextPlan.link.<direct\|subscriptions\|steps>` | Which way the plan link opened: `direct` = the iCloud storage page in Settings, `subscriptions` = the App Store subscriptions page, `steps` = the steps page. New in: next version (not released). | Exact integer, running total. |
| `notificationTap.streak` | The streak reminder notification was tapped. It is the existing `notificationTap.<kind>` key with a new kind, `streak`. New in: next version (not released). | Exact integer, running total. |
| `streakReminder.on` / `streakReminder.off` | The Streak reminder switch in Settings was turned on or off. New in: next version (not released). | Exact integer, running total. |
| `setting.streakReminderTime` | The time of the streak reminder was changed in Settings. It is the existing `setting.<name>` key with a new name. New in: next version (not released). | Exact integer, running total. |
| `streakReminderOn` | Session fact. Whether the streak reminder is on. New in: next version (not released). | `1` or `0`. |

### Install facts

Some facts are about the install, not the session: `onboardingFlowVersion`,
`onboardingPaywallResult`, `daysToFirst.paywallAfterOnboarding`,
`daysToFirst.paid`, `install.kind` (`new` or `back`, see its row) and (1.3.12) `savings.outcome` (`shown` or
`skip.<reason>`; `shown` replaces a skip, a skip never replaces `shown`),
`savings.tier` (`200GB`, `2TB`, `6TB` or `12TB`: the iCloud tier that holds the
library), `savings.prices` (the price-table row: a storefront code, `euro` or
`default`), `savings.libraryGB` (whole GB, rounded to 5 or 10 GB steps) and `savings.deleteGB`. From 1.3.15, `savings.libraryGB` is in iCloud GB (binary, 1 GB = 1,073,741,824 bytes) and `savings.deleteGB` is in the GB of file sizes (decimal, 1 GB = 1,000,000,000 bytes), the unit the app counts cleared space in, rounded UP to the next 5. All the `savings.*` facts stop in 1.3.15: the savings path writes `savingsPath.variant`, `savingsPath.plan`, `savingsPath.prices` and `savingsPath.outcome` (see Savings path) and records no size. (1.3.12) `paywall.messageSheet` = `1`: this install saw the "Message me" sheet (written when it first shows; it joins later records such as `firstPaid.monthly` and `purchase.lifetime.success` to "saw the sheet"). No money amount is recorded. The app stores them in a dictionary in `UserDefaults`
(`usage.installFacts`) and writes the whole dictionary into every session
record when the session opens, next to the facts the ad gate sets. A report
reads an install fact from any session of the install, newest first. The
first-payment marker (`usage.firstPayment`) also lives in `UserDefaults`; it
is the transaction id in decimal, or `preUpdate`.

These keys stay on the phone and are never sent: `usage.firstPayment`,
`usage.firstPaymentDay`, `usage.firstPaymentSeedChecked`,
`usage.firstPaymentTrialEnds`, `usage.firstPaymentTrialSources`,
`usage.firstPaymentPending`, `ads.paid.noted`, `ads.tutorialSent`,
`onboarding.flowVersion`, `onboarding.walkthrough.countedSteps`,
`onboarding.walkthrough.startWritten`, `onboarding.walkthrough.endWritten`,
`start.newB.v1`, `start.firstFeedAt.v1`, `start.binPriceAt.v1`,
`start.freeTimeOver.v1`,
`ads.firstItemInBinSent`, `ads.firstEmptyBinSent`, `ads.planTiersSent`,
`ads.planSizeRead`, `savings.path.variant.v1`, `savings.path.plan.v1`,
`savings.price.shown.v1` and `savings.path.seenPlan.v1`.
No CloudKit field is added, so the schema value stays `4`.

### Compare the start paths A and B

`start.path`, `start.pathSource` and `start.firstFilter` are install facts too.
Count installs per `start.path`. Use new App Store installs only. As a check,
count again without `start.pathSource` = `coin`. Compare trials plus purchases
in the first 7 days per 100 installs. On path B, `onboardingPaywallResult` =
`dismissed` is the price closed with its close button. The `paywall.hard.*`
keys are the price after the bin. An install older than the test has no
`start.path` and is not in it. Here `B` is old B (1.3.14, source `apple` or
`coin`).

#### A next to new B

The main comparison from 1.3.15 is A against new B; old B is a small third
column.

- A = letter A, plus new installs of 1.3.4 to 1.3.13 (before the test: no
  letter, first session on day 0). They got the same start as letter A: the
  tutorial, then the price with no close button, at the prices of today. A
  1.3.14 install with no letter is not in A.
- New B = `start.path` = `B` and `start.pathSource` = `all`. An install whose
  first session is below 1.3.15 is mixed and in no column.
- Compare complete installs only (7 days or older), and only their sessions of
  day 0 to 6. Without this new B looks worse only because its people had less
  time.
- A, old B and new B are not random groups. Their dates, ad budgets and ads
  differ. The numbers screen came with 1.3.12. Version 1.3.15 also added the
  daily streak, the next-plan screen and the bin tip, so the comparison cannot
  tell their effect from the effect of the new order. A small number is not
  proof.

### Ad events `FirstItemInBin` and `FirstEmptyBin`

New in 1.3.15, sent for new B only, so that the day of the update shows no false
peak. Each goes one time for each install.

- `FirstItemInBin`: the first item put in the bin. Meta and TikTok get a custom
  event `FirstItemInBin`, Google (Firebase) `first_item_in_bin`.
- `FirstEmptyBin`: the first Empty Bin that deleted something. Meta and TikTok
  `FirstEmptyBin`, Google `first_empty_bin`.
- `Complete Tutorial` goes at the same moment as `FirstEmptyBin` on new B (the
  networks know this standard name). It still goes one time for each install.
- No value, no count, no size and no item type. The same gate as every ad event.
- The conversion value table does not change: none of these events adds a step.

View content (Meta `ViewContent`, Google `view_item`, TikTok `ViewContent`,
conversion value 10) keeps its meaning, "a price was shown". From 1.3.15 it
goes at the price behind the first Empty Bin, at the first open 48 h or more
after the first feed, or when the person opens the price in Settings. Never for
a person who does none of these.

### Ad events `Paid` and `Complete Tutorial`

These two events go to the ad SDKs, outside `Usage`, like the purchase
events above. `Usage` only counts what it handed over (`ads.sent.<network>.paid`,
`ads.sent.<network>.tutorialCompleted`, `ads.paid.<outcome>`,
`ads.paid.missed.<outcome>`).

- `Paid`: one time for each install, at the first real payment (Monthly or
  Lifetime). It is sent right after the paired `Subscribe` or `Purchase` event
  and never for a free trial. Installs that paid before the update never send
  it (`firstPaid.seededAtUpdate`). No value on any network: Meta gets a custom
  event `Paid`, TikTok a custom event `Paid`, and Google (Firebase) a custom
  event `paid`, each with no value and no currency. The paired `Subscribe` or
  `Purchase` (and Google's transaction log) already carries the money, so a
  value on `Paid` would count the sale twice.
- `Complete Tutorial`: one time for each install, first run only, when the
  walk-through ends. Meta gets its standard `completedTutorial` event, Google
  `tutorial_complete`, TikTok its complete-tutorial event. A replay from
  Settings never sends it. Meaning shift, 1.3.2: people who tap Skip never
  send it, and it fires at the end of the demo with no share-sheet close
  before it. From 1.3.15 a new install (new B)
  sends it at the first Empty Bin, because new B has no walk-through.
- The conversion value table does not change: `Paid` always comes with
  `Subscribe` (40) or `Purchase` (50).


## Never sent

This section describes `Usage`, the record this file documents. The ad
networks (Meta, Google, TikTok) receive their own purchase events from
`AdEvents.swift`, outside `Usage`. Those events include the price and the
currency of an unlock purchase. The ad SDKs do not start on EEA, UK or Switzerland
storefronts or device regions.

The usage record does not read or send any of the following. This is
verified against the code, not assumed:

- Photos or videos themselves.
- Filenames.
- Asset IDs.
- A photo's or video's date.
- A photo's or video's location.
- Album names.
- Anything the user types.
- A tip jar product's price or currency. Only its fixed tier (`1`, `10`, or `100`) is sent.
- The destination URL of a tapped link. Only the fixed name of the link row is sent.
- A purchase's localized price, currency, amount paid, full product id, transaction id, or offer code. Only the plan (`monthly`/`lifetime`), its price tier (`299`, `999`, `2999`, `5999`; the last part of the product id), and the outcome are sent.

The only identifiers Cloudfull sends about media are exact pixel dimensions
(such as `1920x1080`) and, for a deleted video, its duration in
milliseconds — never which item, never its name, date, or place.

## Place-name captions are separate, and are not analytics

When a photo carries a location, Cloudfull looks up a short place name (for
example, "Encino, CA") to show under it. This is a separate, on-demand call
to Apple's Maps service, made only for the photo the user is currently
looking at. It sends that photo's own embedded coordinate to Apple. It is
not part of the usage analytics described above, it is not sent to
Cloudfull's own database, and it does not use the phone's current location.

## For maintainers

### The CloudKit schema

- Container: `iCloud.com.cloudfull.app`, public database.
- Record type: `UsageSession`, one record for each session.
- Fields: `installId`, `startedAt`, `endedAt`, `coldStart`, `schema`, `app`, `ios`, `device`, `libraryCount`, `sessionSeconds`, `daysSinceInstall`, `country`, `photoPermissionAtStart`, `endReason`, `counts`, `facts`.
- `counts` and `facts` are JSON text. Do not index them. An index on a large text field wastes the container's index limit.
- Schema value `4` marks a record that carries phone-shape and pose data. It added no new CloudKit field, so it needed no Production schema deploy.
- The onboarding keys (`onboarding.screen.*`, `onboarding.autoSkip.*`, `onboarding.feedRevealed.*`, `onboarding.resumed`, `onboardingReplay.finished`) live inside the `counts` JSON. They added no CloudKit field, so the schema value stays `4` and no Production schema deploy is needed. The report finds the new flow by these keys only (the prefixes `onboarding.screen.`, `onboarding.autoSkip.`, and `onboarding.resumed`), not by the `app` version field.
- Security roles, in both environments:
  - `GRANT CREATE TO "_icloud"`: a signed-in iCloud user can create a record.
  - `GRANT WRITE TO "_creator"`: only the creator can change it.
  - No grant to `_world`. No grant on `Users`.

### Deploy the schema to Production before a release

The environment follows the build configuration. `Cloudfull.entitlements` sets `com.apple.developer.icloud-container-environment` to `$(CLOUDKIT_ENVIRONMENT)`: Debug uses Development, Release uses Production.

Development creates new fields automatically on the first save. Production does not. An App Store or TestFlight build cannot save a record with a field that Production does not have.

When you add a field:

1. Run a Debug build once, so that Development gets the new field.
2. Deploy the schema to Production **before** you ship the release. In the CloudKit Console, select the container, then **Deploy Schema Changes**.
3. Check the result. Export both schemas and compare them:

   ```
   xcrun cktool export-schema --team-id <TEAM_ID> --container-id iCloud.com.cloudfull.app --environment development --output-file dev.ckdb
   xcrun cktool export-schema --team-id <TEAM_ID> --container-id iCloud.com.cloudfull.app --environment production --output-file prod.ckdb
   diff dev.ckdb prod.ckdb
   ```

   `cktool` schema commands need a management token (`xcrun cktool save-token`, type `m`). Record queries need a user token (type `u`).

### Rules for new fields

- Do not add anything more identifying. The install ID, country, device, language, and hour together can already narrow a record to a small group of people.
- Add new names. Do not rename or reuse old names. After a Production deploy, a renamed field leaves the old records under the old name, and `scripts/usage_report.py` reads fields by name.
- Update this document and the privacy page when you add a field.

### Look at the raw records

1. Open [the CloudKit Console](https://icloud.developer.apple.com/dashboard).
2. Select the container `iCloud.com.cloudfull.app`, then **Data**.
3. Select database **Public** and environment **Development** or **Production**.
4. Select record type **UsageSession**, then **Query Records**.

For totals, use `scripts/usage_report.py`. It needs `CLOUDFULL_TEAM_ID` set to your Apple Developer Team ID.

The "Onboarding change" block at the end of the report compares the old onboarding (flow 1) with the new one (flow 2). Flow 1 began with version 1.2 on 2026-12-07, so run the report with `--since 2026-12` in every later month (`--env production --channel appStore --since 2026-12 --month YYYY-MM`). The block prints a warning when the pull starts after that day. With `--channel`, the block leaves out an install that has a session on another known channel (a tester), as the dashboard panel does, and prints the count. A session with channel `unknown` (the app could not read StoreKit) does not make an install a tester. Each flow line shows the first and last install day of the flow. The money line counts list-price money in the first 30 days per 100 installs, over installs 30+ days old only: Lifetime at its tier's list price (1000, 999, 2999, 5999) one time, Monthly at its tier's list price one time plus each `renewal.monthly.<tier>`, each only in a session with `daysSinceInstall` 0 to 30. Flow 2 reads `firstPaid.<product>`, so it counts the first plan paid only: a buyer of Monthly then Lifetime counts the Monthly (and its renewals), not the Lifetime. Flow 1 counts each plan bought in a 1.2 session.

After you run the report, update the [usage dashboard](https://claude.ai/artifact/TME9cPtKC82fhePavDVhTJ) with the new numbers. The dashboard is a private page; only the maintainer can open it. The script prints this reminder at the end of each report. Set `CLOUDFULL_DASHBOARD_URL` to use a different page.

## More information

For the full privacy statement, see
[cloudfull.app/privacy](https://cloudfull.app/privacy/).
