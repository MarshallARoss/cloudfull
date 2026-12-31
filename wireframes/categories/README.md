# Categories

## What it does
Adds "Categories" to the filter menu, for additional features built on on-device Vision.
Photos gives an app media types and a few smart albums, with no computing by us.
It gives no scene, pet, people, trip or search labels: none found in the iOS 27.1 SDK headers checked.
Those we compute on the iPhone, one time per item.
**Privacy rule:** all work stays on the phone. No pixel, label or count leaves it.

## Screens
![](overview.png)
- **1, filter menu** (scrolled to the end): a new "Categories" row below Type.
- **2, category list:** "From Photos" and "Found on this iPhone"; "–" stands for a count.
- **3, feed:** one category chosen; the chip clears it.

## How it fits in today's code
| Category | Source (exact API) | Effort |
|---|---|---|
| Selfies, bursts, long exposure, RAW, favorites | Free: [`PHAssetCollectionSubtype`](https://developer.apple.com/documentation/photos/phassetcollectionsubtype) smart albums | S |
| Screenshots, Live, portrait, panorama, screen recording, slo-mo | Free: `PHAsset.mediaSubtypes`, mostly filtered already | S |
| Animated, spatial | Free: `playbackStyle`, `mediaSubtypes` | S |
| Food, beach, documents, receipts | Vision [`ClassifyImageRequest`](https://developer.apple.com/documentation/vision/classifying-images-for-categorization-and-search) | M |
| Dogs, cats | Vision `RecognizeAnimalsRequest` | M |
| People (face count, no names) | Vision `DetectFaceRectanglesRequest` | M |
| Better documents (optional) | `DetectDocumentSegmentationRequest`, `RecognizeDocumentsRequest` (iOS 26), [`isUtility`](https://developer.apple.com/documentation/vision/imageaestheticsscoresobservation/isutility) | M |
| Trips | No API found. Would need our own date and place grouping | L |

- Also checked: [`CSSearchQuery`](https://developer.apple.com/documentation/corespotlight/cssearchquery) searches only our app's index. The [Photos search intent](https://developer.apple.com/documentation/appintents/appschema/photosintent/search) has our app do the searching.
- The [system photo picker](https://developer.apple.com/documentation/photokit/delivering-an-enhanced-privacy-experience-in-your-photos-app) has search, but the person picks items by hand.
- New in iOS 27: [`PHAsset.extendedMetadata`](https://developer.apple.com/documentation/photos/phassetextendedmetadata) has `keywords` and `caption`; Apple does not say Photos' own labels are in them. An app can also add keywords (`addKeyword`). We do not: they could leave the phone through iCloud Photos.
- New in iOS 27: [`MediaIntelligence`](https://developer.apple.com/documentation/mediaintelligence) groups faces by person (`FaceGroupAnalyzer`) and picks one frame that represents a video (`KeyFrameAnalysisRequest`). Both need a file URL; neither gives category labels.
- Menus: `Cloudfull/Feed/FilterMenuView.swift:47`, `Cloudfull/Photos/PhotoFilterMenuView.swift:43`.
- Video filter: `Cloudfull/Deck/DeckViewModel.swift:665` builds the excluded ids; a category adds to that set.
- Photo filter: a [`PHFetchOptions`](https://developer.apple.com/documentation/photos/phfetchoptions) predicate (`Cloudfull/Photos/PhotoFilterOptions.swift:75`) has no key for our labels, but it allows `localIdentifier`. So a list of ids can go in; test it with a long list. Smart albums need their own pool in `Cloudfull/Photos/PhotoLibraryIndex.swift:101`.
- Storage: the current store can sync to iCloud (`Cloudfull/Storage/CloudfullModelContainer.swift:65`). Results need their own local-only store.

**Compute one time:** key = `localIdentifier` + request revision + `adjustmentTimestamp`. Keep labels with confidence.
Compute again only after an edit or a revision change. Drop rows for deleted items (`PHPersistentChange`).
Use a local image only (`isNetworkAccessAllowed = false`); if there is none, mark "not yet" and retry later.
Run in an actor, off the main thread. [`BGProcessingTask`](https://developer.apple.com/documentation/backgroundtasks/bgprocessingtask) runs only when the device is idle, ends when the person uses it, and needs the `processing` background mode.
Not confirmed: which Vision compute devices work in the background.

**Labels:** `supportedIdentifiers` listed 1303 for revision 2 on macOS 27.0.1 (not checked on iPhone), with `document`, `receipt`, `beach`, `food`.

**Measure before building:** a debug-only pass over a few hundred items on a real iPhone.
Record load time and request time per item, peak memory, `thermalState` and battery change, in front and in background.

## Build steps
1. Run the measure pass. Spot-check labels by eye and pick confidence thresholds.
2. Add "Categories" with "From Photos" only.
3. Add the local-only result store and the scanner.
4. Add "Found on this iPhone", with analytics that carry no category names or counts.

## Open questions
1. Videos: how many frames? Recommended: the poster frame first. On iOS 27, compare it with `KeyFrameAnalysisRequest`.
2. One category at a time? Recommended: yes.
3. When to scan? Recommended: while the app is open, plus background time on power.
4. Rely on iOS 27 `keywords`? Recommended: no; test on a phone first.
5. Show every row on both tabs? Recommended: only rows that fit the tab.
