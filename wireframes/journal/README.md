# Journal (sketch only)

## What it does
A new menu row, "Journal", lists keeps (videos and photos kept with Keep) by day, newest first.
Open one and write a few lines under it. The words live in the app. On iOS 27+ they can also be
saved as the item's caption (to be tested). Later journal features are not decided.

## Screens
![](overview.png)

1. Menu: a new section under the top card, "Journal" then "EBW".
2. Journal: keeps by day; a white badge marks an item that has words.
3. One keep: the media, a place for written lines, Done.

## How it fits in today's code
- A keep is a SwiftData row, `LikedEntry` (`assetKey`, `likedAt`, `cloudKey`): `Cloudfull/Storage/Models.swift:106`.
- Videos write it at `Cloudfull/Deck/DeckViewModel.swift:1064`; photos at `Cloudfull/Photos/PhotoDeck.swift:1328`. One table for both.
- No media type or words are stored. Fetch the `PHAsset` for type, date and length (`Cloudfull/Library/PhotoLibraryService.swift:430`).
- Rotated ids resolve with `currentLocalIdentifier` (`Cloudfull/Storage/AssetKeyResolver.swift:188`). Unkeep deletes the row.
- The "Cloudfull keeps" album is optional (`Cloudfull/Photos/KeepsAlbum.swift:38`), so list from `LikedEntry`, not the album.
- The store is local-only unless an Info.plist key is set (`Cloudfull/Storage/CloudfullModelContainer.swift:38`). The key was not found in the project.
- Menu: add a section between `Cloudfull/Settings/SettingsView.swift:154` and `:155`, inside the `NavigationStack` (`:148`).
- The app already asks for read-write access (`Cloudfull/Library/PhotoLibraryService.swift:181`). Target is iOS 26.0.

## Can the words go inside the photo or video?
| Way | Good | Bad |
|---|---|---|
| Caption: `PHAssetChangeRequest.caption` | One property, no render step; Apple calls it an "asset description" | iOS 27+; not proven to be in the file |
| Content edit: `PHContentEditingOutput` + `PHAdjustmentData` | Original can be reverted to; adjustment data can hold the words | Renders a new copy (more storage); Apple documents a permission alert; can flatten other apps' edits |
| Metadata in the edit (ImageIO IPTC/XMP; `AVMetadataItem`, passthrough export) | Words are in the rendered file | Not confirmed that Photos keeps or shows them; Live Photo needs `PHLivePhotoEditingContext` |
| New asset: `PHAssetCreationRequest` | Full control of the file | A duplicate with a new id; removing the old one is a delete; Live Photo pair must be rebuilt |
| App store only | Any iOS, no prompts, no media touched | Words do not show in Photos |

**Recommendation:** save the words in the app, and on iOS 27+ also set the caption. Never rewrite the media.
Read `extendedMetadata.caption` first, and do not overwrite a caption the person already wrote.

Sources (iOS 27.1 SDK headers in Photos.framework):
- [caption](https://developer.apple.com/documentation/photos/phassetchangerequest/caption), `PHAssetExtendedMetadata.h`. No title property found in these headers.
- [Content editing](https://developer.apple.com/documentation/photos/phcontenteditingoutput): says each `performChanges` call prompts for permission to edit.
- [canHandleAdjustmentData](https://developer.apple.com/documentation/photos/phcontenteditinginputrequestoptions/canhandleadjustmentdata): unknown edits arrive already rendered.
- Resource kinds (original, full-size render, adjustment data): `PhotosTypes.h`.

Not confirmed: that this is the caption the Photos app shows; that it syncs through iCloud Photos in a personal library; that it travels with a shared or
exported file; whether setting only a caption shows an alert. Test all four on two devices.
[Journaling Suggestions](https://developer.apple.com/documentation/journalingsuggestions) is a picker of personal events
(photos, places, songs); it needs an entitlement. It gives ideas to write about; it does not store words in media.

## Build steps
1. Spike on two iOS 27 devices: set a caption on a photo, video and Live Photo; check Photos, alert, sync, share.
2. Add a `JournalEntry` model (asset key, cloud key, text) to the schema, separate from `LikedEntry` so unkeep keeps the words.
3. Add the menu row and the by-day list of keeps.
4. Add the item screen with the text field.
5. Add the iOS 27 caption write behind `#available`.

## Open questions
1. Group by the day taken or the day kept? Recommend: day taken (a journal of when it happened).
2. Unkeep an item that has words? Recommend: hide it, keep the words, bring them back on a new keep.
3. Caption already there? Recommend: show it as the starting text; write only on Done.
4. Words on iOS 26? Recommend: app only, no caption.
