"""Builds the storage guides, the guides list and guide.css into docs/.

Usage: python3 scripts/build_guides.py

Every guide comes from one template, so the pages match. To change a word,
change it in GUIDES below and run the script again. The FAQ data in each page
head is made from the same strings as the visible text, so the two never differ.

docs/iphone-storage-full/ is written by hand. This script links to it and never
changes it.
"""
import html
import json
import os
import sys

SITE = "https://cloudfull.app"
PUBLISHED = "2026-12-23"  # default; a guide can set its own "published"
MODIFIED = "2026-12-25"
UPDATED_TEXT = "Updated December 25, 2026"
STORE = "https://apps.apple.com/app/apple-store/id6816547769?pt=120504839&ct={ct}&mt=8"

A = {  # Apple source pages, by short key
    "storage": ("Manage your iCloud storage", "https://support.apple.com/en-us/108922"),
    "icloudphotos": ("Set up and use iCloud Photos", "https://support.apple.com/en-us/108782"),
    "delete": ("Delete photos on your iPhone", "https://support.apple.com/en-us/104967"),
    "turnoff": ("How to turn off iCloud Photos", "https://support.apple.com/en-us/102179"),
    "downgrade": ("Downgrade or cancel your iCloud+ plan", "https://support.apple.com/en-us/108318"),
    "download": ("Download iCloud photos and videos", "https://support.apple.com/en-us/111762"),
    "sort": ("Sort and filter the photo library", "https://support.apple.com/guide/iphone/sort-and-filter-the-photo-library-iph2e66e2f2c/ios"),
    "info": ("See photo and video information", "https://support.apple.com/guide/iphone/see-photo-and-video-information-iph0edb9c18f/ios"),
    "phonestorage": ("Check the storage on your iPhone", "https://support.apple.com/en-us/108429"),
    "quickstart": ("Use Quick Start to transfer data", "https://support.apple.com/en-us/102659"),
    "temporary": ("Get temporary iCloud storage", "https://support.apple.com/en-us/104980"),
    "albumlimits": ("Shared Albums limits", "https://support.apple.com/en-us/148868"),
    "sharedalbums": ("How to use Shared Albums in Photos", "https://support.apple.com/en-us/108314"),
    "upgradealbums": ("Upgrade your shared albums", "https://support.apple.com/en-us/108916"),
    "screenshot": ("Take a screenshot on iPhone", "https://support.apple.com/guide/iphone/take-a-screenshot-iphc872c0115/ios"),
    "screenrec": ("Take a screen recording on iPhone", "https://support.apple.com/guide/iphone/take-a-screen-recording-iph52f6e1987/ios"),
    "deleteguide": ("Delete or hide photos and videos on iPhone", "https://support.apple.com/guide/iphone/delete-or-hide-photos-and-videos-iphb4defbde9/ios"),
    # Snapchat Support pages and extra Apple pages (snapchat-memories-january-2027)
    "snapstorage": ("How do I manage my Memories storage?", "https://help.snapchat.com/hc/en-us/articles/41291271694228-How-do-I-manage-my-Memories-storage"),
    "snapdownload": ("How do I download a Snap from Memories?", "https://help.snapchat.com/hc/en-us/articles/7047492542484-How-do-I-download-a-Snap-from-Memories"),
    "snapdata": ("How do I download my data from Snapchat?", "https://help.snapchat.com/hc/en-us/articles/7012305371156-How-do-I-download-my-data-from-Snapchat"),
    "zipfiles": ("Create or open ZIP files on your iPhone, iPad, or Apple Vision Pro", "https://support.apple.com/en-us/102532"),
    "photosimport": ("Import from storage devices and DVDs in Photos on Mac", "https://support.apple.com/guide/photos/import-from-storage-devices-phtae4e05c67/mac"),
}

OVER_LIMIT = (
    "If iCloud is over its limit, be careful.",
    "Photos and videos you delete are removed at once, and you can't get them back from Recently Deleted.",
)

GUIDES = [
    {
        "slug": "icloud-full-after-deleting-photos",
        "ct": "cfwas-g1",
        "link": "iCloud still full after deleting photos",
        "title": "iCloud Still Full After Deleting Photos? What to Check",
        "desc": "Deleted photos but iCloud storage is still full? Recently Deleted is not the cause. See what really uses the space and how to clear it on your iPhone.",
        "h1": "iCloud storage still full after deleting photos?",
        "lead": "If your iCloud storage is still full after you deleted photos, check what else uses the space. Backups, Messages, Mail and iCloud Drive all share it. Recently Deleted is not the cause: Apple says items in it don't count toward your iCloud storage.",
        "steps": [
            ("See what uses the space.", "Open Settings > your name > iCloud > Storage (or Manage Account Storage). Start with the biggest item."),
            ("Check iCloud Photos.", "Open Settings > your name > iCloud > Photos, then look at Sync this iPhone. If it is off, your photos are in your iCloud Backup instead, so check the size of that backup."),
            ("Delete old backups.", "On the Storage screen, tap Backups and delete backups of phones you no longer use. This also turns off iCloud Backup for that device."),
            ("Trim Messages and Mail.", "With Messages in iCloud on, texts and attachments use iCloud storage. So do emails in iCloud Mail."),
            (OVER_LIMIT[0], OVER_LIMIT[1] + " Save what you want to keep first."),
            ("Photos still the biggest item? Sort it with Cloudfull.", "Swipe through your photos and videos, keep or bin each one, and shrink large videos."),
        ],
        "faq": [
            ("Do I need to empty Recently Deleted to free up iCloud storage?", "No. Apple says items in Recently Deleted don't count toward your iCloud storage. If you empty it, you can't get those items back."),
            ("I deleted photos. Why are they still in iCloud?", "Syncing takes time. Apple says how long your photos and videos take to update across your devices depends on your internet speed. If iCloud Photos is off, your photos are in your iCloud Backup instead."),
            ("Why does my iPhone say storage is full when iCloud has space?", "iPhone storage and iCloud storage are separate. Check the phone in Settings > General > iPhone Storage. Buying more iCloud storage does not make your phone bigger."),
            ("How much iCloud storage is free?", "Apple gives you 5 GB for free. Backups, iCloud Photos, iCloud Drive and more all share it."),
        ],
        "sources": ["storage", "icloudphotos"],
    },
    {
        "slug": "delete-photos-iphone-icloud",
        "ct": "cfwas-g2",
        "link": "Does deleting from iPhone delete from iCloud?",
        "title": "Does Deleting Photos From iPhone Delete Them From iCloud?",
        "desc": "Yes, if iCloud Photos is on, deleting a photo on your iPhone deletes it from iCloud too. How to free iPhone space and keep your photos in iCloud.",
        "h1": "Does deleting photos from iPhone delete them from iCloud?",
        "lead": "Yes, if iCloud Photos is on. A photo or video you delete on your iPhone is also deleted from iCloud and from your other devices. To free space on the phone and keep everything in iCloud, turn on Optimize Storage instead of deleting.",
        "steps": [
            ("Check if iCloud Photos is on.", "Open Settings > your name > iCloud > Photos. If Sync this iPhone is on, your deletes go everywhere."),
            ("Free phone space without deleting.", "On the same screen, tap iPhone Storage and choose Optimize Storage. On iOS 26 or earlier, just choose Optimize Storage. Your iPhone keeps smaller versions and iCloud keeps the originals."),
            ("Deleted one by mistake? Recover it.", "In Photos, open Collections > Recently Deleted (under Utilities) > View Album. Select the photo, tap the More button, then Recover. You have 30 days."),
            OVER_LIMIT,
            ("Deleting for good? Choose with Cloudfull.", "It shows your photos and videos one at a time and holds your deletes in a Bin, so you can check them again."),
        ],
        "faq": [
            ("How do I delete photos from my iPhone but not iCloud?", "With iCloud Photos on, you can't. A delete on the iPhone is a delete in iCloud. To save phone space, turn on Optimize Storage instead. If you turn off iCloud Photos on the iPhone, deletions on it no longer sync to your other devices."),
            ("If I delete a photo from iCloud, is it deleted from my iPhone?", "Yes, when iCloud Photos is on. A delete on one device is a delete on every device signed in to the same Apple Account."),
            ("Does iCloud Backup keep a second copy of my iCloud Photos?", "No. Apple says photos in iCloud Photos are not duplicated in your iCloud Backup, so keep your own backup copies."),
            ("What happens when someone deletes a photo from a Shared Library?", "If someone else deletes a photo from the Shared Library, it disappears for you as well. Only the person who added it can permanently delete or recover it."),
        ],
        "sources": ["delete", "icloudphotos", "turnoff", "storage"],
    },
    {
        "slug": "stop-paying-for-icloud",
        "ct": "cfwas-g3",
        "link": "Stop paying for iCloud storage",
        "title": "How to Stop Paying for iCloud Storage Without Losing Photos",
        "desc": "Downgrade or cancel iCloud+ safely: save your originals, get under your new limit, then change the plan in Settings. Apple's steps and the traps to avoid.",
        "h1": "How to stop paying for iCloud storage without losing photos",
        "lead": "Save your originals, get your iCloud under your new plan's limit, then downgrade or cancel iCloud+ in Settings. The change starts when your current billing period ends.",
        "steps": [
            ("Check what you use.", "Open Settings > your name > iCloud > Storage (or Manage Account Storage). If you cancel, everything has to fit in the free 5 GB."),
            ("Save your originals.", "In Photos, tap Select, pick your photos and videos, then tap Share > Export Unmodified Originals. In Files, save them to a connected USB drive, not iCloud Drive."),
            (OVER_LIMIT[0], OVER_LIMIT[1] + " Save first, delete second."),
            ("Make your iCloud smaller.", "Delete the photos and videos you don't want, and remove old device backups. Don't just turn off iCloud Photos: with iCloud Backup on, your photos are backed up there instead and still fill your storage."),
            ("Sort faster with Cloudfull.", "Swipe through your library, keep or bin each item, and shrink large videos to 1080p."),
            ("Change the plan.", "On iOS 18.4 or later, open Settings > your name > Subscriptions > iCloud+ (under Active). Tap See All Plans to downgrade, or Cancel Subscription to cancel."),
        ],
        "faq": [
            ("What happens to my photos if I stop paying for iCloud?", "The change starts when your billing period ends. If you then use more than your plan holds, iCloud stops syncing and iCloud backups stop until you free space or upgrade. Save your originals first."),
            ("Can I keep my photos only on my iPhone?", "Yes, if the originals fit on the phone. Turn off iCloud Photos on the iPhone and choose to keep a copy of your photos on it. The copies in iCloud still use storage. To remove them, open Settings > your name > iCloud > Storage > iCloud Photos and tap Turn Off and Delete Photos. Apple deletes them 30 days later."),
            ("How do I downgrade iCloud storage on an older iPhone?", "On iOS 18 to 18.3, open Settings > your name > iCloud > Manage Plan > Downgrade Options. On iOS 17 or earlier, open Settings > your name > iCloud > Manage Account Storage > Downgrade Options."),
            ("Is there a free way to get more than 5 GB of iCloud storage?", "The free plan is 5 GB. For a move to a new iPhone, Apple also offers temporary extra iCloud storage for the backup."),
        ],
        "sources": ["downgrade", "download", "storage", "icloudphotos"],
    },
    {
        "slug": "delete-large-videos-iphone",
        "ct": "cfwas-g4",
        "link": "Find and delete large videos on iPhone",
        "title": "How to Find and Delete Large Videos on iPhone | Cloudfull",
        "desc": "Photos on iPhone can't sort videos by size. Here is how to find the big ones, check each file size, and delete them to free up storage.",
        "h1": "How to find and delete large videos on iPhone",
        "lead": "The Photos app on iPhone sorts by date, not by file size. So filter your library to videos, open the long ones, and swipe up on each to see its size. Delete what you don't want, then empty Recently Deleted to get the space back now.",
        "steps": [
            ("Show only videos.", "Open Photos, tap the sort and filter button, and use the Media Types filter to show videos."),
            ("Check the real size.", "Tap a video, then swipe up. The file size is in the details."),
            OVER_LIMIT,
            ("Delete the big ones.", "Tap Select, pick the videos, and tap the Trash button. With iCloud Photos on, they are deleted from iCloud and your other devices too."),
            ("Empty Recently Deleted.", "In Photos, open Collections > Recently Deleted (under Utilities) > View Album. Tap Select, pick the videos, tap the More button, then Delete. This can't be undone."),
            ("Lots of videos? Use Cloudfull.", "Its “Big\u00a0(over\u00a0100\u00a0MB)” filter plays those videos as a swipeable feed. Bin each one, or shrink it to 1080p."),
        ],
        "faq": [
            ("Can I sort videos by size in the iPhone Photos app?", "No. Apple lists two ways to sort the library: by date added and by date captured. To see a video's size, open it and swipe up."),
            ("I deleted videos and my iPhone storage is still full. Why?", "Check Recently Deleted. Deleted items stay there for 30 days unless you delete them from that album."),
            ("Can I make a video smaller without deleting it?", "Yes, with Cloudfull. It saves a smaller 1080p copy, then moves the original to its Bin. You lose the higher resolution, so keep a copy elsewhere if the original matters."),
            ("Where do I see how much space Photos uses on my iPhone?", "Open Settings > General > iPhone Storage. It shows recommendations and a list of apps with their storage use."),
        ],
        "sources": ["sort", "info", "delete", "storage", "phonestorage"],
    },
    {
        "slug": "new-iphone-icloud-full",
        "ct": "cfwas-g5",
        "link": "Move to a new iPhone with a full iCloud",
        "title": "New iPhone but iCloud Is Full? Move Your Data Without Paying",
        "desc": "You don't need to buy iCloud storage to switch iPhones. Transfer directly with Quick Start, or use Apple's free temporary iCloud storage.",
        "h1": "New iPhone but iCloud is full? Move your data without paying",
        "lead": "You don't need to buy more iCloud storage to move to a new iPhone. Quick Start transfers your data straight from the old iPhone. If you'd rather use a backup, Apple gives you free temporary iCloud storage for it.",
        "steps": [
            ("Start Quick Start.", "Connect the old iPhone to Wi-Fi and turn on Bluetooth. Turn on the new iPhone, place it next to the old one, and follow the steps on screen."),
            ("Choose the direct transfer.", "When asked how to transfer your data, pick the transfer from your old iPhone, not the iCloud download. Keep both phones close and plugged in until it finishes."),
            ("Or use Apple's free temporary backup.", "Update the old iPhone. Then open Settings > General > Transfer or Reset iPhone, and tap Get Started under Prepare for New iPhone. When the backup finishes, choose Restore from iCloud Backup on the new iPhone."),
            ("Check before you erase the old iPhone.", "Open Photos on the new iPhone and look at old and recent items. When iCloud is full, new photos don't upload, so some may exist only on the old phone."),
            ("Carry less with Cloudfull.", "Swipe through your photos and videos, bin what you don't need, and shrink large videos."),
        ],
        "faq": [
            ("How long do I have to restore the temporary iCloud backup?", "21 days. If your new iPhone doesn't arrive in time, you can get 21 more. After you restore, Apple keeps the temporary backup for 7 days."),
            ("Does the temporary iCloud storage fix my iCloud storage full warning?", "No. It is only for moving to a new device. Your normal storage limit stays the same."),
            ("Do I need to delete photos before I switch iPhones?", "Not for a direct transfer, as long as the new iPhone has enough space for your data."),
            ("How long does Quick Start take?", "Apple says transfer times vary with network conditions and the amount of data. Keep both phones plugged in."),
        ],
        "sources": ["quickstart", "temporary", "storage"],
    },
    {
        "slug": "shared-albums-use-icloud-storage",
        "ct": "cfwas-g6",
        "published": "2026-12-25",
        "link": "Do shared albums use iCloud storage?",
        "title": "Do Shared Albums Use iCloud Storage? What Apple Says",
        "desc": "Shared albums made in iOS 27 or later count toward the owner's iCloud storage, unless temporary. Older albums do not, unless upgraded. Apple's details.",
        "h1": "Do shared albums use iCloud storage?",
        "lead": "Yes, if the shared album was made in iOS 27 or later and is not a temporary album. Everything in it, including photos other people add, counts toward the iCloud storage of the person who made the album. Apple says shared albums made in iOS 26 or earlier don't count toward iCloud storage. If you upgrade one, new items count toward the album owner's storage.",
        "steps": [
            ("Find your shared albums.", "Open Photos and tap Collections. Scroll down to Shared Albums, then tap Shared Albums."),
            ("Check your iCloud storage.", "Open Settings > your name > iCloud, then tap Storage (or Manage Account Storage)."),
            ("Save a copy of what you want to keep.", "Tap the photo or video, tap the Share button, then tap Save Image or Save Video. Apple says photos deleted from a shared album are deleted at once."),
            ("Make the album temporary, or delete it.", "Open the shared album, tap the More button, then tap Delete Shared Album. In iOS 27 or later you can tap Make Album Temporary instead, and the album is deleted in 30 days. Deleting an album permanently deletes its photos, so save first."),
            ("Sorting your own photos first? Use Cloudfull.", "Cloudfull shows your own camera roll as a feed. Swipe up through your photos and tap Keep or Delete on each one, before you add the best ones to an album."),
        ],
        "faq": [
            ("Do photos my friends add count toward my iCloud storage?", "Yes, in a shared album made in iOS 27 or later, and for new items in an upgraded older album. Apple says the photos and videos that participants add to your shared album also count toward your iCloud storage."),
            ("Do shared albums made before iOS 27 use iCloud storage?", "No. Apple says photos and videos in shared albums made in iOS 26 or earlier are kept in iCloud, but they don't count toward your iCloud storage. If you upgrade the album, new items then count toward the album owner's storage."),
            ("What happens to storage when I upgrade an old shared album?", "Apple says that after you upgrade a shared album, the photos and videos already in it don't count toward your iCloud storage. Any new items added to the album count toward the album owner's storage."),
            ("Do temporary shared albums use iCloud storage?", "No. Apple says temporary shared albums don't count toward your iCloud storage. One temporary album holds up to 5,000 photos and videos from all contributors."),
            ("Is there a size limit for a shared album?", "In shared albums made in iOS 27 or later, Apple says there is no limit on albums or items beyond the owner's available iCloud storage. An album can have up to 100 participants, including the owner."),
        ],
        "sources": ["albumlimits", "storage", "sharedalbums", "upgradealbums"],
    },
    {
        "slug": "delete-screenshots-iphone",
        "ct": "cfwas-g7",
        "published": "2026-12-25",
        "link": "Delete screenshots on iPhone",
        "title": "How to Delete All Screenshots on iPhone | Cloudfull",
        "desc": "Find every screenshot in Photos under Media Types, select them and delete them. Screen recordings too. Plus how to get them back within 30 days.",
        "h1": "How do I delete all screenshots on my iPhone?",
        "lead": "Open Photos, tap Collections, scroll down to Media Types, then tap Screenshots. Tap Select, choose the screenshots, and tap the Trash button. Apple keeps deleted photos and videos in Recently Deleted for 30 days.",
        "steps": [
            ("Open the Screenshots collection.", "Open Photos and tap Collections. Scroll down to Media Types, then tap Screenshots."),
            ("Select the screenshots.", "Tap Select, then tap the screenshots, or slide your finger across them to select more than one."),
            OVER_LIMIT,
            ("Delete them.", "Tap the Trash button, then confirm. For screen recordings, go back to Media Types and tap Screen Recordings. With iCloud Photos on, deleted items are deleted from iCloud and your other devices too."),
            ("Empty Recently Deleted for good.", "Deleted items stay there for 30 days. To remove them now, open Collections > Recently Deleted (under Utilities) > View Album, then unlock it. Tap Select, tap the More button, then tap Delete. This can't be undone."),
            ("Want to keep some? Use Cloudfull.", "In Cloudfull, tap Photos at the bottom of the screen. Tap the Filters button, then under Type, tap Screenshot. Swipe up through them: tap Keep on the receipts and Delete on the rest."),
        ],
        "faq": [
            ("Where do screenshots go on my iPhone?", "Apple says screenshots are saved to your photo library. To see them, open Photos, tap Collections, scroll down to Media Types, then tap Screenshots."),
            ("Can I delete screen recordings the same way?", "Yes. Open Photos, tap Collections, scroll down to Media Types, then tap Screen Recordings. Apple says screen recordings are saved to your photo library as videos."),
            ("Can I get a deleted screenshot back?", "Yes, for 30 days, unless iCloud is over its limit. Open Photos > Collections > Recently Deleted (under Utilities) > View Album, select the item, tap the More button, then tap Recover. After 30 days it is permanently deleted."),
            ("Does deleting screenshots on my iPhone delete them from iCloud?", "Yes, if you use iCloud Photos. Apple says an item you delete on one device is deleted on all other devices where you're signed in with the same Apple Account, and from iCloud."),
        ],
        "sources": ["screenshot", "screenrec", "delete", "deleteguide", "storage"],
    },
    {
        "slug": "snapchat-memories-january-2027",
        "ct": "cfwas-g8",
        "published": "2026-12-26",
        "link": "Save Snapchat Memories to iPhone",
        "title": "Snapchat Memories in January 2027: Save Them to iPhone",
        "desc": "Snapchat says it will archive some Memories from January 2027. See if yours are affected and how to save copies to your iPhone. Start early.",
        "h1": "How do I save copies of my Snapchat Memories to my iPhone?",
        "lead": "For a few Memories, select them in Snapchat and export them; for thousands, request them through My Data and start early. Snapchat says that, starting in January 2027, Memories more than one year old that are not part of your oldest 5GB will be archived and remain stored on Snapchat. Snapchat says the archived ones show as thumbnails, and to open, edit or share them you need a storage upgrade or a download. Snapchat also says it will not automatically delete your Memories because you do not upgrade.",
        "steps": [
            ("Check your Memories storage.", "In Snapchat, open Settings, scroll to My App, tap Memories and look under Cloud Storage. Snapchat says it gives you up to 5GB of Memories storage."),
            ("Make room before you export.", "On your iPhone, open Settings > General > iPhone Storage to check free space. If you use iCloud Photos, check your iCloud storage too, because new photos and videos do not upload when it is full."),
            ("A few Memories: export them in the app.", "Swipe up from the Camera screen, tap the Memories selector icon at the top and tap the Snaps you want. Use the export option at the bottom, then choose where to save them."),
            ("A lot of Memories: ask for My Data early.", "On accounts.snapchat.com, click My Data, turn on Export your Memories, click Request Only Memories, pick the dates, confirm your email and submit. Snapchat says it strives to deliver within 7 days, but large downloads can take longer."),
            ("Download and unzip the file.", "Open the emailed link, then choose See exports and Download; Snapchat suggests using a computer. Open index.html in the unzipped folder, click Memories and download them all or one at a time."),
            ("Put the files into Photos.", "On a Mac, drag the downloaded photos and videos into the Photos app; with iCloud Photos on for both devices and enough iCloud storage, they sync to your iPhone. Snapchat's pages that we read do not say whether exported files keep their original dates, so check the dates on a few files before you import them all. Check that they arrived before you remove any other copy."),
            ("Phone full after the export? Sort it with Cloudfull.", "Swipe through your photos and videos, keep or bin each one, and shrink large videos. Cloudfull never uploads your photos or videos."),
        ],
        "faq": [
            ("Are my Snapchat Memories affected?", "Snapchat says that, starting in January 2027, Memories more than one year old that are not part of your oldest 5GB will be archived. If you have 5GB or less, all of your Memories are inside your oldest 5GB. Snapchat says that if you have more than 5GB saved, you will see a notice in the Memories section of the app."),
            ("What exactly does Snapchat say will happen?", "Snapchat says they \"will be archived and remain stored on Snapchat\", and that \"you will need to upgrade your storage to open, edit, or share them\" (How do I manage my Memories storage?, read Dec 26, 2026). Snapchat also says: \"Snapchat will not automatically delete your Memories because you do not upgrade.\""),
            ("What day in January does it start?", "The page we read gives no exact day. Snapchat says no Memories will be archived before January 2027, and that it will give advance notice in the app before anything changes for you."),
            ("Can I move the zip file to Photos without a computer?", "Apple says you can tap a ZIP file in the Files app to open it. We found no Apple page for saving the opened files from Files into Photos, and we have not tested that step."),
            ("Is this guide from Snapchat?", "No. Cloudfull is not affiliated with Snap Inc."),
        ],
        "modified": "2026-12-26",
        "updated_text": "Updated December 26, 2026",
        "sources_label": "Snapchat Support and Apple Support",
        "sources": ["snapstorage", "snapdownload", "snapdata", "phonestorage", "storage", "zipfiles", "photosimport", "icloudphotos"],
    },
]

# The owner's own guide. It is linked from every page and never rewritten here.
OWNER_GUIDE = {
    "slug": "iphone-storage-full",
    "link": "How to fix a full iPhone",
    "desc": "Steps to try before you pay for more iCloud storage.",
}

# Hand-made tool pages. They are linked from every guide and the guides list.
# This script never writes them.
TOOLS = [
    {
        "slug": "icloud-cost",
        "link": "What will iCloud cost you by 2037?",
        "desc": "A calculator with Apple's iCloud+ prices.",
    },
    {
        "slug": "can-you-see-4k",
        "link": "Can you see 4K?",
        "desc": "A six-round blind test: 4K against 1080p.",
    },
]

INDEX = {
    "title": "iPhone and iCloud Storage Guides | Cloudfull",
    "desc": "Plain guides for a full iPhone or full iCloud: deleting photos, large videos, downgrading iCloud+, and moving to a new iPhone.",
    "h1": "iPhone and iCloud storage guides",
    "lead": "Plain answers for a full iPhone or a full iCloud. Apple's free steps come first.",
}


def typo(s):
    """Curly apostrophes for visible text and page data."""
    return s.replace("'", "’")


def esc(s):
    return html.escape(typo(s), quote=False).replace("\u00a0", "&nbsp;")


def glue(s):
    """Escape, then join the last two words so no word sits alone on a line."""
    e = esc(s)
    head, sep, tail = e.rpartition(" ")
    if sep and len(tail) <= 14:
        return head + "&nbsp;" + tail
    return e


def attr(s):
    return html.escape(typo(s), quote=True)


def head(title, desc, url, og_type, ld, css, ct):
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<meta name="description" content="{attr(desc)}">
<link rel="canonical" href="{url}">
<meta property="og:title" content="{attr(title)}">
<meta property="og:description" content="{attr(desc)}">
<meta property="og:site_name" content="Cloudfull">
<meta property="og:type" content="{og_type}">
<meta property="og:url" content="{url}">
<meta property="og:image" content="{SITE}/icon.png">
<meta property="og:image:width" content="1024">
<meta property="og:image:height" content="1024">
<meta name="twitter:card" content="summary">
<meta name="apple-itunes-app" content="app-id=6816547769, affiliate-data=pt=120504839&amp;ct={ct}b&amp;mt=8">
<link rel="apple-touch-icon" href="/icon.png">
<link rel="icon" href="/icon.png">
<link rel="stylesheet" href="{css}">
<script type="application/ld+json">
{json.dumps(ld, ensure_ascii=False, indent=1).replace("</", "<\\/")}
</script>
</head>
"""


def org():
    return {"@type": "Organization", "name": "Cloudfull", "url": SITE + "/"}


def guide_page(g):
    url = f"{SITE}/{g['slug']}/"
    ld = {
        "@context": "https://schema.org",
        "@graph": [
            {
                "@type": "BreadcrumbList",
                "itemListElement": [
                    {"@type": "ListItem", "position": 1, "name": "Cloudfull", "item": SITE + "/"},
                    {"@type": "ListItem", "position": 2, "name": "Guides", "item": SITE + "/guides/"},
                    {"@type": "ListItem", "position": 3, "name": typo(g["h1"]), "item": url},
                ],
            },
            {
                "@type": "Article",
                "headline": typo(g["h1"]),
                "description": typo(g["desc"]),
                "datePublished": g.get("published", PUBLISHED),
                "dateModified": g.get("modified", MODIFIED),
                "author": org(),
                "publisher": dict(org(), logo={"@type": "ImageObject", "url": SITE + "/icon.png"}),
                "image": SITE + "/icon.png",
                "mainEntityOfPage": url,
            },
            {
                "@type": "FAQPage",
                "mainEntity": [
                    {"@type": "Question", "name": typo(q), "acceptedAnswer": {"@type": "Answer", "text": typo(a)}}
                    for q, a in g["faq"]
                ],
            },
        ],
    }
    steps = "\n".join(f"    <li><strong>{esc(b)}</strong> {glue(t)}</li>" for b, t in g["steps"])
    faq = "\n".join(
        f"  <details class=\"card\">\n    <summary>{glue(q)}</summary>\n    <p>{glue(a)}</p>\n  </details>"
        for q, a in g["faq"]
    )
    others = [o for o in GUIDES if o["slug"] != g["slug"]] + [OWNER_GUIDE]
    more = "\n".join(f"    <li><a href=\"../{o['slug']}/\">{glue(o['link'])}</a></li>" for o in others)
    tools = "\n".join(f"    <li><a href=\"../{t['slug']}/\">{glue(t['link'])}</a></li>" for t in TOOLS)
    sources = " &middot; ".join(f"<a href=\"{A[k][1]}\">{esc(A[k][0])}</a>" for k in g["sources"])
    store = html.escape(STORE.format(ct=g["ct"]), quote=True)
    body = f"""<body>
<main>
  <a class="back" href="../guides/">&larr; Guides</a>
  <h1>{esc(g['h1'])}</h1>
  <p class="lead">{glue(g['lead'])}</p>

  <ol class="steps">
{steps}
  </ol>

  <a class="appstore" href="{store}">
    <img src="../app-store-badge.svg" alt="Download Cloudfull on the App Store" width="162" height="54">
  </a>

  <h2>Questions</h2>
{faq}

  <h2>More guides</h2>
  <ul class="guides">
{more}
  </ul>

  <h2>Try these</h2>
  <ul class="guides">
{tools}
  </ul>

  <p class="note">Steps checked against {g.get("sources_label", "Apple Support")}: {sources}. {g.get("updated_text", UPDATED_TEXT)}.</p>

  <footer>
    &copy; 2026 Marshall Ross
  </footer>
</main>
</body>
</html>
"""
    return head(g["title"], g["desc"], url, "article", ld, "../guides/guide.css", g["ct"]) + body


def index_page():
    url = f"{SITE}/guides/"
    entries = [dict(slug=g["slug"], link=g["link"], desc=g["desc"]) for g in GUIDES] + [OWNER_GUIDE]
    ld = {
        "@context": "https://schema.org",
        "@graph": [
            {
                "@type": "BreadcrumbList",
                "itemListElement": [
                    {"@type": "ListItem", "position": 1, "name": "Cloudfull", "item": SITE + "/"},
                    {"@type": "ListItem", "position": 2, "name": "Guides", "item": url},
                ],
            },
            {
                "@type": "ItemList",
                "itemListElement": [
                    {"@type": "ListItem", "position": i + 1, "name": typo(e["link"]), "url": f"{SITE}/{e['slug']}/"}
                    for i, e in enumerate(entries)
                ],
            },
        ],
    }
    items = "\n".join(
        f"    <li><a href=\"../{e['slug']}/\">{glue(e['link'])}</a></li>"
        for e in entries
    )
    tools = "\n".join(
        f"    <li><a href=\"../{t['slug']}/\">{glue(t['link'])}</a></li>"
        for t in TOOLS
    )
    body = f"""<body>
<main>
  <a class="back" href="../">&larr; Cloudfull</a>
  <h1>{esc(INDEX['h1'])}</h1>
  <p class="lead">{glue(INDEX['lead'])}</p>

  <ul class="guides">
{items}
  </ul>

  <h2>Try these</h2>
  <ul class="guides">
{tools}
  </ul>

  <footer>
    &copy; 2026 Marshall Ross
  </footer>
</main>
</body>
</html>
"""
    return head(INDEX["title"], INDEX["desc"], url, "website", ld, "guide.css", "cfwas-hub") + body


CSS = """/* Guide pages and the guides list. Same colors and shapes as the homepage. */
:root {
  color-scheme: light;
  --bg: #81D3FE;
  --fg: #000000;
  --muted: rgba(0,0,0,0.68);
  --card: #ffffff;
  --border: rgba(0,0,0,0.12);
  --accent: #000000;
  --accent-fg: #ffffff;
}
* { box-sizing: border-box; }
html, body {
  margin: 0;
  padding: 0;
  background: var(--bg);
  color: var(--fg);
}
body {
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
  line-height: 1.5;
  -webkit-text-size-adjust: 100%;
}
main {
  max-width: 680px;
  margin: 0 auto;
  padding: 32px 16px 32px;
  min-height: 100vh;
  min-height: 100dvh;
  display: flex;
  flex-direction: column;
}
a { color: var(--accent); }
a.back, a.appstore { align-self: flex-start; }
a.back {
  text-decoration: underline;
  font-weight: 600;
  font-size: 14px;
}
h1 {
  font-size: 28px;
  line-height: 1.2;
  font-weight: 700;
  margin: 20px 0 6px;
  text-wrap: balance;
}
h2 {
  font-size: 15px;
  font-weight: 600;
  text-transform: uppercase;
  letter-spacing: 0.02em;
  color: var(--muted);
  margin: 32px 0 12px;
}
p, li, summary { text-wrap: pretty; }
.lead { margin: 16px 0; }
ol.steps {
  margin: 16px 0 0;
  padding-left: 24px;
}
ol.steps li { margin: 0 0 12px; }
.appstore {
  display: inline-block;
  margin-top: 20px;
}
.appstore img {
  display: block;
  height: 54px;
  width: auto;
}

/* Questions: one white card each. Tap to open. */
.card {
  background: var(--card);
  border: 1px solid var(--border);
  border-radius: 12px;
  margin-bottom: 8px;
}
details.card summary {
  display: flex;
  justify-content: space-between;
  align-items: baseline;
  gap: 12px;
  padding: 12px 14px;
  font-weight: 600;
  cursor: pointer;
  list-style: none;
}
details.card summary::-webkit-details-marker { display: none; }
details.card summary::after {
  content: "+";
  content: "+" / "";
  flex: none;
  font-weight: 400;
  color: var(--muted);
}
details.card[open] summary::after { content: "\\2212"; content: "\\2212" / ""; }
details.card p {
  margin: 0;
  padding: 0 14px 14px;
}

/* Guide links: same white card as the homepage feature list. */
ul.guides {
  list-style: none;
  margin: 0;
  padding: 0;
}
ul.guides li { margin-bottom: 8px; }
ul.guides a {
  display: block;
  padding: 12px 14px;
  background: var(--card);
  border: 1px solid var(--border);
  border-radius: 12px;
  text-decoration: none;
  font-weight: 600;
}
.lead + ul.guides { margin-top: 16px; }

.note {
  color: var(--muted);
  font-size: 13px;
  margin: 24px 0 0;
}
.note a { color: inherit; }
footer {
  margin-top: auto;
  padding-top: 48px;
  color: var(--muted);
  font-size: 13px;
}
"""


def main():
    repo = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    docs = os.path.join(repo, "docs")
    for g in GUIDES:
        os.makedirs(os.path.join(docs, g["slug"]), exist_ok=True)
        with open(os.path.join(docs, g["slug"], "index.html"), "w") as f:
            f.write(guide_page(g))
    with open(os.path.join(docs, "guides", "index.html"), "w") as f:
        f.write(index_page())
    with open(os.path.join(docs, "guides", "guide.css"), "w") as f:
        f.write(CSS)
    print("built", len(GUIDES), "guides + index + css")


if __name__ == "__main__":
    main()
