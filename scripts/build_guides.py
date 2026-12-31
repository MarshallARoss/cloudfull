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
    "info26": ("See photo and video information on iPhone (iOS 26)", "https://support.apple.com/guide/iphone/see-photo-and-video-information-iph0edb9c18f/26/ios/26"),
    "phonestorage": ("Check the storage on your iPhone", "https://support.apple.com/en-us/108429"),
    "quickstart": ("Use Quick Start to transfer data", "https://support.apple.com/en-us/102659"),
    "temporary": ("Get temporary iCloud storage", "https://support.apple.com/en-us/104980"),
    "albumlimits": ("Shared Albums limits", "https://support.apple.com/en-us/148868"),
    "sharedalbums": ("How to use Shared Albums in Photos", "https://support.apple.com/en-us/108314"),
    "upgradealbums": ("Upgrade your shared albums", "https://support.apple.com/en-us/108916"),
    "screenshot": ("Take a screenshot on iPhone", "https://support.apple.com/guide/iphone/take-a-screenshot-iphc872c0115/ios"),
    "screenrec": ("Take a screen recording on iPhone", "https://support.apple.com/guide/iphone/take-a-screen-recording-iph52f6e1987/ios"),
    "winphotos": ("Sync photos between your Windows device and iPhone, iPad, or iPod", "https://support.apple.com/guide/devices-windows/sync-photos-to-your-device-mchl4af095d3/windows"),
    "deleteguide": ("Delete or hide photos and videos on iPhone", "https://support.apple.com/guide/iphone/delete-or-hide-photos-and-videos-iphb4defbde9/ios"),
    # Snapchat Support pages and extra Apple pages (snapchat-memories-january-2027)
    "snapstorage": ("How do I manage my Memories storage?", "https://help.snapchat.com/hc/en-us/articles/41291271694228-How-do-I-manage-my-Memories-storage"),
    "snapdownload": ("How do I download a Snap from Memories?", "https://help.snapchat.com/hc/en-us/articles/7047492542484-How-do-I-download-a-Snap-from-Memories"),
    "snapdata": ("How do I download my data from Snapchat?", "https://help.snapchat.com/hc/en-us/articles/7012305371156-How-do-I-download-my-data-from-Snapchat"),
    "zipfiles": ("Create or open ZIP files on your iPhone, iPad, or Apple Vision Pro", "https://support.apple.com/en-us/102532"),
    "photosimport": ("Import from storage devices and DVDs in Photos on Mac", "https://support.apple.com/guide/photos/import-from-storage-devices-phtae4e05c67/mac"),
    # Price guide pages (iphone-cleaner-app-prices)
    "cancelsub": ("Cancel a subscription from Apple", "https://support.apple.com/en-us/118428"),
    "deleteapps": ("Delete apps on your iPhone or iPad", "https://support.apple.com/en-us/101550"),
    "refund": ("Request a refund for apps or content that you bought from Apple", "https://support.apple.com/en-us/118223"),
    "noduplicates": ("If you can't find the Duplicates album", "https://support.apple.com/en-us/102260"),
    "sort27": ("Sort and filter the photo library on iPhone", "https://support.apple.com/guide/iphone/sort-and-filter-the-photo-library-iph2e66e2f2c/27/ios/27"),
    "info27": ("See photo and video information on iPhone", "https://support.apple.com/guide/iphone/see-photo-and-video-information-iph0edb9c18f/27/ios/27"),
    "geminimove": ("From Gemini Photos to CleanMy Phone", "https://macpaw.com/support/cleanmyphone/knowledgebase/gemini-photos-to-cleanmyphone"),
    "storecleanup": ("Cleanup: Phone Storage Cleaner on the App Store", "https://apps.apple.com/us/app/id1510944943"),
    "storeswipewipe": ("Swipewipe on the App Store", "https://apps.apple.com/us/app/id1583884012"),
    "storeaicleaner": ("AI Cleaner on the App Store", "https://apps.apple.com/us/app/id6448330325"),
    "storecleanerkit": ("Cleaner Kit on the App Store", "https://apps.apple.com/us/app/id1194582243"),
    "storeclever": ("Clever Cleaner on the App Store", "https://apps.apple.com/us/app/id1666645584"),
    "storeslidebox": ("Slidebox on the App Store", "https://apps.apple.com/us/app/id984305203"),
    "storecleanmyphone": ("CleanMy®Phone on the App Store", "https://apps.apple.com/us/app/id1277110040"),
    "storefreeup": ("Phone Storage Cleaner: Free up on the App Store", "https://apps.apple.com/us/app/id6449484412"),
    "storeboost": ("Boost Cleaner - Clean Up Smart on the App Store", "https://apps.apple.com/us/app/id1475887456"),
    "storephonecleanerstorage": ("Phone Cleaner・Clean Up Storage on the App Store", "https://apps.apple.com/us/app/id1287969142"),
    "storepicnic": ("Picnic: Clean Up Storage on the App Store", "https://apps.apple.com/us/app/id6450713784"),
    "storecloudfull": ("Cloudfull on the App Store", "https://apps.apple.com/us/app/id6816547769"),
    "storeaiphone": ("AI Phone Cleaner & Manager on the App Store", "https://apps.apple.com/us/app/id1541639300"),
    "storecleanx": ("Clean Up Phone Storage: CleanX on the App Store", "https://apps.apple.com/us/app/id1575903244"),
    "storephonecleaner": ("Phone Cleaner for iPhone, iPad on the App Store", "https://apps.apple.com/us/app/id1343754771"),
    # Photo frame and Timehop pages (batch 3b)
    "photoalbums": ("Create and work with photo albums on iPhone", "https://support.apple.com/guide/iphone/create-and-work-with-photo-albums-iphc0fc668ab/ios"),
    "addtoalbum": ("Add, delete, and find photos and videos in albums on iPhone", "https://support.apple.com/guide/iphone/add-delete-find-photos-videos-albums-iphee7aff030/ios"),
    "sharephotos": ("Share photos and videos on iPhone", "https://support.apple.com/guide/iphone/share-photos-and-videos-iphf28f17237/ios"),
    "memories": ("View your memories in Photos on iPhone", "https://support.apple.com/guide/iphone/view-your-memories-iphd4f70e68f/ios"),
    "photosbydate": ("Find photos and videos by date on iPhone", "https://support.apple.com/guide/iphone/find-photos-and-videos-by-date-iph0ea0234e0/ios"),
    "auraalbums": ("Aura: How do I add & remove albums on my frame?", "https://help.auraframes.com/hc/en-us/articles/360050180513-How-do-I-add-remove-albums-on-my-frame"),
    "auraneveradded": ("Aura: Frame displaying photos / videos that I never added", "https://help.auraframes.com/hc/en-us/articles/360008422313-Frame-displaying-photos-videos-that-I-never-added"),
    "aurashare": ("Aura: Using the Share Sheet", "https://help.auraframes.com/hc/en-us/articles/4991828602903-Using-the-Share-Sheet"),
    "frameoalbums": ("Frameo: How to Switch Between Albums in the App", "https://support.frameo.com/hc/en-us/articles/360021704019--How-to-Switch-Between-Albums-in-the-App"),
    "frameo10": ("Frameo: How to Send Multiple Photos at Once", "https://support.frameo.com/hc/en-us/articles/360021705699--How-to-Send-Multiple-Photos-at-Once"),
    "frameoshare": ("Frameo: How to Share Photos From Third-Party Apps", "https://support.frameo.com/hc/en-us/articles/5739131014034--How-to-Share-Photos-From-Third-Party-Apps"),
    "skylightapp": ("Skylight: How do I send photos or videos from the mobile app?", "https://skylight.zendesk.com/hc/en-us/articles/360023143431-How-do-I-send-photos-or-videos-from-the-mobile-app"),
    "skylightemail": ("Skylight: How do I email photos to Skylight?", "https://skylight.zendesk.com/hc/en-us/articles/360023136151"),
    "storetimehop": ("Timehop - Memories Then & Now on the App Store", "https://apps.apple.com/us/app/id569077959"),
    "timehopplus": ("Timehop: What Do I Get with Timehop+?", "https://help.timehop.com/article/1083-what-do-i-get-with-timehop-plus"),
    "timehopremove": ("Timehop: How to Remove Ads", "https://help.timehop.com/article/1082-how-to-remove-ads"),
    "timehopads": ("Timehop: Why Are There Ads in My Timehop?", "https://help.timehop.com/article/739-why-are-there-ads-in-my-timehop"),
    # One date a day page (batch 4)
    "searchphotos": ("Search for photos and videos on iPhone", "https://support.apple.com/guide/iphone/search-for-photos-and-videos-iph392d77d5f/ios"),
    "tennews": ("Scripps News Life on 10news.com: \u201cHere\u2019s a stress-free way to unclutter old photos on your phone\u201d (February 5, 2024)", "https://www.10news.com/stress-free-unclutter-old-photos-phone"),
    "aboutiphone": ("Get information about your iPhone", "https://support.apple.com/guide/iphone/get-information-about-your-iphone-iph3dd5fc7e/ios"),
    "utilities": ("Find receipts, QR codes, recently edited photos, and more on iPhone", "https://support.apple.com/guide/iphone/find-receipts-qr-codes-edited-photos-iph995007f21/ios"),
    "threadsdatetrick": ("A Threads post about the date search (August 19, 2026)", "https://www.threads.com/@moderatetexan/post/DcPdfHmGvt6"),
    "threadssearchwords": ("A Threads post with search words (December 9, 2026)", "https://www.threads.com/@tashatalks_alot/post/Dgvn-E9ICxW"),
    # Lost questions pages (batch 5)
    "finderphotos": ("Sync your photos manually using the Finder", "https://support.apple.com/en-us/102375"),
    # Old photos page (batch 6)
    "recoverdeleted": ("How to recover deleted photos on your iPhone, iPad, Mac, or Apple Vision Pro", "https://support.apple.com/en-us/124460"),
    "missingphotos": ("If you're missing photos or videos in the Photos app", "https://support.apple.com/en-us/118558"),
    "gmailsearch": ("Refine searches in Gmail (Google)", "https://support.google.com/mail/answer/7190?hl=en&co=GENIE.Platform%3DiOS"),
    "gmailattach": ("Open & download attachments in Gmail on an iPhone (Google)", "https://support.google.com/mail/answer/30719?hl=en&co=GENIE.Platform%3DiOS"),
    "gphotosinactive": ("About your Google Photos activity & storage (Google)", "https://support.google.com/photos/answer/10100180"),
    "googleinactive": ("Inactive Google Account Policy (Google)", "https://support.google.com/accounts/answer/12418290"),
    "gphotosdownload": ("Download photos or videos to your device in Google Photos (Google)", "https://support.google.com/photos/answer/7652919?hl=en&co=GENIE.Platform%3DiOS"),
    "msinactive": ("Microsoft account activity policy (Microsoft)", "https://support.microsoft.com/en-us/help/4511051"),
    "dropboxinactive": ("What to do if you got an email about an inactive Dropbox account (Dropbox)", "https://help.dropbox.com/account-access/email-about-inactive-account"),
    "dropboxcamera": ("How to use camera uploads (Dropbox)", "https://help.dropbox.com/create-upload/camera-uploads-overview"),
    "shutterfly": ("Unlimited Photo Storage (Shutterfly)", "https://www.shutterfly.com/storage/"),
    "messagesshare": ("Share content in Messages on iPhone", "https://support.apple.com/guide/iphone/share-photos-links-and-more-iphb66cfeaad/ios"),
    "peoplepets": ("Find and name people and pets in Photos on iPhone", "https://support.apple.com/guide/iphone/find-and-name-people-and-pets-iph9c7ee918c/ios"),
    "importexport": ("Import and export photos and videos on iPhone", "https://support.apple.com/guide/iphone/import-and-export-photos-and-videos-iph480caa1f3/ios"),
    "backuplocate": ("Locate and manage backups of your iPhone, iPad, and iPod touch", "https://support.apple.com/en-us/108809"),
    "restoreall": ("Restore all content to iPhone from a backup", "https://support.apple.com/guide/iphone/restore-all-content-from-a-backup-iph1624229a/ios"),
    "restorebackup": ("Restore your iPhone, iPad, or iPod touch from a backup", "https://support.apple.com/en-us/118105"),
    "ytunlisted": ("Older unlisted content (YouTube)", "https://support.google.com/youtube/answer/9230970"),
    "voicemail": ("Check your voicemail on iPhone", "https://support.apple.com/guide/iphone/check-voicemail-iph003dae603/ios"),
    "googledeceased": ("Submit a request regarding a deceased user's account (Google)", "https://support.google.com/accounts/troubleshooter/6357590?hl=en"),
    "applededeceased": ("Request access to a deceased family member's Apple Account", "https://support.apple.com/en-us/102431"),
    "storerepo": ("Repo: Photo Recovery on the App Store", "https://apps.apple.com/us/app/id6740160384"),
    # Photo search words page (batch 7)
    "macrumorsutilities": ("iOS 18 Photos App Adds New Utilities Categories for Finding QR Codes, Receipts, Illustrations and More (MacRumors)", "https://www.macrumors.com/2024/06/11/ios-18-photos-app-utilities/"),
    "tomsguidecategories": ("iOS 18 lets you quickly sort photos by category — here's how to do it (Tom's Guide)", "https://www.tomsguide.com/phones/iphones/how-to-easily-find-different-types-of-images-in-ios-18"),
    "iphonelifeplate": ("How to Search Photos on iPhone & iPad (iPhone Life)", "https://iphonelife.com/node/274870"),
    "macrumors2016": ("New Photos App Detects 4,432 Total Searchable Objects and 7 Facial Expressions (MacRumors, June 2016)", "https://www.macrumors.com/2016/06/20/photos-app-detects-432-objects/"),
    "idownloadblogsounds": ("How to search for specific sounds in videos on iPhone, iPad, Mac (iDownloadBlog)", "https://www.idownloadblog.com/2023/08/17/ios-17-photos-app-iphone-search-sounds-videos/"),
    "tapsmartsearch": ("Photo Search: Quickly Find What You're Looking For (TapSmart)", "https://www.tapsmart.com/tips-and-tricks/tips-photo-search/"),
    "threadscleanwords": ("A Threads post with a list of search words (Threads)", "https://www.threads.com/@tashatalks_alot/post/Dgvn-E9ICxW"),
    "photosview": ("View photos and videos on iPhone", "https://support.apple.com/guide/iphone/view-photos-and-videos-iph3d267610/ios"),
    "airplaymirror": ("Stream video and audio from your iPhone with AirPlay", "https://support.apple.com/guide/iphone/stream-video-and-audio-from-your-iphone-iphd668e80e6/ios"),
    "screensharing": ("Change notification settings on iPhone", "https://support.apple.com/guide/iphone/change-notification-settings-iph7c3d96bab/ios"),
    "camerarollette": ("A game called Camera Rollette (Ryan Hoover, December 27, 2015)", "https://www.ryanhoover.me/post/a-dangerous-new-game-called-camera-rollette"),
    "livesupport": ("Take and edit Live Photos (Apple Support)", "https://support.apple.com/en-us/104966"),
    "livetake": ("Take Live Photos with your iPhone camera", "https://support.apple.com/guide/iphone/take-live-photos-iph17471d6de/ios"),
    "liveedit": ("Edit Live Photos on iPhone", "https://support.apple.com/guide/iphone/edit-live-photos-iphd8dbb3291/ios"),
    "iphonelifesound": ("How to Hear Live Photos (iPhone Life, April 9, 2025)", "https://www.iphonelife.com/content/live-photos-sound"),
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
            ("Want to keep some? Use Cloudfull.", "In Cloudfull, tap the round button with the video camera icon at the bottom right, then tap Photos. At the top, tap the Filters button, the icon with three lines, then under Type, tap Screenshot. Scroll through them: tap Keep on the receipts and Delete on the rest. A tap on Delete puts the photo in the Bin of the app. Nothing leaves your library until you tap Empty Bin."),
        ],
        "faq": [
            ("Where do screenshots go on my iPhone?", "Apple says screenshots are saved to your photo library. To see them, open Photos, tap Collections, scroll down to Media Types, then tap Screenshots."),
            ("Can I delete screen recordings the same way?", "Yes. Open Photos, tap Collections, scroll down to Media Types, then tap Screen Recordings. Apple says screen recordings are saved to your photo library as videos."),
            ("Can I get a deleted screenshot back?", "Yes, for 30 days, unless iCloud is over its limit. Open Photos > Collections > Recently Deleted (under Utilities) > View Album, select the item, tap the More button, then tap Recover. After 30 days it is permanently deleted."),
            ("Does deleting screenshots on my iPhone delete them from iCloud?", "Yes, if you use iCloud Photos. Apple says an item you delete on one device is deleted on all other devices where you're signed in with the same Apple Account, and from iCloud."),
        ],
        "sources": ["screenshot", "screenrec", "delete", "deleteguide", "storage"],
        "modified": "2026-12-27",
        "updated_text": "Updated December 27, 2026",
    },
    {
        "slug": "snapchat-memories-january-2027",
        "ct": "cfwas-g8",
        "published": "2026-12-26",
        "link": "Save Snapchat Memories to iPhone",
        "title": "Is Snapchat Deleting Memories? What Changes in January 2027",
        "desc": "Snapchat says it will not automatically delete Memories if you do not upgrade. From January 2027 it archives some. Check yours and save copies.",
        "h1": "Is Snapchat deleting Memories in January 2027?",
        "lead": "No. Snapchat says it will not automatically delete your Memories because you do not upgrade. Snapchat says that, starting in January 2027, Memories more than one year old that are not part of your oldest 5GB will be archived and remain stored on Snapchat. Snapchat says the archived ones show as thumbnails, and to open, edit or share them you need a storage upgrade or a download. Snapchat says that if you do not see an upgrade banner, your Memories will continue to be stored as they are today, and you will be notified when you are eligible for a Snapchat+ plan. For a few Memories, select them in Snapchat and export them; for thousands, request them through My Data and start early.",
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
            ("Is Snapchat deleting my Memories?", "No. Snapchat says: \"Snapchat will not automatically delete your Memories because you do not upgrade.\" Snapchat says that, starting in January 2027, Memories more than one year old that are not part of your oldest 5GB will be archived and remain stored on Snapchat, and that you need a storage upgrade or a download to open, edit or share them. Snapchat also says: \"You will continue to have access to Memories saved within the last year, as well as your oldest 5GB of Memories.\""),
            ("Why can't I open my old Snapchat Memories?", "From January 2027, they may be archived: Snapchat says that no Memories will be archived before January 2027. Snapchat says that, starting in January 2027, Memories more than one year old that are not part of your oldest 5GB will be archived and remain stored on Snapchat. It says archived Memories appear as thumbnails in the app, and that you need to upgrade your storage to open, edit or share them. It also says you will have the option of downloading your Memories to access them outside the app."),
            ("Are my Snapchat Memories affected?", "Snapchat says that, starting in January 2027, Memories more than one year old that are not part of your oldest 5GB will be archived. If you have 5GB or less, all of your Memories are inside your oldest 5GB. Snapchat says that if you have more than 5GB saved, you will see a notice in the Memories section of the app. Snapchat says that if you are not seeing a banner offering Memories storage plan upgrade options, your Memories will continue to be stored as they are today, and you'll be notified when you're eligible for a Snapchat+ plan."),
            ("How much does more Snapchat Memories storage cost?", "Snapchat says that in the US, a 100GB Memories-only plan costs $1.99/month or $20/year. Snapchat says Snapchat+ includes 250GB of Memories storage and Snapchat+ Platinum includes 5TB, and its page lists no price for them. Snapchat says prices may vary by market and local currency, and to check the Snapchat app for the most up-to-date pricing where you live (How do I manage my Memories storage?, read Dec 26, 2026)."),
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
    {
        "slug": "iphone-cleaner-app-prices",
        "ct": "cfwas-g9",
        "published": "2026-12-26",
        "link": "What iPhone cleaner apps cost in a year",
        "title": "What iPhone Cleaner Apps Cost in a Year (December 2026)",
        "desc": "We read the prices of 50 iPhone cleaner apps on Apple's US store on Dec 26, 2026. See the table, how to check your own plan, and the free way.",
        "h1": "What iPhone cleaner apps cost in a year",
        "lead": "Of the 50 most-rated iPhone photo and storage cleaners that our searches found, 39 list a weekly plan; in the middle case (the median), the highest weekly price is $7.99, or $415 over 52 weeks. 35 of those 39 also list a yearly plan, and in the middle case its highest price is $39.99, so check which plan you have. We make Cloudfull, a rival app. It is the first row of the table because its listed cost for one year is the lowest in the table: $9.99 once for most people. It is $29.99 if the photo library needs Apple's 6 TB plan, and $59.99 if it needs the 12 TB plan. Among all 50 apps, two list a $9.99 lifetime price and two list no purchases; see Questions.",
        "table": {
            "caption": "Cloudfull and the 15 most-rated apps on our list, lowest listed cost for one year first. Prices read from Apple's US store pages on December 26, 2026.",
            "head": ["App", "Lowest listed cost for one year", "Highest weekly price", "52 weeks at that price", "Yearly price", "One-time price", "US ratings", "Store link"],
            "rows": [
                ["Cloudfull (our app)", "$9.99 (one-time price)", "None", "None", "None", "$9.99 ($29.99 or $59.99 for a library that needs Apple's 6 TB or 12 TB plan)", "5", "https://apps.apple.com/us/app/id6816547769"],
                ["Clever Cleaner: AI CleanUp App", "$19.99 (one-time price)", "$6.99", "$363.48", "None listed", "$19.99", "87,034", "https://apps.apple.com/us/app/id1666645584"],
                ["Smart Cleaner: Free Up Storage", "$19.99 (yearly plan)", "$9.99 (lowest $5.99)", "$519.48", "$19.99 to $34.99", "None listed", "21,700", "https://apps.apple.com/us/app/id6448222268"],
                ["Phone Cleaner for iPhone, iPad", "$19.99 (yearly plan)", "$5.99 (lowest $3.99)", "$311.48", "$19.99 to $29.99", "None listed", "21,693", "https://apps.apple.com/us/app/id1343754771"],
                ["Slidebox: Photo Cleaner App", "$19.99 (yearly plan)", "$2.99 (lowest $1.99)", "$155.48", "$19.99 to $29.99 (its store text says $49.99)", "$29.99 to $49.99", "16,944", "https://apps.apple.com/us/app/id984305203"],
                ["Swipewipe: Photo Cleaner", "$29.99 (yearly plan)", "$9.99 (lowest $3.99)", "$519.48", "$29.99", "None listed", "110,413", "https://apps.apple.com/us/app/id1583884012"],
                ["AI Phone Cleaner & Manager", "$29.99 (yearly plan)", "$4.99", "$259.48", "$29.99", "None listed", "60,656", "https://apps.apple.com/us/app/id1541639300"],
                ["AI Cleaner: Clean Up Storage", "$34.99 (yearly plan)", "$11.99 (lowest $6.99)", "$623.48", "$34.99", "None listed", "211,604", "https://apps.apple.com/us/app/id6448330325"],
                ["Boost Cleaner - Clean Up Smart", "$34.99 (yearly plan)", "$6.99 (lowest $5.99)", "$363.48", "$34.99 to $49.99", "None listed", "67,128", "https://apps.apple.com/us/app/id1475887456"],
                ["Phone Cleaner・Clean Up Storage", "$34.99 (yearly plan)", "$6.99 (lowest $3.99)", "$363.48", "$34.99", "Named in its store text, no price listed", "24,212", "https://apps.apple.com/us/app/id1287969142"],
                ["MC - AI Cleaning Specialist", "$34.99 (yearly plan)", "$9.99 (lowest $6.99)", "$519.48", "$34.99", "$49.99", "15,200", "https://apps.apple.com/us/app/id6448141961"],
                ["CleanMy®Phone: Cleanup Storage", "$36.99 (yearly plan)", "None listed ($7.99 a month)", "$95.88 for 12 months at $7.99", "$36.99 (older Gemini Photos plans: $19.99 to $39.99)", "None listed", "22,924", "https://apps.apple.com/us/app/id1277110040"],
                ["Phone Storage Cleaner: Free up", "$39.99 (yearly plan)", "$7.99 (lowest $4.99)", "$415.48", "$39.99", "None listed", "74,257", "https://apps.apple.com/us/app/id6449484412"],
                ["Clean Up Phone Storage: CleanX", "$39.99 (yearly plan)", "$9.99 (lowest $4.99)", "$519.48", "$39.99", "None listed", "34,031", "https://apps.apple.com/us/app/id1575903244"],
                ["Cleanup: Phone Storage Cleaner", "$309.40 (52 weeks at $5.95; its store text names a lifetime plan with no listed price)", "$11.99 (lowest $5.95)", "$623.48", "None listed", "Named in its store text, no price listed", "799,697", "https://apps.apple.com/us/app/id1510944943"],
                ["Cleaner Kit - Clean Up Storage", "Not known", "Not named. Its store text says plans are billed weekly or yearly; listed prices run from $4.99 to $12.99", "Not known", "Not named", "None listed", "360,601", "https://apps.apple.com/us/app/id1194582243"],
            ],
            "note": "The 52-week column is the listed weekly price times 52. It is not what any person paid. The store pages that we read show 10 purchases at most, and some can be old plans, offers or price tests, so your price can differ. We use a period only when the app states it. Some apps also list plans with no period in the name; we left those out. \"Lowest listed cost for one year\" is the smallest of these: the one-time price, the yearly plan, 52 weeks at the lowest listed weekly price, or 12 months at the monthly price. For this column we leave out older plans: the Gemini Photos plans in CleanMy®Phone and Cloudfull's older monthly and $10 items. The Cloudfull row is our own price now, not the December 26 reading.",
        },
        "steps": [
            ("Check: open your subscriptions.", "On your iPhone, open Settings, tap your name, then tap Subscriptions. Look for a cleaner app, and check the price and how often it renews."),
            ("Cancel: tap the subscription, then Cancel Subscription.", "You might need to scroll down to find the button. Apple says that if there is no Cancel button, or you see an expiration message in red, the subscription is already canceled."),
            ("In a free trial? Cancel at least 24 hours before it ends.", "That is Apple's advice if you do not want the trial to renew."),
            ("Cancel before you delete the app.", "Apple says that deleting an app does not automatically cancel its subscriptions."),
            ("Not in the list? Search your email for \"receipt from Apple\".", "The receipt shows which Apple Account was used. If it is a family member's account, that person must cancel. For a refund, sign in to reportaproblem.apple.com; Apple says some purchases might be eligible."),
            ("The free way, part 1: merge duplicates.", "In Apple's Photos app, tap Collections, scroll down to Utilities and tap Duplicates. Tap Merge to combine a set; Photos keeps one copy and moves the others to Recently Deleted. If you do not see Duplicates, your iPhone has not found any, or is still searching."),
            ("The free way, part 2: look at your videos.", "Filter your Photos library by Media Types to show only videos. Apple's guide lists no way to sort by file size, but you can swipe up on a video to see its size. Settings > General > iPhone Storage also shows recommendations when your iPhone has some."),
            ("The free way, part 3: empty Recently Deleted.", "Deleted items stay there for 30 days. To remove them now, open Collections > Utilities > Recently Deleted, tap View Album, unlock with Face ID or Touch ID, tap Select, choose the items, then tap the More button and Delete. You cannot get them back after this, and with iCloud Photos on, they go from all your devices."),
            ("About Cloudfull, our own app.", "We make Cloudfull, so we sell a rival to the apps in this table. It is not a full phone cleaner: it shows your own photos and videos one by one, and you keep, share, shrink (4K videos) or delete each one. It is free to start, then $9.99 once. It is $29.99 if your photo library needs Apple's 6 TB plan, and $59.99 if it needs the 12 TB plan. Our own store list also shows older monthly plans ($1 and $2.99), a $10 one-time item and optional tips. It needs iOS 26 and never uploads your photos or videos."),
        ],
        "faq": [
            ("Does everybody pay the highest price?", "No. 26 of the 39 apps list more than one weekly price, and you may be shown only one of them. If we take each app's lowest weekly price instead, the middle case is $4.99, or $259 over 52 weeks."),
            ("Is a weekly plan always the expensive choice?", "No. If you clean once and cancel, one week at $7.99 costs less than a year at $39.99. From the sixth week, the weekly plan costs more."),
            ("Which cleaner apps are cheaper or free?", "Remo Duplicate Photos Remover and Clean Master - Super Cleaner list no in-app purchases. Clever Cleaner says it is free within daily limits, and it lists $19.99 once. Clean My Phone by Cleaner and Cleaner: Free Up Storage Guru each list a lifetime plan at $9.99 and at $19.99, so our $9.99 is not the only low one-time price. We did not test these apps."),
            ("How did you choose the 50 apps?", "We ran 40 searches in Apple's US store and took the 50 cleaners with the most US ratings. We left out apps that mainly clean email or contacts, and apps that are mainly for security, the battery or a private vault. Another search can find other apps."),
            ("Can these prices change?", "Yes. This page shows one day, December 26, 2026, in US dollars. Open the store link and look under In-App Purchases before you buy."),
        ],
        "modified": "2026-12-26",
        "updated_text": "Updated December 26, 2026",
        "sources_label": "Apple Support, MacPaw Support and Apple's US store pages",
        "sources": ["cancelsub", "deleteapps", "refund", "delete", "noduplicates", "sort27", "info27", "phonestorage", "geminimove"],
    },
    {
        "slug": "cancel-cleaner-app-subscription-iphone",
        "ct": "cfwas-g11",
        "published": "2026-12-26",
        "link": "Cancel a cleaner app subscription",
        "title": "How to Cancel a Cleaner App Subscription on iPhone",
        "desc": "Apple's steps to cancel a cleaner app subscription on iPhone: Settings, your name, Subscriptions. Deleting the app does not automatically cancel it.",
        "h1": "How to cancel a cleaner app subscription on your iPhone",
        "lead": "Open Settings, tap your name, tap Subscriptions, tap the cleaner app, then tap Cancel Subscription. Deleting the app does not automatically cancel the plan. These are Apple's steps. They are the same for Cleanup, Cleaner Kit, Swipewipe, AI Cleaner and every other app that bills you through Apple. We make Cloudfull, a different photo app. We have no connection with these apps.",
        "steps": [
            ("Open your subscriptions.", "On your iPhone, open Settings, then tap your name. Tap Subscriptions."),
            ("Tap the cleaner app, then Cancel Subscription.", "You might need to scroll down to find the Cancel Subscription button."),
            ("No Cancel button?", "Apple says that if there is no Cancel button, or you see an expiration message in red text, the subscription is already canceled."),
            ("In a free trial? Cancel at least 24 hours before it ends.", "Apple says that if you signed up for a trial and you do not want to renew it, you cancel it at least 24 hours before the trial ends."),
            ("Do not only delete the app.", "Apple says that if you delete an app, it does not automatically cancel in-app subscriptions. Cancel the subscription first."),
            ("The app is not in the list?", "Search your email for \"receipt from Apple\" or \"invoice from Apple\". On the receipt, check which Apple Account was used. If it is a family member's account, Apple says that person must cancel it, because you cannot cancel a family member's subscription. If it is another Apple Account of yours, sign in to that account to cancel."),
            ("You want your money back?", "Sign in to reportaproblem.apple.com. Tap or click \"I'd like to,\" then choose \"Request a refund.\" Choose the reason, then choose Next. Choose the app, subscription or other item, then choose Submit. Apple says to wait 24 to 48 hours for an update on your request. Apple says some purchases might be eligible for a refund. If Apple approves your request, it might take more time for the money to come back."),
            ("After you cancel, the free way: merge duplicates.", "In Apple's Photos app, tap Collections, scroll down to Utilities and tap Duplicates. Tap Merge to combine a set; Photos keeps one copy and moves the others to Recently Deleted. If you do not see Duplicates, your iPhone has not found any, or is still searching."),
            ("About Cloudfull, our own app.", "If you want to go through your own videos and photos one by one, that is what Cloudfull does. You keep, share, shrink 4K videos, or delete into a Bin first. Free to start, then $9.99 once, with no subscription. If you pay for our older $1 a month plan, these same steps cancel it. It needs iOS 26. Cloudfull never uploads your photos or videos."),
        ],
        "faq": [
            ("How do I cancel the Cleanup app subscription on my iPhone?", "Open Settings, tap your name, tap Subscriptions, tap Cleanup, then tap Cancel Subscription. These are Apple's steps for every subscription that Apple bills, so they are the same for Cleaner Kit, Swipewipe and AI Cleaner."),
            ("What do these apps list as prices?", "Prices from Apple's US store on December 26, 2026. You may have a different plan. Cleanup: $5.95 to $11.99 a week; its store text also names a lifetime plan with no listed price. Swipewipe: $3.99 to $9.99 a week, or $29.99 a year. AI Cleaner: $6.99 to $11.99 a week, or $34.99 a year. Cleaner Kit: $4.99 to $12.99; its list does not name the period, and its store text says Pro is billed weekly or annually. We did not install or test these apps, so your own plan and price can differ. Your receipt from Apple shows what was purchased."),
            ("Does deleting the app cancel the subscription?", "No. Apple says that if you delete an app, it doesn't automatically cancel in-app subscriptions. Cancel the subscription in Settings > your name > Subscriptions."),
            ("Can I cancel a subscription that a family member pays for?", "No. Apple says you can't cancel a family member's subscription. Ask the family member whose Apple Account appears on the receipt to cancel it."),
            ("What if I cannot find a receipt from Apple?", "Apple says you might've bought the subscription from another company. To find out which company bills you, check your bank or credit card statement, then contact that company to cancel."),
            ("How do I cancel CleanX, Boost Cleaner or Clever Cleaner?", "The steps are the same as for every app that Apple bills: Settings, tap your name, tap Subscriptions, tap the app, then tap Cancel Subscription. In the Subscriptions list, look for the app. Their names in Apple's US store are \"Clean Up Phone Storage: CleanX\", \"Boost Cleaner - Clean Up Smart\" and \"Clever Cleaner: AI CleanUp App\". If the app is not in the list, see the receipt steps above."),
            ("How do I get a refund for a cleaner app?", "Sign in to reportaproblem.apple.com. Tap or click \"I'd like to,\" then choose \"Request a refund.\" Choose the reason, then choose Next. Choose the app, subscription or other item, then choose Submit. Apple says to wait 24 to 48 hours for an update on your request, and that some purchases might be eligible for a refund."),
            ("Is this page from Cleanup, Cleaner Kit, Swipewipe or AI Cleaner?", "No. We make Cloudfull, a different app. We have no connection with these apps or the companies that make them."),
        ],
        "modified": "2026-12-26",
        "updated_text": "Updated December 26, 2026",
        "sources_label": "Apple Support and Apple's US store pages",
        "sources": ["cancelsub", "deleteapps", "refund", "delete", "noduplicates", "storecleanup", "storeswipewipe", "storeaicleaner", "storecleanerkit"],
    },
    {
        "slug": "iphone-cleaner-without-subscription",
        "ct": "cfwas-g12",
        "published": "2026-12-26",
        "link": "iPhone cleaners with a one-time price",
        "title": "iPhone Cleaner Apps Without a Subscription? One-Time Prices",
        "desc": "12 of 50 iPhone cleaner apps list a one-time price and 2 list no purchases (Apple's US store, Dec 26, 2026). See the table and read the period first.",
        "h1": "Which iPhone cleaner apps can you use without a subscription?",
        "lead": "Of the 50 most-rated iPhone photo and storage cleaners that our searches found, 12 list a one-time price, from $9.99 to $49.99, and 2 list no purchases at all (Apple's US store, December 26, 2026). All 12 also list a weekly, monthly or yearly plan, so read the price and the period before you confirm. Apple's own Photos app merges duplicates and costs nothing. We make Cloudfull, a different app: free to start, then $9.99 once, with no subscription. It is $29.99 if the photo library needs Apple's 6 TB plan, and $59.99 if it needs the 12 TB plan. It is in the table too. We have no connection with the other apps, and we did not install or test them.",
        "table": {
            "caption": "Apple Photos, 14 apps from our list of 50, and Cloudfull. Apple Photos and the 2 apps with no purchases first, then lowest one-time price first. Prices read from Apple's US store pages on December 26, 2026.",
            "head": ["App", "One-time price", "Plans it also lists", "US ratings", "Store link"],
            "rows": [
                ["Apple Photos (built in)", "Free. Part of iOS", "None", "Not a store app", "Built in to your iPhone"],
                ["Remo Duplicate Photos Remover", "No purchases listed", "None listed", "13,547", "https://apps.apple.com/us/app/id1066797785"],
                ["Clean Master - Super Cleaner", "No purchases listed", "None listed", "11,363", "https://apps.apple.com/us/app/id1526424201"],
                ["Clean My Phone by Cleaner", "$9.99 and $19.99", "Weekly $4.99; monthly $4.99, $9.99; yearly $14.99", "8,371", "https://apps.apple.com/us/app/id1499634651"],
                ["Cleaner: Free Up Storage Guru", "$9.99 and $19.99", "Weekly $7.99; monthly $2.99; yearly $49.99", "8,191", "https://apps.apple.com/us/app/id1521796505"],
                ["Cloudfull (our app)", "$9.99 ($29.99 or $59.99 for a library that needs Apple's 6 TB or 12 TB plan)", "None for new people (older $1 and $2.99 monthly items are in its store list)", "5", "https://apps.apple.com/us/app/id6816547769"],
                ["Phone Cleaner - Phone clean", "$14.99 and $24.99", "Monthly $4.99; yearly $14.99, $19.99; its store text also names a weekly plan", "13,668", "https://apps.apple.com/us/app/id1465702183"],
                ["Clever Cleaner: AI CleanUp App", "$19.99", "Weekly $6.99; its store page says it is free to use within daily limits", "87,034", "https://apps.apple.com/us/app/id1666645584"],
                ["Slidebox: Photo Cleaner App", "$29.99 and $49.99", "Weekly $1.99, $2.99; yearly $19.99, $29.99", "16,944", "https://apps.apple.com/us/app/id984305203"],
                ["iKit Cleaner: Photos & Storage", "$39.99", "Weekly $6.99, $7.99; yearly $24.99", "8,119", "https://apps.apple.com/us/app/id1571149965"],
                ["Clean Storage: Master Cleaner", "$39.99", "Monthly $9.99; yearly $39.99", "7,965", "https://apps.apple.com/us/app/id6449489581"],
                ["Phone Cleaner - Deep Cleaner", "$47.99", "Weekly $4.99, $5.99; monthly $9.99, $11.99; yearly $29.99, $36.99", "6,197", "https://apps.apple.com/us/app/id1616826837"],
                ["MC - AI Cleaning Specialist", "$49.99", "Weekly $6.99, $9.99; monthly $9.99; yearly $34.99", "15,200", "https://apps.apple.com/us/app/id6448141961"],
                ["Smart Cleaner・Storage Clean Up", "$49.99", "Weekly $3.99, $4.99; monthly $10.99; yearly $19.99, $29.99", "10,449", "https://apps.apple.com/us/app/id1472524442"],
                ["Clean Now：Clean Up Storage", "$49.99", "Weekly $9.99; monthly $19.99; quarterly $7.99; yearly $39.99", "9,707", "https://apps.apple.com/us/app/id1554982665"],
                ["Magic Cleaner & Smart Cleanup", "$49.99", "Weekly $3.49; monthly $5.99, $9.99, $19.99; yearly $14.99, $24.99", "6,934", "https://apps.apple.com/us/app/id1043279586"],
            ],
            "note": "A one-time price here is a listed purchase whose own name says lifetime or a one-time purchase. Purchases whose names do not give a period are not in this table, so an app can sell something once at a price that is not shown here. The store pages that we read show 10 purchases at most, and Apple's list can hold old plans, offers or price tests, so your price can differ. We did not install or test the other apps. We do not know what each purchase unlocks, or whether the two apps with no purchases show ads. Cloudfull's own store list also shows older monthly plans ($1 and $2.99), a $10 one-time item and optional tips. The Cloudfull row is our own price now, not the December 26 reading.",
        },
        "steps": [
            ("The free way first: merge duplicates in Apple Photos.", "In Apple's Photos app, tap Collections, scroll down to Utilities and tap Duplicates. Tap Merge to combine a set; Photos keeps one copy and moves the others to Recently Deleted. If you do not see Duplicates, your iPhone has not found any, or is still searching."),
            ("Open the store link and look under In-App Purchases.", "Each row has an App Store link. Scroll down to In-App Purchases and read the whole list. The store pages that we read show 10 purchases at most, so a plan can be missing."),
            ("Read the price and the period before you confirm.", "A one-time price and a weekly plan can sit in the same list. Look for the word next to each price: week, month, year or lifetime."),
            ("Signed up by mistake? Cancel in Settings.", "Open Settings, tap your name, tap Subscriptions, tap the subscription, then tap Cancel Subscription. Apple says that if there is no Cancel button, or you see an expiration message in red text, the subscription is already canceled."),
            ("About Cloudfull, our own app.", "If you want to go through your own videos and photos one by one, that is what Cloudfull does. You keep, share, shrink 4K videos, or delete into a Bin first. It does not look for duplicates. Free to start, then $9.99 once, with no subscription. It needs iOS 26. Cloudfull never uploads your photos or videos."),
        ],
        "faq": [
            ("Is there a cleaner with no purchases at all?", "Two apps on our list of 50 list no in-app purchases in Apple's US store: Remo Duplicate Photos Remover and Clean Master - Super Cleaner. We did not install them, so we do not know what they unlock or whether they show ads."),
            ("Which is the lowest one-time price?", "Two apps list $9.99 once: Clean My Phone by Cleaner and Cleaner: Free Up Storage Guru. Each also lists $19.99. Cloudfull is $9.99 once for most people, the same as those two."),
            ("Does a one-time price mean there is no subscription?", "No. All 12 apps with a one-time price also list a weekly, monthly or yearly plan. Read the price and the period before you confirm."),
            ("Which one finds duplicates?", "Apple says that, starting with iOS 16, the Photos app detects duplicate photos and videos and places them in the Duplicates album under Utilities. Most of the other apps in the table also say on their store pages that they find duplicates, for example Remo Duplicate Photos Remover and Clever Cleaner. Cloudfull does not look for duplicates or similar photos. We did not test the other apps, so check each store page."),
            ("How did you choose the apps?", "We ran 40 searches in Apple's US store and took the 50 cleaners with the most US ratings. We left out apps that mainly clean email or contacts, and apps that are mainly for security, the battery or a private vault. Another search can find other apps."),
            ("Can these prices change?", "Yes. This page shows one day, December 26, 2026, in US dollars. Open the store link and look under In-App Purchases before you buy."),
        ],
        "modified": "2026-12-26",
        "updated_text": "Updated December 26, 2026",
        "sources_label": "Apple Support and Apple's US store pages",
        "sources": ["cancelsub", "delete", "noduplicates", "storeclever", "storecloudfull"],
    },
    {
        "slug": "swipewipe-alternatives",
        "ct": "cfwas-g13",
        "published": "2026-12-26",
        "link": "Swipewipe alternatives, by price",
        "title": "Swipewipe Alternatives: 4 Apps Like Swipewipe, by Price",
        "desc": "Swipewipe lists $3.99 to $9.99 a week or $29.99 a year in Apple's US store. Compare 5 alternatives by price, from each store page. December 26, 2026.",
        "h1": "Swipewipe alternatives: 4 apps like Swipewipe, and Apple Photos",
        "lead": "Swipewipe lists $3.99 to $9.99 a week and $29.99 a year in Apple's US store (December 26, 2026). If that is not for you: Apple Photos costs nothing, Clever Cleaner says it is free to use within daily limits, Slidebox lists from $1.99 a week, or $29.99 and $49.99 once, CleanMy®Phone lists $36.99 a year, and Cloudfull is free to start, then $9.99 once. Cloudfull is $29.99 if the photo library needs Apple's 6 TB plan, and $59.99 if it needs the 12 TB plan. We make Cloudfull. We have no connection with Swipewipe or the other apps, and we did not test them: what follows comes from each app's own store page or Apple Support.",
        "table": {
            "narrow": True,
            "caption": "Swipewipe and 5 alternatives. Prices read from Apple's US store pages on December 26, 2026. Ratings are US ratings counts.",
            "head": ["App", "Prices it lists", "Needs", "US ratings", "Store link"],
            "rows": [
                ["Swipewipe: Photo Cleaner", "Weekly $3.99 to $9.99; yearly $29.99", "iOS 18.0", "110,413", "https://apps.apple.com/us/app/id1583884012"],
                ["Apple Photos (built in)", "Costs nothing. Part of iOS", "Built in", "Not a store app", "Built in to your iPhone"],
                ["Clever Cleaner: AI CleanUp App", "Free within daily limits (its store page); weekly $6.99; $19.99 once", "iOS 16.0", "87,034", "https://apps.apple.com/us/app/id1666645584"],
                ["Slidebox: Photo Cleaner App", "Once $29.99, $49.99; weekly $1.99, $2.99; yearly $19.99, $29.99", "iOS 15.0", "16,944", "https://apps.apple.com/us/app/id984305203"],
                ["CleanMy®Phone: Cleanup Storage", "Monthly $7.99; yearly $36.99 (older Gemini Photos plans are also listed)", "iOS 17.0", "22,924", "https://apps.apple.com/us/app/id1277110040"],
                ["Cloudfull (our app)", "Free to start, then $9.99 once ($29.99 or $59.99 for a library that needs Apple's 6 TB or 12 TB plan)", "iOS 26.0", "5", "https://apps.apple.com/us/app/id6816547769"],
            ],
            "note": "These are the prices that Apple's US store listed on December 26, 2026. We did not install or test any of these apps, so your own price or plan can differ. The store pages that we read show 10 purchases at most, and Apple's list can hold old plans. Swipewipe also lists two items named \"Swipewipe - Premium\", at $5.99 and $9.99, that do not name a period. Slidebox's store text also names a $4.99 monthly plan and a $49.99 annual plan. Cloudfull's own store list also shows older monthly plans ($1 and $2.99), a $10 one-time item and optional tips. The Cloudfull row is our own price now, not the December 26 reading. CleanMy®Phone also lists an item named \"Unlimited access\", at $34.99, that does not name a period.",
        },
        "steps": [
            ("Apple Photos: part of iOS, costs nothing.", "Apple says the Photos app detects duplicate photos and videos. Open Photos, tap Collections, scroll down to Utilities and tap Duplicates. Tap Merge to combine a set, and the other copies move to Recently Deleted. If you do not see Duplicates, Apple says your iPhone has not identified any, or is still searching. Choose it if you want to remove duplicates and pay nothing."),
            ("Clever Cleaner: $6.99 a week or $19.99 once.", "Its store page says it is free to download and use within generous daily limits, and that Premium is a weekly plan with a 3-day free trial or a one-time lifetime purchase. It says it finds duplicate and similar photos, sorts videos by size and compresses media. Its Swipe mode, left to delete and right to keep, has no daily limit, it says. Choose it if you want a swipe mode and duplicate tools with a free tier."),
            ("Slidebox: from $1.99 a week, or $29.99 or $49.99 once.", "Its store page says you can swipe to delete photos, sort photos into albums with a tap, swipe between duplicate photos to compare them, and undo actions. Its store text names $4.99 monthly and $49.99 annual plans and a one-time purchase that unlocks the full version. It says it offers no free trials for the subscriptions. Choose it if you want to sort photos into albums while you clean."),
            ("CleanMy®Phone: $7.99 a month or $36.99 a year.", "Its store page says it scans your library for blurred photos, old screenshots, large videos and duplicates, compresses videos, and groups photos into categories with AI. It says it works fully on-device. It names a 1-year subscription with a 3-day free trial. Older Gemini Photos plans are also listed. Choose it if you want one app that scans for many kinds of clutter."),
            ("Cloudfull (our app): free to start, then $9.99 once.", "Its store page says it shows the photos and videos already in your camera roll, and you shuffle through them like social media. You keep, share, shrink (4K videos to 1080p) or delete each one, and deletes go into a Bin first. Cloudfull does not look for duplicates or similar photos. It needs iOS 26. Cloudfull never uploads your photos or videos. Choose it if you want to go through your library yourself, one item at a time."),
        ],
        "faq": [
            ("Is Swipewipe free?", "The download is free in Apple's US store. Its list of in-app purchases shows weekly plans from $3.99 to $9.99 and a yearly plan at $29.99 (December 26, 2026). We did not install the app, so we do not know what you can do in it without a plan."),
            ("How much does Swipewipe cost?", "In Apple's US store on December 26, 2026, its list shows weekly plans at $3.99, $4.99, $7.99 and $9.99, and a yearly plan at $29.99. Two items named \"Swipewipe - Premium\", at $5.99 and $9.99, do not name a period. You may be shown only one price. We did not install the app, so check the price inside it."),
            ("Is there a Swipewipe alternative that costs nothing?", "Apple Photos is part of iOS and costs nothing, and it merges duplicates. Clever Cleaner's store page says it is free to download and use within generous daily limits, and that its Swipe mode has no daily limit. It also lists Premium plans, so read its store page."),
            ("Is there one with a one-time price?", "Yes. Slidebox lists $29.99 and $49.99 once, Clever Cleaner lists $19.99 once, and Cloudfull is $9.99 once for most people. Slidebox and Clever Cleaner also list other plans. Cloudfull is free to start, with no subscription. It is $29.99 if your photo library needs Apple's 6 TB plan, and $59.99 if it needs the 12 TB plan."),
            ("What does Swipewipe do that Cloudfull does not?", "Its store page says you can go month by month, see a home screen widget and streaks with its \"On This Day\" feature, see your places on a photo map, bookmark a photo to decide later, and find similar and blurry photos. Cloudfull does not look for duplicate or similar photos. Cloudfull's store page names a daily \"On this date\" reminder, but no map or widget. Cloudfull also counts a daily streak. Swipewipe runs on iOS 18 or later; Cloudfull needs iOS 26. Swipewipe has 110,413 US ratings; Cloudfull has 5."),
            ("How do I cancel Swipewipe?", "These are Apple's steps. In Settings, tap your name. Tap Subscriptions. Tap Swipewipe. Tap Cancel Subscription. If there is no Cancel button, or you see an expiration message in red text, the subscription is already canceled. Apple says deleting the app does not automatically cancel it."),
            ("Is this page from Swipewipe?", "No. We make Cloudfull. We have no connection with Swipewipe or MWM, the company named as its seller in the App Store."),
        ],
        "modified": "2026-12-26",
        "updated_text": "Updated December 26, 2026",
        "sources_label": "Apple Support, MacPaw Support and Apple's US store pages",
        "sources": ["cancelsub", "deleteapps", "delete", "noduplicates", "geminimove", "storeswipewipe", "storeclever", "storeslidebox", "storecleanmyphone", "storecloudfull"],
    },
    {'slug': 'is-iphone-cleaner-app-free',
     'ct': 'cfwas-g14',
     'published': '2026-12-26',
     'link': 'Are iPhone cleaner apps free?',
     'title': "Is the Cleanup App Free? What 12 iPhone Cleaner Apps Charge",
     'desc': 'All 50 iPhone cleaner apps on our list cost $0 to download; 48 list in-app purchases. See what 12 charge and '
             'say about free use (US store, Dec 26, 2026).',
     'h1': 'Are iPhone cleaner apps free?',
     'lead': 'All 50 apps on our list, the most-rated iPhone photo and storage cleaners that our searches found, cost $0 '
             "to download in Apple's US store, and 48 of them list in-app purchases (December 26, 2026). A $0 download "
             'does not mean that the app works without a plan. We did not install the apps, so we report what each store '
             "page lists and says. Apple's own Photos app merges duplicates and costs nothing. We make Cloudfull, a "
             'different app: $0 to download and free to start, then $9.99 once. It is $29.99 if the photo library needs '
             "Apple's 6 TB plan, and $59.99 if it needs the 12 TB plan. We have no "
             'connection with the other apps.',
     'table': {'caption': 'Apple Photos, 12 apps from our list of 50, and Cloudfull. The 12 are the 10 apps with the most '
                          'US ratings plus Slidebox and CleanMy®Phone, which people ask about by name. The title counts '
                          "the 12 apps, not Apple Photos or Cloudfull. Prices and store text read from Apple's US store on "
                          'December 26, 2026.',
               'head': ['App',
                        'Price to download',
                        'What its purchase list shows',
                        'What its store text says about free use',
                        'US ratings',
                        'Store link'],
               'rows': [['Apple Photos (built in)',
                         'Costs nothing. Part of iOS',
                         'None',
                         'Not a store app',
                         'Not a store app',
                         'Built in to your iPhone'],
                        ['Cleanup: Phone Storage Cleaner',
                         '$0',
                         'Weekly $5.95 to $11.99; its store text also names a lifetime plan and an annual plan with no listed '
                         'price',
                         '"Cleanup’s free trial allows you unlimited access to all features for the duration of 7 days."',
                         '799,697',
                         'https://apps.apple.com/us/app/id1510944943'],
                        ['Cleaner Kit - Clean Up Storage',
                         '$0',
                         '$4.99 to $12.99 in its list; its list does not name the period; its store text says Pro is '
                         'billed weekly or annually',
                         '"Downloading is free, and so is deleting, up to a limit."',
                         '360,601',
                         'https://apps.apple.com/us/app/id1194582243'],
                        ['AI Cleaner: Clean Up Storage',
                         '$0',
                         'Weekly $6.99 to $11.99; Yearly $34.99',
                         'Nothing about free use',
                         '211,604',
                         'https://apps.apple.com/us/app/id6448330325'],
                        ['Swipewipe: Photo Cleaner',
                         '$0',
                         'Weekly $3.99 to $9.99; Yearly $29.99; also 2 items that do not name a period',
                         'Nothing about free use',
                         '110,413',
                         'https://apps.apple.com/us/app/id1583884012'],
                        ['Clever Cleaner: AI CleanUp App',
                         '$0',
                         'Weekly $6.99; One-time $19.99',
                         '"Clever Cleaner is free to download and use within generous daily limits."',
                         '87,034',
                         'https://apps.apple.com/us/app/id1666645584'],
                        ['Phone Storage Cleaner: Free up',
                         '$0',
                         'Weekly $4.99 to $7.99; Yearly $39.99; also 4 items that do not name a period',
                         '"Download Free Up and try seamless phone cleaning for free."',
                         '74,257',
                         'https://apps.apple.com/us/app/id6449484412'],
                        ['Boost Cleaner - Clean Up Smart',
                         '$0',
                         'Weekly $5.99, $6.99; Monthly $9.99, $12.99; Yearly $34.99 to $49.99; also 1 item that does not '
                         'name a period',
                         'Nothing about free use',
                         '67,128',
                         'https://apps.apple.com/us/app/id1475887456'],
                        ['AI Phone Cleaner & Manager',
                         '$0',
                         'Weekly $4.99; Yearly $29.99; also 8 items that do not name a period',
                         'Its store text calls the app Content Manager: "Content Manager is free to download. Premium features are available with a weekly or yearly auto-renewable subscription."',
                         '60,656',
                         'https://apps.apple.com/us/app/id1541639300'],
                        ['Clean Up Phone Storage: CleanX',
                         '$0',
                         'Weekly $4.99 to $9.99; Yearly $39.99; also 3 items that do not name a period',
                         'Only a general line in its subscription text, about "a free trial period, if offered"',
                         '34,031',
                         'https://apps.apple.com/us/app/id1575903244'],
                        ['Phone Cleaner・Clean Up Storage',
                         '$0',
                         'Weekly $3.99, $6.99; Monthly $9.99; Yearly $34.99; also 6 items that do not name a period; its '
                         'store text also names a lifetime purchase with no listed price',
                         '"Weekly Subscription with 3-day trial"',
                         '24,212',
                         'https://apps.apple.com/us/app/id1287969142'],
                        ['CleanMy®Phone: Cleanup Storage',
                         '$0',
                         'Monthly $2.99 to $7.99; Yearly $19.99 to $39.99; also 1 item that does not name a period; some '
                         'of its plans are older Gemini Photos plans',
                         '"The app has a 1-year subscription with a free trial option that allows unlimited access to all '
                         'features for three days."',
                         '22,924',
                         'https://apps.apple.com/us/app/id1277110040'],
                        ['Slidebox: Photo Cleaner App',
                         '$0',
                         'Weekly $1.99, $2.99; Yearly $19.99, $29.99; One-time $29.99, $49.99; also 2 items that do not '
                         'name a period',
                         '"Slidebox does not offer free trials for these subscriptions."',
                         '16,944',
                         'https://apps.apple.com/us/app/id984305203'],
                        ['Cloudfull (our app)',
                         '$0',
                         "Free to start, then $9.99 once ($29.99 or $59.99 for a library that needs Apple's 6 TB or 12 TB plan). "
                         'Older items in its store list: $1 and $2.99 monthly, $10 once, and tips of $1, $10 and $100.',
                         'Our own app: free to use at first. The price screen comes after you first empty the Bin, or 48 '
                         'hours after first use.',
                         '5',
                         'https://apps.apple.com/us/app/id6816547769']],
               'note': "Price to download is the price in Apple's store lookup. The purchase list shows the in-app "
                       'purchases whose own names state a period, as Apple listed them, and counts the items that do not '
                       "name one. The store pages that we read show 10 purchases at most, and Apple's list can hold old "
                       'plans, offers or price tests, so your price can differ. The store text column is '
                       "copied from the app's store text, or says that we found nothing about free use. It is not a "
                       'promise about what the app does. We did not install or test any of these apps. We ran 40 searches '
                       "in Apple's US store and took the 50 cleaners with the most US ratings. We left out apps that "
                       'mainly clean email or contacts, and apps that are mainly for security, the battery or a private '
                       "vault. Another search can find other apps. Cloudfull's own store list also shows older monthly "
                       'plans ($1 and $2.99), a $10 one-time item and optional tips. The Cloudfull row is our own price '
                       'now, not the December 26 reading.'},
     'steps': [('See what an app will cost before you pay: open its store link.',
                'Each row has an App Store link. Scroll down to In-App Purchases and read the whole list. Read the price '
                'and the period next to it (week, month, year or lifetime) before you confirm. The store pages that we '
                'read show 10 purchases at most, so a plan can be missing.'),
               ('In a free trial? Cancel at least 24 hours before it ends.',
                'Apple says that if you signed up for a trial and you do not want to renew it, you cancel it at least 24 '
                'hours before the trial ends.'),
               ('To cancel: Settings, your name, Subscriptions.',
                'Tap the app, then tap Cancel Subscription. You might need to scroll down to find the button. Apple says '
                'that deleting an app does not automatically cancel its in-app subscriptions.'),
               ('The free way: merge duplicates in Apple Photos.',
                "In Apple's Photos app, tap Collections, scroll down to Utilities and tap Duplicates. Tap Merge to combine "
                'a set; Photos keeps one copy and moves the others to Recently Deleted. If you do not see Duplicates, your '
                'iPhone has not found any, or is still searching.'),
               ('About Cloudfull, our own app.',
                'We make Cloudfull, a different app. It shows your own photos and videos one by one, and you keep, share, '
                'shrink (4K videos) or delete each one. It does not look for duplicates. $0 to download and free to start, '
                'then $9.99 once. Our own store list also shows older monthly plans ($1 and $2.99), a $10 one-time '
                'item and optional tips. It needs iOS 26. Cloudfull never uploads your photos or videos.')],
     'faq': [('Is the Cleanup app free?',
              "The download is $0 in Apple's US store (December 26, 2026). Its list shows weekly plans from $5.95 to "
              '$11.99, and its store text names a lifetime plan and an annual plan with no listed price. Its store text says: "Cleanup’s free '
              'trial allows you unlimited access to all features for the duration of 7 days." It also says: "Your account will be automatically charged for renewal, based on the '
              'annual subscription plan, within 24 hours before the end of the 7 days free trial period." We did not install the app, '
              'so we do not know what you can do in it without a plan.'),
             ('Is AI Cleaner free?',
              "The download is $0 in Apple's US store (December 26, 2026). Its list shows weekly plans from $6.99 to "
              '$11.99 and a yearly plan at $34.99. Two items in its list are named "1 Week Plan - Get 3 Days Free" and "1 '
              'Week - 7 Days Free Trial". Its store text says nothing about free use. We did not install the app, so we do '
              'not know what you can do in it without a plan.'),
             ('Is Cleaner Kit free?',
              'The download is $0 in Apple\'s US store (December 26, 2026). Its store text says: "Downloading is free, and '
              'so is deleting, up to a limit." It also says: "Pro removes the limit, and some plans start with a 3-day '
              'free trial." Its list shows 10 purchases from $4.99 to $12.99 that do not name a period. We did not install '
              'the app, so we do not know where its limit is.'),
             ('Is Clever Cleaner really free?',
              'Its store text says: "Clever Cleaner is free to download and use within generous daily limits." It also '
              'says: "To remove the limits, choose one of the Premium options: a weekly plan with a 3-day free trial or a '
              'one-time lifetime purchase." Its list shows a weekly plan at $6.99 and a lifetime plan at $19.99 (December '
              '26, 2026). We did not install the app, so we cannot say how the limits work in use.'),
             ('Is Slidebox free?',
              'The download is $0 in Apple\'s US store (December 26, 2026). Its store text says: "Slidebox does not offer '
              'free trials for these subscriptions." Its list shows weekly plans at $1.99 and $2.99, yearly plans at '
              '$19.99 and $29.99, and lifetime purchases at $29.99 and $49.99. We did not install the app, so we do not '
              'know what you can do in it without a plan.'),
             ('Is there a free iPhone cleaner?',
              "Apple's Photos app costs nothing and merges duplicates. Two apps on our list of 50 list no in-app purchases "
              "in Apple's US store: Remo Duplicate Photos Remover and Clean Master - Super Cleaner. Clever Cleaner's store "
              'text says it is free to download and use within generous daily limits. We did not install or test any of '
              'these apps, so we do not know what each one does without a plan.'),
             ('Does Apple have a free iPhone cleaner?',
              "Apple's support pages describe two tools that are built in to iOS. The Photos app detects duplicate photos "
              'and videos and places them in the Duplicates album under Utilities. In Settings, tap General, then tap '
              'iPhone Storage to see recommendations and a list of apps with their storage usage. Apple says your device '
              'might offer recommendations for optimizing storage.'),
             ('Is this page from one of these apps?',
              'No. We make Cloudfull, a different app. We have no connection with these apps or the companies that make '
              'them.')],
     'modified': '2026-12-26',
     'updated_text': 'Updated December 26, 2026',
     'sources_label': "Apple Support, MacPaw Support and Apple's US store pages",
     'sources': ['cancelsub',
                 'deleteapps',
                 'noduplicates',
                 'delete',
                 'phonestorage',
                 'geminimove',
                 'storecleanup',
                 'storecleanerkit',
                 'storeaicleaner',
                 'storeswipewipe',
                 'storeclever',
                 'storefreeup',
                 'storeboost',
                 'storephonecleanerstorage',
                 'storeaiphone',
                 'storecleanx',
                 'storecleanmyphone',
                 'storeslidebox',
                 'storecloudfull']},
    {'slug': 'delete-app-before-free-trial-ends',
     'ct': 'cfwas-g15',
     'published': '2026-12-26',
     'link': 'Delete an app before the free trial ends?',
     'title': "Delete an iPhone App Before the Trial Ends: Are You Charged?",
     'desc': 'Apple says deleting an app does not automatically cancel its subscription. Cancel at least 24 hours before '
             'the trial ends. Steps; trial lengths of 5 apps.',
     'h1': 'If you delete an app before the free trial ends, will you be charged?',
     'lead': "Apple says that if you delete an app, it doesn't "
             'automatically cancel in-app subscriptions. So the trial can still renew, and you can still be charged. To '
             'stop that, cancel the subscription at least 24 hours before the trial ends. Open Settings, tap your name, '
             'tap Subscriptions, tap the app, then tap Cancel Subscription. We make Cloudfull, an iPhone photo app. It has '
             'no free trial for new people. If you started our trial before, or pay $1 a month, the same steps cancel '
             'it. We have no connection with the apps named on this '
             'page, and we did not install or test them.',
     'table': {'narrow': True,
               'caption': 'Trial lengths that 6 apps from our list of 50 name on their store page or in their purchase '
                          "list, and Cloudfull. Read from Apple's US store pages on December 26, 2026.",
               'head': ['App', 'Trial that its store page or purchase list names', 'Store link'],
               'rows': [['Cleanup: Phone Storage Cleaner',
                         'Its store text says: "Cleanup’s free trial allows you unlimited access to all features for the '
                         'duration of 7 days. Your account will be automatically charged for renewal, based on the annual '
                         'subscription plan, within 24 hours before the end of the 7 days free trial period."',
                         'https://apps.apple.com/us/app/id1510944943'],
                        ['Cleaner Kit - Clean Up Storage',
                         'Its store text says: "Pro removes the limit, and some plans start with a 3-day free trial."',
                         'https://apps.apple.com/us/app/id1194582243'],
                        ['AI Cleaner: Clean Up Storage',
                         'Its purchase list names "1 Week Plan - Get 3 Days Free" and "1 Week - 7 Days Free Trial"',
                         'https://apps.apple.com/us/app/id6448330325'],
                        ['Swipewipe: Photo Cleaner', 'No length named', 'https://apps.apple.com/us/app/id1583884012'],
                        ['Clever Cleaner: AI CleanUp App',
                         'Its store text says: "Payment for the weekly plan will be charged to your Apple ID account at the '
                         'end of the 3-day free trial unless the trial is canceled at least 24 hours before it ends."',
                         'https://apps.apple.com/us/app/id1666645584'],
                        ['CleanMy®Phone: Cleanup Storage',
                         'Its store text says: "The app has a 1-year subscription with a free trial option that allows '
                         'unlimited access to all features for three days. Your account will be charged for renewal, per '
                         'your subscription plan, within 24 hours before the end of the 3-day trial period."',
                         'https://apps.apple.com/us/app/id1277110040'],
                        ['Cloudfull (our app)',
                         'Our own app: no free trial for new people. Free to start, then $9.99 once',
                         'https://apps.apple.com/us/app/id6816547769']],
               'note': "Each cell is copied from the app's store text or is a purchase name copied from its list. "
                       "5 of the 6 apps name a trial length; Swipewipe's store text and list name none. A trial can differ "
                       'by plan or offer, and the store pages that we read show 10 purchases at most. We did not install '
                       'or test any of these apps, so we do not know what you see when you sign up. The Cloudfull row is '
                       'our own price now, not the December 26 reading.'},
     'steps': [('Open your subscriptions.', 'On your iPhone, open Settings, then tap your name. Tap Subscriptions.'),
               ('Tap the app, then Cancel Subscription.',
                'You might need to scroll down to find the Cancel Subscription button.'),
               ('No Cancel button?',
                'Apple says that if there is no Cancel button, or you see an expiration message in red text, the '
                'subscription is already canceled.'),
               ('In a free trial? Cancel at least 24 hours before it ends.',
                'Apple says that if you signed up for a trial and you do not want to renew it, you cancel it at least 24 '
                'hours before the trial ends.'),
               ('Then you can delete the app.',
                "Apple says to cancel any in-app subscriptions that you don't need before you delete an app, because "
                "deleting it doesn't automatically cancel them. To delete the app, touch and hold it, tap Remove App, tap "
                'Delete App, then tap Delete to confirm.'),
               ('The app is not in the list?',
                'Search your email for "receipt from Apple" or "invoice from Apple". On the receipt, check which Apple '
                "Account was used. If it is a family member's account, Apple says that person must cancel it, because you "
                "cannot cancel a family member's subscription. If it is another Apple Account of yours, sign in to that "
                'account to cancel.'),
               ('Already charged? Ask for a refund.',
                'Sign in to reportaproblem.apple.com. Tap or click "I\'d like to," then choose "Request a refund." Choose '
                'the reason, then choose Next. Choose the app, subscription or other item, then choose Submit. Apple says '
                'to wait 24 to 48 hours for an update on your request. Apple says some purchases might be eligible for a '
                'refund. If Apple approves your request, it might take more time for the money to come back.'),
               ('About Cloudfull, our own app.',
                'We make Cloudfull, so this page also covers us. It is free to start, then $9.99 once, with no free trial '
                'for new people. If you have our older trial or $1 a month plan, cancel it with the same steps: '
                'Settings, your name, Subscriptions, Cloudfull, Cancel Subscription. It shows your own photos and videos one by one, and you keep, share, '
                'shrink (4K videos) or delete each one. It needs iOS 26. Cloudfull never uploads your photos or videos.')],
     'faq': [('Can you cancel a free trial and not get charged?',
              'Apple says that if you signed up for a trial and you do not want to renew it, you cancel it at least 24 '
              'hours before the trial ends. Open Settings, tap your name, tap Subscriptions, tap the app, then tap Cancel '
              "Subscription. That is all that Apple's page says about trials, so we do not promise more."),
             ('I deleted the app. Is my subscription still active?',
              "It can be. Apple says that if you delete an app, it doesn't automatically cancel in-app subscriptions. To "
              'check, open Settings, tap your name, then tap Subscriptions. If the app is in the list, tap it. If there is '
              'no Cancel button, or you see an expiration message in red text, the subscription is already canceled.'),
             ('How do I cancel the Cleanup app free trial?',
              'Open Settings, tap your name, tap Subscriptions, tap the app, then tap Cancel Subscription. In the '
              "Subscriptions list, look for the app's name. The steps are the same for Cleaner Kit, Swipewipe and AI "
              "Cleaner. Cleanup's store text names a 7-day free trial, so cancel at least 24 hours before those 7 days end."),
             ('How long is the Swipewipe free trial?',
              'The US store page that we read on December 26, 2026 names no trial length for Swipewipe. Neither its store '
              'text nor its list of purchases names one. We did not install the app, so we do not know the length.'),
             ('Can I cancel a cleaner app after the free trial?',
              'The steps are the same at any time: Settings, your name, Subscriptions, the app, Cancel Subscription. '
              "Apple's cancel page does not say what happens to a charge that was already made. If you were charged, Apple "
              'says some purchases might be eligible for a refund: sign in to reportaproblem.apple.com, choose "I\'d like '
              'to," then "Request a refund."'),
             ('What if I was already charged?',
              'Sign in to reportaproblem.apple.com. Tap or click "I\'d like to," then choose "Request a refund." Choose '
              'the reason, then choose Next. Choose the app, subscription or other item, then choose Submit. Apple says to '
              'wait 24 to 48 hours for an update on your request. Apple says some purchases might be eligible for a '
              'refund. If Apple approves your request, it might take more time for the money to come back.'),
             ('Is this page from one of these apps?',
              'No. We make Cloudfull, a different app. We have no connection with these apps or the companies that make '
              'them.')],
     'modified': '2026-12-26',
     'updated_text': 'Updated December 26, 2026',
     'sources_label': "Apple Support and Apple's US store pages",
     'sources': ['cancelsub',
                 'deleteapps',
                 'refund',
                 'storecleanup',
                 'storecleanerkit',
                 'storeaicleaner',
                 'storeswipewipe',
                 'storeclever',
                 'storecleanmyphone',
                 'storecloudfull']},
    {'slug': 'swipe-to-delete-photos-apps',
     'ct': 'cfwas-g16',
     'published': '2026-12-26',
     'link': 'Swipe to delete photos: apps by price',
     'title': "Swipe to Delete Photos on iPhone: 9 Apps Compared by Price",
     'desc': 'Of 50 iPhone cleaner apps, the 8 most-rated whose store pages say you swipe to keep, delete or sort photos, by '
             'listed price, plus Cloudfull (Dec 26, 2026).',
     'h1': 'Which iPhone apps let you swipe to delete photos?',
     'lead': 'Cleaner Kit, AI Cleaner, Swipewipe and Clever Cleaner are the four most-rated of the 8 swipe apps below. Of the 50 '
             'most-rated iPhone photo and storage cleaners that our searches found, 22 use the word swipe in '
             'their store text. The table shows the 8 with the most US ratings that say you swipe to keep, delete or sort '
             "photos (Apple's US store, December 26, 2026). Those four list these lowest prices: Cleaner "
             'Kit $4.99 (its list does not name the period), AI Cleaner $6.99 a week, Swipewipe $3.99 a week and Clever '
             'Cleaner $6.99 a week. Two of the 8 list a one-time price: Clever Cleaner at $19.99 and Slidebox at $29.99 '
             "and $49.99. Clever Cleaner's store text says it is free to download and use within generous daily limits, "
             'and that Swipe has no daily limit. We make Cloudfull, which works a different way: you scroll your own '
             'photos and videos like a feed and tap keep, share, shrink or delete. It is free to start, then $9.99 once. '
             "It is $29.99 if the photo library needs Apple's 6 TB plan, and $59.99 if it needs the 12 TB plan. We "
             'have no connection with the other apps, and we did not install or test them.',
     'table': {'caption': '8 apps from our list of 50, and Cloudfull: 9 apps in all, the number in the title. The 8 are '
                          'the ones with the most US ratings whose store text says that you swipe to keep, delete or sort '
                          "photos. Prices read from Apple's US store pages on December 26, 2026.",
               'head': ['App',
                        'What its store page says about swiping',
                        'Prices it lists',
                        'Needs',
                        'US ratings',
                        'Store link'],
               'rows': [['Cleaner Kit - Clean Up Storage',
                         '"Cleaner Kit lets you sort your camera roll with swipes: right to keep, left to archive."',
                         '$4.99 to $12.99 in its list; its list does not name the period; its store text says Pro is '
                         'billed weekly or annually',
                         'iOS 16.0',
                         '360,601',
                         'https://apps.apple.com/us/app/id1194582243'],
                        ['AI Cleaner: Clean Up Storage',
                         '"Scroll through your photos and videos one by one, and decide what to keep or delete with a '
                         'simple swipe."',
                         'Weekly $6.99 to $11.99; Yearly $34.99',
                         'iOS 16.0',
                         '211,604',
                         'https://apps.apple.com/us/app/id6448330325'],
                        ['Swipewipe: Photo Cleaner',
                         '"Decide what to keep and what to delete with a simple swipe."',
                         'Weekly $3.99 to $9.99; Yearly $29.99; also 2 items that do not name a period',
                         'iOS 18.0',
                         '110,413',
                         'https://apps.apple.com/us/app/id1583884012'],
                        ['Clever Cleaner: AI CleanUp App',
                         '"Swipe left to delete, right to keep."',
                         'Weekly $6.99; One-time $19.99',
                         'iOS 16.0',
                         '87,034',
                         'https://apps.apple.com/us/app/id1666645584'],
                        ['AI Phone Cleaner & Manager',
                         '"Swipe through your library: keep, mark for removal, or skip and decide later"',
                         'Weekly $4.99; Yearly $29.99; also 8 items that do not name a period',
                         'iOS 16.4',
                         '60,656',
                         'https://apps.apple.com/us/app/id1541639300'],
                        ['Clean Up Phone Storage: CleanX',
                         '"Swipe through photos to quickly decide what to keep and what to remove without spending hours '
                         'scrolling through your camera roll."',
                         'Weekly $4.99 to $9.99; Yearly $39.99; also 3 items that do not name a period',
                         'iOS 16',
                         '34,031',
                         'https://apps.apple.com/us/app/id1575903244'],
                        ['Phone Cleaner for iPhone, iPad',
                         '"The Phone Cleaner presents one photo or video at a time, simply swipe to keep or delete."',
                         'Weekly $3.99, $5.99; Monthly $2.99; Yearly $19.99, $29.99; also 1 item that does not name a '
                         'period',
                         'iOS 16.0',
                         '21,693',
                         'https://apps.apple.com/us/app/id1343754771'],
                        ['Slidebox: Photo Cleaner App',
                         '"Easily remove unwanted pics with a simple swipe, freeing up storage instantly."',
                         'Weekly $1.99, $2.99; Yearly $19.99, $29.99; One-time $29.99, $49.99; also 2 items that do not '
                         'name a period',
                         'iOS 15.0',
                         '16,944',
                         'https://apps.apple.com/us/app/id984305203'],
                        ['Cloudfull (our app)',
                         '"Shuffle through your library like you would social media."',
                         "Free to start, then $9.99 once ($29.99 or $59.99 for a library that needs Apple's 6 TB or 12 TB plan). "
                         'Older items in its store list: $1 and $2.99 monthly, $10 once, and tips of $1, $10 and $100.',
                         'iOS 26.0',
                         '5',
                         'https://apps.apple.com/us/app/id6816547769']],
               'note': "Each swiping cell is a sentence copied from the app's store text. The prices come from the in-app "
                       'purchases whose own names state a period, as Apple listed them; items that do not name a period '
                       "are counted. The store pages that we read show 10 purchases at most, and Apple's list can hold old "
                       'plans, offers or price tests, so your price can differ. Needs is the lowest iOS version that the '
                       'store page names. We did not install or test any of these apps, so we do not know how a swipe '
                       "works in each one. Cloudfull's own store list also shows older monthly plans ($1 and $2.99), a $10 "
                       'one-time item and optional tips. The Cloudfull row is our own price now, not the December 26 '
                       'reading.'},
     'steps': [('Choose by price: read the period before you confirm.',
                'Open the store link, scroll down to In-App Purchases and read the whole list. A weekly, a yearly and a '
                'one-time price can sit in the same list. Look for the word next to each price: week, month, year or '
                'lifetime. The store pages that we read show 10 purchases at most.'),
               ("In Apple's Photos app, a delete goes to Recently Deleted for 30 days.",
                'Apple says that when you delete photos and videos, they go to your Recently Deleted album for 30 days. '
                "After 30 days, they're permanently deleted. That is what Apple says about the Photos app. We did not test "
                'what each swipe app does, so check the app.'),
               ('With iCloud Photos on, a delete goes further.',
                'Apple says that when you use iCloud Photos and delete a photo or video on one device, it gets deleted on '
                "all other devices where you're signed in with the same Apple Account, and from iCloud."),
               ('The free way: merge duplicates in Apple Photos.',
                "In Apple's Photos app, tap Collections, scroll down to Utilities and tap Duplicates. Tap Merge to combine "
                'a set; Photos keeps one copy and moves the others to Recently Deleted. If you do not see Duplicates, your '
                'iPhone has not found any, or is still searching.'),
               ('About Cloudfull, our own app.',
                'We make Cloudfull, so we sell a rival to the apps in this table. It shows the photos and videos already '
                'in your camera roll, and you shuffle through them like social media. You keep, share, shrink (4K videos '
                'to 1080p) or delete each one, and deletes go into a Bin first. It does not look for duplicates or similar '
                'photos. Free to start, then $9.99 once, with no subscription. It needs iOS 26. Cloudfull never uploads your photos '
                'or videos.')],
     'faq': [('Is there a free swipe to delete photos app?',
              "Apple's Photos app costs nothing. Apple's steps to delete one photo there are: select it, tap the Trash "
              "button, then tap Delete Photo. In our table, Clever Cleaner's store text says it is free to "
              "download and use within generous daily limits, and that Swipe has no daily limit. Cleaner Kit's store text "
              'says: "Downloading is free, and so is deleting, up to a limit." Outside our table, the store text of Picnic: '
              'Clean Up Storage names "100 free swipes every day", and its list shows weekly plans from $4.99 to $7.99, a '
              'monthly plan at $9.99 and yearly plans from $19.99 to $39.99 (December 26, 2026). We did not install or '
              'test these apps, so we do not know how the limits work.'),
             ('Which swipe app has a one-time price?',
              'Clever Cleaner lists $19.99 once, and Slidebox lists $29.99 and $49.99 once (December 26, 2026). Both also '
              'list weekly plans. Cloudfull is $9.99 once for most people. The other apps in the table list '
              'no one-time price in the purchase names that we read.'),
             ('Do I lose a photo for good when I swipe to delete?',
              "Not at once in Apple's Photos app: deleted photos and videos go to your Recently Deleted album for 30 days, "
              "and after 30 days they're permanently deleted. With iCloud Photos on, the delete also reaches your other "
              'devices and iCloud. We did not test what each swipe app does, so check the app. In Cloudfull, deletes go '
              'into a Bin first.'),
             ('Can I swipe to delete videos too?',
              'Three store pages in our table say so. AI Cleaner: "Scroll through your photos and videos one by one, and '
              'decide what to keep or delete with a simple swipe." Clever Cleaner: "go through photos, videos, '
              'screenshots, and Live Photos one by one." Phone Cleaner for iPhone, iPad: "The Phone Cleaner presents one '
              'photo or video at a time, simply swipe to keep or delete." Cloudfull shows videos and photos.'),
             ('How did you choose the apps?',
              'From our list of 50, we kept the apps whose store text says that you swipe to keep, delete or sort photos, '
              "and took the 8 with the most US ratings. We ran 40 searches in Apple's US store and took the 50 cleaners "
              'with the most US ratings. We left out apps that mainly clean email or contacts, and apps that are mainly '
              'for security, the battery or a private vault. Another search can find other apps.'),
             ('Is this page from one of these apps?',
              'No. We make Cloudfull, a different app. We have no connection with these apps or the companies that make '
              'them.')],
     'modified': '2026-12-26',
     'updated_text': 'Updated December 26, 2026',
     'sources_label': "Apple Support and Apple's US store pages",
     'sources': ['delete',
                 'noduplicates',
                 'storecleanerkit',
                 'storeaicleaner',
                 'storeswipewipe',
                 'storeclever',
                 'storeaiphone',
                 'storecleanx',
                 'storephonecleaner',
                 'storeslidebox',
                 'storepicnic',
                 'storecloudfull']},
    {
        "slug": "add-photos-to-photo-frame-from-iphone",
        "ct": "cfwas-g17",
        "published": "2026-12-26",
        "link": "Add photos to a photo frame",
        "title": "Add Photos From iPhone to an Aura, Frameo or Skylight Frame",
        "desc": "Two ways to add photos from iPhone to an Aura, Frameo or Skylight frame: Share for one photo, or the frame's app for many. What each help page says.",
        "h1": "How do I add photos from my iPhone to an Aura, Frameo or Skylight frame?",
        "lead": "There are two ways. For one photo now, tap the Share button on the photo and choose the frame's app (for Skylight, Mail to your Skylight email address). For many photos, make one album on your iPhone. Aura's help page says its app can add the whole album, and Frameo's help page says its app lets you open an album on your phone and pick photos from it. The Skylight page that we read names the camera roll, not albums. Aura's help page says the Share Sheet suits a few files, and to use the Aura Frames app to upload more than 10 files at the same time. Frameo's help page says you can send up to 10 photos at once, or up to 100 with Frameo+ or Frameo Premium. We make Cloudfull, an iPhone app that plays your own camera roll as a feed, with a Share button and an Album button on each photo and video: free to start, then $9.99 once. We have no connection with Aura, Frameo or Skylight, and we did not test Cloudfull with a real frame.",
        "table": {
            "narrow": True,
            "caption": "Aura, Frameo and Skylight: what each help page says about the two ways to get photos onto the frame. Help pages read on December 26, 2026.",
            "head": ["Frame app", "Way 1, one photo now: the Share button", "Way 2, many photos: the frame's app", "Limit that its help page names", "Help page"],
            "rows": [
                ["Aura", "Share Sheet: select the Aura app icon, choose the frames, confirm with \"send\"", "Upload entire albums from your device. Auto-Add keeps an album in sync with the frame", "Share Sheet: use the Aura Frames app to upload more than 10 files at the same time; Live photos (iOS) can not be uploaded this way. The albums page names no number limit", "How do I add & remove albums on my frame?; Using the Share Sheet; Frame displaying photos / videos that I never added"],
                ["Frameo", "Use the Share button and find the Frameo app among the other apps", "Pick photos in the app (on an iPhone, the Album button switches between your photo albums)", "Up to 10 photos at once; up to 100 with Frameo+ or Frameo Premium; videos one at a time", "How to Share Photos From Third-Party Apps; How to Switch Between Albums in the App; How to Send Multiple Photos at Once"],
                ["Skylight", "Send the photo as an attachment to an email, to your Skylight email address", "In the Skylight Mobile App, tap Add, select your Skylight, then Pick from gallery to choose photos from your camera roll", "The pages that we read name no limit", "How do I email photos to Skylight?; How do I send photos or videos from the mobile app?"],
            ],
            "note": "Each cell comes from the help page named in the last column, read on December 26, 2026. Help pages change, and what you see in a frame's app can differ. We did not install or test these apps, and we did not test Cloudfull with a real frame. Cloudfull is not in this table because it is not a frame app.",
        },
        "steps": [
            ("Before you start: set up the frame's app.", "Set up your frame and its app on your iPhone first, with the maker's own setup guide. We did not read the setup guides. Aura's Share Sheet page says you must have the Aura app installed on your device, be logged in, and have granted the app access to your gallery. Skylight's page says you may need to grant the Skylight Mobile App access to your camera roll. Frameo's page says to find the Frameo app among the other apps on the share sheet, so the Frameo app must be on your iPhone."),
            ("One photo now: tap Share in Apple's Photos app.", "Apple's steps: open the photo or video, tap the share icon, then choose a sharing option such as Mail, Messages, or AirDrop. For Aura, its Share Sheet page says: \"we strongly encourage uploading photos and videos directly from the Aura app\". It also says to select the Aura app icon, choose the frame(s) that you want to send the photos/videos to, and confirm with \"send\". It says you can upload individual files from your gallery to your frame \"without opening the Aura Frames app\", and that Live photos (iOS) can not be uploaded using the Share Sheet. For Frameo, its page says to use the Share button, then \"Find the Frameo app among the other apps that also allow sharing, and simply tap it.\" It says the photo then opens in the Frameo app, ready to be sent, and you go through the send process and tap the Send photo button. It says you can share up to 10 photos at once, and videos are limited to 1 at a time. For Skylight, its page says you can send photos to Skylight as an attachment to an email, to your Skylight email address. It also says: \"The frame does not recognize text, it only recognizes photos, so adding a subject or text in the body does not matter as the frame will not see it.\" We did not test any of this with a real frame."),
            ("Many photos: make an album in Photos.", "Apple's steps: go to the Photos app, tap Collections, tap Albums, then tap the Add button. Tap New Album, then name the album, add photos, and choose a key photo to represent the album. Tap Create. Aura's page says its app does not support creating new albums, so make the album in Photos."),
            ("Add the photos you love to the album.", "Apple's steps: in Photos, tap Collections, then tap Albums. Tap an album to open it, tap the More button, then tap Add Photos. Select the photos or videos you want to add to the album. Apple also says you can tap Library, tap Select, tap the items, tap the More button, tap Add To, then tap Album."),
            ("Aura: add the album and turn on Auto-Add.", "Aura's page says to tap the three lines in the top left corner of the app to select your frame, then tap the yellow \"Add Photos\" button. Tap \"Camera Roll\" at the top, choose the album, then tap \"Select All\". It says you will be prompted to \"Enable Auto-Add\", and that enabling this means Aura will sync this particular album with your frame. Tap the yellow \"Add\" button. Another Aura help page says: \"it will also automatically sync any new photos and videos that you add to the album.\" On iOS, if you do not see all your albums, its page says to check that the Aura app has full access to your photo library. Its page also says: \"it can take some time for them to appear on your frame.\" Its page also says: \"With Auto-Add enabled, our quality filter automatically excludes suspected duplicates, blurry photos, and potentially inappropriate content\", so some photos in the album may not show on the frame, and: \"If you uninstall and reinstall the Aura app on the device that created the album, or if you are using a new phone, you will need to set up the Auto-Add album again.\""),
            ("Frameo and Skylight: what their pages say about albums and limits.", "Frameo's page says to tap the Album button to the right of the app, then select any photo album from your phone. To send, tap the multi-select button, or tap and hold the first photo. Tap the photos you want to send, tap Next, choose the frame, tap Next, then tap Send photos. Its page says you can send up to 10 photos at once, or up to 100 with Frameo+ or Frameo Premium, and videos can only be sent one at a time. Skylight's page says to open the Skylight Mobile App and click the Add button. Select the Skylight(s) that you want to send to, then choose Pick from gallery and select one or more photos from your camera roll. It says you may need to grant the Skylight Mobile App access to your camera roll. Then select Send all. The page that we read names the camera roll and does not name albums on your iPhone, so we cannot say that you can pick an iPhone album in this app."),
            ("Or do both while you scroll, with Cloudfull.", "We make Cloudfull, a different app, and it is not a frame app. It shows the photos and videos already in your camera roll as a feed, and you shuffle through them like social media. On each photo and video you see a Share button and an Album button. Tap Share: the iPhone's own share sheet opens for the photo or video on the screen, and you choose the frame's app there, or Mail. For a Live Photo, you first pick Still, Video or Live. For Mail, Messages and WhatsApp, Cloudfull adds a short line with a cloud emoji, sent from cloudfull.app, to the message. Other apps get the file alone, and the Live pick gets no line. Skylight's page says the frame does not see text in the email. Tap Album: a list of your Photos albums opens. With the Recent sort, the album that you used last moves to the top, you can search the list, and you can make a new album there. The photo or video goes into that album, which is a normal album in the Photos app, the kind that Aura's and Frameo's pages tell you to choose from. You look and you tap: Cloudfull does not choose photos for you. Cloudfull never uploads your photos or videos. Cloudfull is free to start, then $9.99 once. It needs iOS 26. We did not test Cloudfull with a real frame."),
        ],
        "faq": [
            ("How do I send one photo to the frame from my iPhone?", "Open the photo in the Photos app, tap the share icon, then choose the frame's app. Aura's Share Sheet page says to select the Aura app icon. Frameo's page says to find the Frameo app among the other apps. Skylight's page says to send the photo as an attachment to an email, to your Skylight email address. Cloudfull's Share button opens the same iPhone share sheet. We did not test any of this with a real frame."),
            ("How many photos can I send to the frame at once?", "Frameo's page says you can send up to 10 photos at once, or up to 100 with Frameo+ or Frameo Premium, and videos can only be sent one at a time. The Skylight pages that we read name no limit. Aura's Share Sheet page says to use the Aura Frames app if you want to upload more than 10 files at the same time. The Aura albums page that we read names no limit for albums."),
            ("Does the frame get new photos by itself when I add them to the album?", "Aura's page says that enabling Auto-Add means Aura will sync this particular album with your frame. Another Aura help page says: \"it will also automatically sync any new photos and videos that you add to the album.\" Aura's albums page also says: \"When you add photos or videos to an album (including auto-added albums), it can take some time for them to appear on your frame.\" The Frameo and Skylight pages that we read describe sending photos and name no automatic sync of an iPhone album."),
            ("Can I send videos to the frame?", "Frameo's page says: \"Videos can only be sent one at a time.\" Aura's Share Sheet page has the heading \"How to upload photos/videos using the Share Sheet?\" and says that Live photos (iOS) can not be uploaded that way. Skylight's mobile app page is titled \"How do I send photos or videos from the mobile app?\", and its gallery steps name photos."),
            ("Do I need a paid plan?", "Frameo's page says you can send up to 100 photos at once with Frameo+ or Frameo Premium, so the larger limit needs one of those. The Frameo page that we read names no price. The Aura and Skylight pages that we read name no price or plan."),
            ("How do I make an album on my iPhone?", "These are Apple's steps. Go to the Photos app. Tap Collections. Tap Albums, then tap the Add button. Tap New Album, then name the album, add photos, and choose a key photo to represent the album. Tap Create."),
            ("Is this page from Aura, Frameo or Skylight?", "No. We make Cloudfull. We have no connection with Aura, Frameo or Skylight."),
        ],
        "modified": "2026-12-26",
        "updated_text": "Updated December 26, 2026",
        "sources_label": "Apple Support and the help pages of Aura, Frameo and Skylight",
        "sources": ["photoalbums", "addtoalbum", "sharephotos", "auraalbums", "aurashare", "auraneveradded", "frameoalbums", "frameo10", "frameoshare", "skylightapp", "skylightemail"],
    },
    {
        "slug": "timehop-alternatives",
        "ct": "cfwas-g18",
        "published": "2026-12-26",
        "link": "Timehop alternatives",
        "title": "Timehop Alternatives: Apps Like Timehop for Your Own Photos",
        "desc": "Apps like Timehop for your own photos: Apple Photos, Swipewipe and Cloudfull, with what Timehop's own pages say about cost. December 26, 2026.",
        "h1": "Is there another app like Timehop?",
        "lead": "Yes. Apple's Photos app has a Memories collection, Swipewipe's store text names an \"On This Day\" feature, and Cloudfull has an \"On this date\" feed that shows what you shot on today's month and day in past years. On cost, Timehop's US store page lists purchases named Timehop+ from $2.99 to $89.99, and the list does not name the periods. Its help pages say \"Timehop relies on ads to keep the app free\", and that \"You can easily remove ads by upgrading to Timehop+.\" We make Cloudfull, a different app: free to start, then $9.99 once. It is $29.99 if the photo library needs Apple's 6 TB plan, and $59.99 if it needs the 12 TB plan. We have no connection with Timehop or the other apps, and we did not install or test them: what follows comes from each app's own page or Apple Support.",
        "table": {
            "narrow": True,
            "caption": "Timehop, Apple Photos, Swipewipe and Cloudfull. Store and help pages read on December 26, 2026.",
            "head": ["App", "What it shows from past years (its own page)", "Where the photos come from", "Prices it lists", "Store or help page"],
            "rows": [
                ["Timehop - Memories Then & Now", "Its store text says: \"See this exact day in history, every time you open\"", "Its store text names your camera roll and connected accounts: \"Connect your Facebook, Google Photos, Dropbox, Flickr, Tumblr, and Swarm accounts to see your entire social history\"", "Timehop+ at $2.99, $3.49, $4.49, $5.99, $11.99, $19.99, $29.99, $39.99, $59.99 and $89.99. The list does not name the periods. Its store text says: \"Monthly and annual plans are available\"", "https://apps.apple.com/us/app/id569077959"],
                ["Apple Photos (built in)", "Apple's page says: \"The Memories collection in the Photos app includes personalized collections of photos and videos that feature a significant person, pet, place, activity, or event from your photo library.\" It does not say that a memory is made from today's date", "Your photo library on the iPhone", "Costs nothing. Part of iOS", "View your memories in Photos on iPhone (Apple Support)"],
                ["Swipewipe: Photo Cleaner", "Its store text says that the \"On This Day\" feature and home screen widget \"serve up daily doses of nostalgia, complete with streaks to keep you motivated.\"", "Its store text talks about your camera roll and your library, and names no other source", "Weekly $3.99 to $9.99; yearly $29.99; also 2 items that do not name a period ($5.99 and $9.99)", "https://apps.apple.com/us/app/id1583884012"],
                ["Cloudfull (our app)", "Its \"On this date\" feed shows what you shot on today's month and day in past years", "Only the Photos library on your iPhone. No Facebook posts, no Google Photos, no text posts.", "Free to start, then $9.99 once ($29.99 or $59.99 for a library that needs Apple's 6 TB or 12 TB plan). Cloudfull shows no ads.", "https://apps.apple.com/us/app/id6816547769"],
            ],
            "note": "Each cell is copied from the app's own store text or from Apple Support, or says what we found in our own app. The store pages that we read show 10 purchases at most, and Apple's list can hold old plans, offers or price tests, so your price can differ. We did not install or test any of these apps. Timehop's store text also names a 7-day free trial with an annual plan. Cloudfull's own store list also shows older monthly plans ($1 and $2.99), a $10 one-time item and optional tips. The Cloudfull row is our own price now, not the December 26 reading. We did not read Google's own help pages for Google Photos, so it is not in this table.",
        },
        "steps": [
            ("Apple Photos: part of iOS, costs nothing.", "Apple's page says the Memories collection includes personalized collections of photos and videos that feature a significant person, pet, place, activity, or event from your photo library. To open it, go to the Photos app, tap Collections, then swipe left under Memories, or tap Memories to view them all. Select a memory to view all the photos and videos included in that memory. Apple's page does not say that Memories shows what you shot on today's date in past years, and we did not test it. Choose it if you want to stay inside Apple's app and pay nothing."),
            ("Swipewipe: weekly $3.99 to $9.99, yearly $29.99.", "Its store text says you can go month-by-month to tackle your library, and that its \"On This Day\" feature and home screen widget serve up daily doses of nostalgia, complete with streaks to keep you motivated. It also says you swipe right to keep and left to delete. It needs iOS 18.0. We did not install it, so we do not know how its On This Day feature works in use. Choose it if you want a swipe cleaner that also has an On This Day feature."),
            ("Cloudfull (our app): free to start, then $9.99 once.", "We make Cloudfull, so we sell a rival to the apps on this page. Cloudfull shows no ads. It shows the photos and videos already in your camera roll. Its \"On this date\" feed shows what you shot on today's month and day, in past years up to 40 years back, for photos and videos. It can send one reminder a day, at a time you choose, if you allow notifications. It reads only the Photos library on your iPhone: no Facebook posts, no Google Photos, no text posts. Its store text says: \"Cloudfull has no account and no sign-up.\" It needs iOS 26. Cloudfull never uploads your photos or videos. Choose it if you want your own camera roll on this day, with nothing else mixed in."),
            ("Before you pay for any of them, read the price list.", "Open the app's store link, scroll down to In-App Purchases and read the whole list. A list can show a price with no period next to it, as Timehop's does. The store pages that we read show 10 purchases at most, so a plan can be missing."),
        ],
        "faq": [
            ("Is Timehop free?", "Timehop's help page says: \"Timehop relies on ads to keep the app free and continuously improve the user experience.\" Another Timehop help page says: \"You can easily remove ads by upgrading to Timehop+.\" Its US store page shows $0 to download and lists 10 purchases named Timehop+, from $2.99 to $89.99, with no period named (December 26, 2026). Its store text says: \"Monthly and annual plans are available.\" We did not install the app, so we do not know what you see in it."),
            ("What does Timehop do that Cloudfull does not?", "Timehop's store text says you can connect your Facebook, Google Photos, Dropbox, Flickr, Tumblr and Swarm accounts, and that \"Your Timehop streak tracks how many days in a row you have checked your memories.\" Its help page says Timehop+ adds Time Skip and Streak Pause, among other things. Its store text also names Then & Now, where you compare an old photo with a new one, a way to hide memories, daily alerts, and its Nostalgic News and RetroVideo features. Cloudfull reads only the Photos library on your iPhone, so it shows no posts from other accounts. Timehop runs on iOS 18 or later; Cloudfull needs iOS 26."),
            ("Does Apple's Photos app show photos from this day?", "Apple's page says: \"The Memories collection in the Photos app includes personalized collections of photos and videos that feature a significant person, pet, place, activity, or event from your photo library.\" It does not say that a memory is made from today's date. A second Apple page says: \"You can find and browse the photos and videos taken on a particular date\". We did not test either."),
            ("Does Cloudfull show ads?", "No. Cloudfull shows no ads, and it has no account and no sign-up. The App Store version has code from Meta, Google, and TikTok that measures Cloudfull's own ads. That code sends them your app activity and a device ID. Meta and TikTok may also use this data to target and deliver ads. The privacy page at cloudfull.app/privacy lists what the code sends."),
            ("Does Cloudfull need an account?", "Cloudfull's store text says: \"Cloudfull has no account and no sign-up.\" It reads only the Photos library on your iPhone, and it never uploads your photos or videos. It is free to start, then $9.99 once."),
            ("How do I cancel Timehop+?", "These are Apple's steps. In Settings, tap your name. Tap Subscriptions. Tap the subscription. Tap Cancel Subscription. You might need to scroll down to find the Cancel Subscription button. If there is no Cancel button or you see an expiration message in red text, the subscription is already canceled. Timehop's store text says the subscription can be managed in your settings in the App Store."),
            ("Is this page from Timehop?", "No. We make Cloudfull. We have no connection with Timehop or with the company named as its seller in the App Store."),
        ],
        "modified": "2026-12-26",
        "updated_text": "Updated December 26, 2026",
        "sources_label": "Apple Support, Timehop's help pages and Apple's US store pages",
        "sources": ["memories", "photosbydate", "cancelsub", "storetimehop", "timehopplus", "timehopremove", "timehopads", "storeswipewipe", "storecloudfull"],
    },
    {
        "slug": "one-date-a-day",
        "ct": "cfwas-g19",
        "published": "2026-12-26",
        "link": "One date a day",
        "title": "Clean Your Camera Roll in a Year: One Date a Day",
        "desc": "20,000 photos are too many for a weekend, but 55 a day for a year. Each day, look at one date from every year in Photos and delete what you do not need.",
        "h1": "Clean your camera roll in a year: one date a day",
        "lead": "Each day you look at one date, for example January 1, from every year. You delete what you do not need and stop. After one year you looked at every date of the year. People report that a search for a date without the year, for example \"January 1\", shows that day from every year. Apple's guide names searches by month or year, and we did not test this search, so check that it works on your iPhone. The sum: 20,000 photos in 365 days are about 55 a day. The idea is not ours, and it is not new: people have shared it for years. A news site wrote about it in February 2024, and one Threads post about it had 142,000 views when we looked on December 26, 2026. We make Cloudfull, an iPhone app with a filter named \"On this date\" that shows that day from every year: free to start, then $9.99 once.",
        "table": {
            "narrow": True,
            "caption": "How many photos a day, for one year.",
            "head": ["Photos on your iPhone", "Photos a day"],
            "rows": [
                ["5,000", "14"],
                ["10,000", "27"],
                ["20,000", "55"],
                ["50,000", "137"],
            ],
            "note": "The number of photos divided by 365 days. Some dates have many photos and some have none. To see how many photos you have, open Settings > General > About: Apple's guide says that screen shows the number of songs, videos, photos and apps.",
        },
        "steps": [
            ("Open Photos and try a search for today's date, without the year.", "Apple's steps: go to the Photos app on your iPhone, tap the search button in the bottom-right corner, then type what you are looking for into the search field. People report that a search for a date without the year, for example \"January 1\", shows that day from every year. Apple's guide names \"Date (month or year)\", so check that it works on your iPhone. We did not test it. If it shows nothing, search only the month, for example \"January\": Apple's guide names a month as a search. Then look for the day in each year. Apple's page on dates also says you can browse your library by year or month: swipe down on the photo library grid, then tap Years or Months. It also says that those views are curated and leave out similar photos, screenshots, whiteboards, and receipts, and that you tap All to see every photo and video."),
            ("Look at each photo and video from that date, and delete what you do not need.", "Apple's steps for one photo: open Photos, select the photo or video that you want to delete, tap the Trash button, then tap Delete Photo. For more than one: tap Select, then tap multiple photos or slide your finger across multiple photos to select more than one. Tap the Trash button, then confirm to delete the items. Then stop. You are done for today."),
            ("Empty Recently Deleted for good.", "If iCloud is over its limit, be careful. Photos and videos you delete are removed at once, and you can't get them back from Recently Deleted. Otherwise, deleted items stay in Recently Deleted for 30 days. To remove them now, open Collections > Recently Deleted (under Utilities) > View Album, then unlock it. Tap Select, tap the More button, then tap Delete. This can't be undone."),
            ("Know what a delete does with iCloud Photos on.", "With iCloud Photos on, deleted items are deleted from iCloud and your other devices too."),
            ("A second way with no app: the Utilities collections.", "Apple's steps: go to the Photos app on your iPhone, tap Collections, scroll down, then tap Utilities. Tap the collection you want to view. Apple's page says you can find photos based on their content, like identity documents, receipts, handwriting, illustrations, and QR codes. Screenshots are under Media Types, not under Utilities."),
            ("Missed a day? Look at that date the next day.", "Nothing about your photos changes if you skip a day. February 29 comes only in a leap year, so look at that date on February 28 or March 1."),
            ("Or do it with one button: Cloudfull.", "We make Cloudfull, an iPhone app, and the trick is not ours. In the Photos feed and in the Videos feed, open the filter menu and tap \"On this date\" under Filters. The feed then shows each photo or video made on today's month and day, in any year, up to 40 years back, this year too. At the end of the feed, a page says \"That's history\" and \"You've seen everything from\" and today's date, with a \"Keep scrolling\" button and a button to the other feed. Cloudfull can send one reminder a day, titled \"On this date\", with the text \"See what you shot on this day in past years.\" The default time is 9:02 in the morning. In Settings you can turn the reminder on or off and pick the time. Touch and hold the Cloudfull icon, then tap \"On this date\", to open the feed with the filter on. It needs iOS 26. Cloudfull never uploads your photos or videos. Cloudfull is free to start, then $9.99 once."),
        ],
        "faq": [
            ("Does a search for a date without the year work in Photos?", "People report that it does: a search for a date without the year, for example \"January 1\", shows that day from every year. We did not test it. Apple's guide to searching Photos lists \"Date (month or year)\" among the things you can type into the search field. Apple's page on finding photos by date says: \"You can also search for a specific date.\" The Apple pages that we read do not say what a search for a month and a day with no year shows, so check that it works on your iPhone."),
            ("Who had this idea?", "Not us. People have shared it for years. Scripps News Life, on the site 10news.com, wrote about it in an article dated February 5, 2024. People on Threads pass it on. One post about it had 142,000 views when we looked on December 26, 2026. A second way that people share on Threads is to search Photos for the names of things and to delete what you do not need; one list of such search words had 1.9 million views on the same day. Both posts are in the sources below."),
            ("Do deleted photos also go away in iCloud?", "Yes, if you use iCloud Photos. Apple says an item you delete on one device is deleted on all other devices where you're signed in with the same Apple Account, and from iCloud."),
            ("Can I get a photo back?", "Yes, for 30 days, unless iCloud is over its limit. Open Photos > Collections > Recently Deleted (under Utilities) > View Album, select the item, tap the More button, then tap Recover. After 30 days it is permanently deleted."),
            ("Photos or videos first?", "Either. On each date, look at both. Cloudfull shows videos and photos in two feeds, and the \"On this date\" filter is in both."),
            ("What does Cloudfull's \"On this date\" do?", "It is a filter in the Photos feed and in the Videos feed. It shows each photo or video made on today's month and day, in any year, up to 40 years back, this year too. Each item shows once, then a page says \"That's history\". It can send a daily reminder, and you can pick the time in Settings."),
        ],
        "modified": "2026-12-26",
        "updated_text": "Updated December 26, 2026",
        "sources_label": "Apple Support, the app's own code, one news page and two public Threads posts",
        "sources": ["searchphotos", "photosbydate", "aboutiphone", "utilities", "screenshot", "tennews", "delete", "deleteguide", "storage", "threadsdatetrick", "threadssearchwords"],
    },
    {
        "slug": "iphone-wont-let-me-delete-photos",
        "ct": "cfwas-g20",
        "published": "2026-12-27",
        "link": "iPhone won't let me delete photos",
        "title": "iPhone Won't Let You Delete Photos? Check the Trash Button",
        "desc": "Is the Trash button gray in Photos? Apple says photos added from a computer can't be deleted on the iPhone. How to stop the sync on a Mac or a PC.",
        "h1": "Your iPhone will not let you delete a photo? Look at the trash button",
        "lead": "Is the Trash button gray? Apple's page says: \"If you add photos to your iPhone or iPad by connecting your device to your computer, you can't delete them directly from your device in the Photos app.\" It also says: \"If the Trash button is gray when you try to delete a photo from your iPhone or iPad, you might need to stop syncing photos from your computer.\" Apple's steps for that are below. We make Cloudfull, an iPhone app that plays your camera roll as a feed. It cannot delete photos that came from a computer.",
        "steps": [
            ("Check that the photos are still on your computer.", "Apple's page says: \"If you don't want the synced photos on your iPhone, iPad, or iPod touch anymore, turn off syncing in the Finder and your device will remove them.\" It also says: \"You can always make a copy of your photos and videos and keep them on your computer.\" Make sure the copy is there before you go on."),
            ("Connect the iPhone to your Mac.", "These are Apple's steps. Open a Finder window and connect your device to your computer using a USB cable. Unlock your device. Your device appears in the sidebar of the Finder window. Click the device to select it. If prompted, trust your device. Click the Photos tab below your device's information."),
            ("Stop syncing.", "To stop syncing all photos, Apple's step is: Deselect \"Sync Photos\" then click \"Remove photos.\" Then click Apply. To stop only some albums, Apple's steps are: Choose \"Selected albums\" and deselect the albums or collections that you want to stop syncing. Then click Apply."),
            ("On a Windows PC, use the Apple Devices app.", "These are Apple's steps. Connect your Apple device to your Windows device. In the Apple Devices app on your Windows device, select your device in the sidebar, then select Photos in the sidebar. In the folders list, deselect the checkbox of the albums or folders you want to remove. Sync your Windows device with your Apple device."),
            ("Why do deleted photos come back?", "Look at the Trash button on the photo that came back. If it is gray, Apple's page says that you might need to stop syncing photos from your computer. Apple's page on the sync says: \"Each time that you sync your iOS device with your computer, the photos and videos on your iOS device update to match the albums on your computer.\" Turn the sync off with the steps above."),
            ("Is the photo deleted, but your iPhone storage is not lower?", "Apple says that when you delete photos and videos, they go to your Recently Deleted album for 30 days. After 30 days, they're permanently deleted. Apple's iCloud storage page says: \"Items in Recently Deleted don't count towards your iCloud storage.\" To delete them now, Apple's steps are: Open Photos, then tap Collections at the bottom. Swipe up, then tap the Recently Deleted album under Utilities. Tap View Album, then use Face ID or Touch ID to unlock your Recently Deleted album. Tap Select or Select Items, then select the photo or video that you want to delete. Tap the More button, then tap Delete or Delete All. Tap Delete from All Devices or Delete Photos I Added to confirm. Apple adds: \"When you delete a photo or video from this album, you can't get it back.\""),
            ("For the rest of your camera roll: Cloudfull.", "We make Cloudfull. It shows the photos and videos on your iPhone one at a time, as a feed. In the feed you can delete an item. Deletes go into a Bin first. When you tap Empty Bin, your iPhone asks you to confirm the delete. It cannot delete photos that came from a computer. Cloudfull never uploads your photos or videos."),
        ],
        "faq": [
            ("Why is the Trash button gray in Photos?", "Apple's page says: \"If you add photos to your iPhone or iPad by connecting your device to your computer, you can't delete them directly from your device in the Photos app.\" Apple's page says that you might need to stop syncing photos from your computer. It does not name another cause for a gray Trash button, so we name none."),
            ("Do deleted photos also go away in iCloud?", "Yes, if you use iCloud Photos. Apple says: \"When you use iCloud Photos and delete a photo or video on one device, it gets deleted on all other devices where you're signed in with the same Apple Account, and from iCloud.\""),
            ("Does iCloud Photos upload photos that I added from my computer?", "Apple's page says: \"iCloud Photos doesn't upload photos and videos that you add to your device from your computer.\""),
            ("Can I get a deleted photo back?", "Yes, for 30 days, unless iCloud is over its limit. Apple's iCloud storage page says: \"If you exceed your iCloud storage limit, your device immediately removes any photos and videos you delete and they won't be available for recovery in your Recently Deleted album.\" Apple's steps: Open Photos, then tap Collections at the bottom. Scroll down, then tap the Recently Deleted album under Utilities. Tap View Album, then use Face ID or Touch ID to unlock your Recently Deleted album. Tap Select, then select the photo or video that you want to keep. Tap the More button, then tap Recover. Tap Recover to confirm."),
            ("Why can I not delete a photo from a Shared Library for good?", "Apple's page says: \"Only the person who added the photo or video to the Shared Library can permanently delete or recover it from the Recently Deleted folder.\""),
            ("Can Cloudfull delete photos that came from a computer?", "No. It cannot delete photos that came from a computer. To remove them from your iPhone, stop the sync with the steps above."),
            ("Is this page from Apple?", "No. We make Cloudfull. The quotes and the steps that we call Apple's come from the Apple pages named below. The facts about Cloudfull come from its own code."),
        ],
        "modified": "2026-12-27",
        "updated_text": "Updated December 27, 2026",
        "sources_label": "Apple Support and the app's own code",
        "sources": ["delete", "finderphotos", "winphotos", "storage"],
    },
    {
        "slug": "iphone-system-data-too-big",
        "ct": "cfwas-g21",
        "published": "2026-12-27",
        "link": "System Data is too big on my iPhone",
        "title": "iPhone System Data Too Big? What Apple's Page Says",
        "desc": "Apple's storage page lists no System Data category and no button that deletes it. What it says about its Other group, and what you can check and delete.",
        "h1": "System Data is very big on my iPhone. What can I do?",
        "lead": "Apple's storage page lists no storage category named \"System Data\", and it names no button that deletes System Data. Its list of storage groups has one named \"Other\". Apple says that group holds \"Non-removable mobile assets, like Siri voices, fonts, dictionaries, non-removable logs and caches, Spotlight index, and system data, such as Keychain and CloudKit database.\" Cloudfull, our iPhone app, does not make System Data smaller.",
        "steps": [
            ("Open Settings, tap General, then tap iPhone Storage.", "Apple's steps: Open Settings. Tap General. Tap [device] Storage to see recommendations and a list of apps with their storage usage. Apple says: \"Tap Show All to see the recommendations for your device.\" Then read the description of each recommendation, and tap Enable to turn it on, or tap the recommendation to review the contents that you can delete."),
            ("Compare the groups, and start with the biggest one that you can change.", "Apple's page describes the groups. For example, \"Photos: Photos and videos stored in the Photos app.\" and \"System: Space taken by the operating system. This can vary based on your device and model.\" You can change what is in Photos and in your apps. Apple's page names no way to change what is in \"Other\" or \"System\"."),
            ("Look at your biggest app.", "Tap an app's name for more information about its storage. Apple says: \"Cached data and temporary data might not count as usage.\" In the detailed view, Apple says you can offload the app, which \"frees up storage used by the app, but keeps its documents and data\", or delete the app, which \"removes the app and its related data\"."),
            ("If Photos is big, look at the big videos first.", "Cloudfull is our iPhone app for this step. Open the Videos feed, open the filter menu, and tap \"Big (over 100 MB)\" under Filters. A second filter there is named \"Longer than a minute\". Delete what you do not need. Deletes go into Cloudfull's Bin first. Open the Bin and tap Empty Bin, and your iPhone asks you to confirm. Cloudfull never uploads your photos or videos."),
            ("Then empty Recently Deleted.", "Apple says that deleted photos and videos go to Recently Deleted for 30 days. After 30 days, they're permanently deleted. To remove them now, Apple's steps are: Open Photos, then tap Collections at the bottom. Swipe up, then tap the Recently Deleted album under Utilities. Tap View Album, then use Face ID or Touch ID to unlock your Recently Deleted album. Tap Select or Select Items, then select the photo or video that you want to delete. Tap the More button, then tap Delete or Delete All. Tap Delete from All Devices or Delete Photos I Added to confirm. Apple adds: \"When you delete a photo or video from this album, you can't get it back.\""),
            ("Know what Cloudfull does not do.", "Cloudfull does not make System Data smaller. It helps with step 4 only: the videos and photos in the Photos group. Step 5 is in Apple's Photos app."),
        ],
        "faq": [
            ("Does Apple's page say how to delete System Data?", "No. The Apple page that we read lists no storage category named System Data, and it names no button or setting that deletes it."),
            ("What does Apple say is in the \"Other\" group?", "Apple's page says: \"Non-removable mobile assets, like Siri voices, fonts, dictionaries, non-removable logs and caches, Spotlight index, and system data, such as Keychain and CloudKit database.\" The page does not say whether the \"System Data\" you see on your iPhone is this group, so we do not say."),
            ("What does my iPhone remove by itself?", "Apple's page says: \"When your device is low on storage, it frees up space by removing items that you can download again or aren't needed, like unused apps and temporary files.\""),
            ("Why does my computer show a different number?", "Apple's page says: \"The Finder, Apple Devices app, and iTunes show cached music, videos, and photos as \"Other\" storage.\" It also says: \"Since the Finder, Apple Devices app, and iTunes categorize cached files as Other, reported usage for Music or Videos might differ.\" To view usage on your device, Apple says to open Settings and tap General, then tap [device] Storage."),
            ("What does Apple say to do about a \"Storage Almost Full\" alert?", "Apple's page says: \"If your device shows a \"Storage Almost Full\" alert, check the storage recommendations or remove some content, such as videos and apps.\""),
            ("Does Cloudfull make System Data smaller?", "No. Cloudfull does not make System Data smaller. It shows the photos and videos in your Photos library, and you can delete the ones you do not need."),
            ("Is this page from Apple?", "No. We make Cloudfull. The quotes and the steps that we call Apple's come from the Apple pages named below. The facts about Cloudfull come from its own code."),
        ],
        "modified": "2026-12-27",
        "updated_text": "Updated December 27, 2026",
        "sources_label": "Apple Support and the app's own code",
        "sources": ["phonestorage", "delete"],
    },
    {
        "slug": "where-old-photos-hide",
        "ct": "cfwas-g22",
        "published": "2026-12-27",
        "link": "12 places where your old photos hide",
        "title": "12 Places Where Old Photos Hide (and How Long They Stay)",
        "desc": "A photo gone from your iPhone can still have a copy in an old email, an old account or a friend's phone. 12 places, official steps, time limits.",
        "h1": "12 places where your old photos hide",
        "lead": "A photo that is gone from your iPhone can still have a copy somewhere else. It can sit in an old email, in an account that you stopped using, or on a friend's phone. Start with the accounts: some companies have rules for accounts that you do not use for a year or two. The table after the 12 places has their time limits. We read the companies' own help pages on December 27, 2026. We make Cloudfull, an iPhone app that plays your camera roll as a feed.",
        "table": {
            "label": "Where to look first",
            "narrow": True,
            "caption": "Not sure where to start? Take the line that fits you.",
            "head": ["Your case", "Look here first", "Then here"],
            "rows": [
                ["I deleted them less than 30 days ago", "Photos, Recently Deleted", "The person you sent them to"],
                ["I deleted them long ago", "The people who got them, by email or by chat", "Gmail, Google Photos, Dropbox"],
                ["I had an Android phone then", "Google Photos, with the account of that phone", "The old phone in the drawer"],
                ["I had a digital camera then", "The card in the camera", "An old computer, then your old email"],
                ["Somebody else took them", "Their phone: People & Pets, your face", "Shared Albums, then the chat with them"],
                ["It was a video", "The YouTube channel of the person who made it", "Google Photos, then Dropbox"],
                ["I scanned them, but I do not see them", "Search in Photos for the place or the person", "The app or the computer that made the scans"],
            ],
        },
        "steps": [
            ("Your own iPhone: Recently Deleted and Hidden.", "Open Photos, tap Collections, and swipe up to Utilities. Tap Recently Deleted: Apple says that photos stay there for 30 days. Apple also says that if your iCloud storage is over its limit, the photos that you delete are removed at once and do not go to Recently Deleted. Then tap Hidden. Apple says that photos you hide show only in the Hidden album, so they can look lost. Apple also says that you can hide the Hidden album, so if you do not see it, check that it is turned on."),
            ("Your old Gmail.", "Open Gmail and search: filename:jpg older_than:10y. In Google's list of search words, filename: finds an attachment by file type, and older_than: takes d, m or y for day, month or year. So this search shows emails with a jpg attachment that are 10 years old or more. Change jpg to another file type, such as png, to look for other pictures. To look at emails from before 2008, search: filename:jpg before:2008/01/01. To save an attached picture in the Gmail app on an iPhone, Google's steps are: tap the attachment, then tap Download. For a picture inside the text of the email, touch and hold it, then tap Save to Photos."),
            ("Google Photos, with the account of your old phone.", "Did you have an Android phone? Open Google Photos and sign in with the account of that phone. Google's steps for the iPhone app: select a photo or video, then tap More, then tap Download. Google also says that if the photo or video is already in your camera roll, you can't download it from Google Photos."),
            ("An old Hotmail, Outlook or OneDrive account.", "Sign in once. Then look in the mail and in OneDrive. Microsoft says that you must sign in at least once in a two-year period to keep an account active."),
            ("An old Dropbox account.", "Sign in and look for the folder Camera Uploads. Dropbox says that by default, camera uploads puts your photos in a folder with that name. If you used camera uploads on your phone, your photos can be there."),
            ("An old chat in Messages.", "Open the chat and tap the contact or group icon at the top. Swipe left, then tap Photos. Apple says that you then see the photos that were shared in this chat."),
            ("Shared Albums.", "In Photos, tap Collections and scroll down to Shared Albums. Apple says that the owner of a shared album can delete any photo in it, and that a deleted photo is also deleted on the devices of the subscribers. So save what you like: tap the photo, tap the Share button, then tap Save Image (or Save Video). Apple says that photos you save stay in your library, even if the shared album is deleted."),
            ("The phone of the friend who took the pictures.", "Ask first. On their iPhone, open Photos, tap Collections, then People & Pets, and tap the person: you. Tap Select, then tap Select All. Tap the Share button, then choose a sharing option such as AirDrop."),
            ("The old phone in the drawer.", "Charge it and look. If it is an iPhone, open Photos, open a photo, tap the Share button, and tap Options. Apple says: turn on All Photos Data to share the original file with its edit history and metadata. Apple says that this works with AirDrop only."),
            ("The card in an old camera.", "Put the card in a card reader that fits your iPhone, and plug the reader in. Apple says: do not force the card into the slot, because it fits only one way. Open Photos and tap Import. To get everything, tap Import All. To get some items, tap them, tap Import, then tap Import Selected."),
            ("An old computer.", "Look in the folder with pictures first. Then look for iPhone backups. On a Mac, in the Finder choose Go, then Go to Folder, and type: ~/Library/Application Support/MobileSync/Backup/. On a PC, press the Windows key and R, and type: %USERPROFILE%\\Apple\\MobileSync\\Backup. If that folder does not open, type: %AppData%\\Apple Computer\\MobileSync\\Backup. CAUTION: To use a backup, Apple's steps are to restore it to an iPhone. Apple's iPhone guide says: \"You can restore content, settings, and apps from a backup to a new or newly erased iPhone.\" So use a spare iPhone for this, not your main iPhone."),
            ("An old family video on YouTube.", "Does the link say that the video is private? Starting July 23, 2021, YouTube made Unlisted videos that were uploaded before January 1, 2017 Private, unless the owner opted out. YouTube says that viewers who had a link can no longer watch such a video. Ask the person who uploaded it. YouTube's page says that the owner can switch the video back to Unlisted with the same link, can make it Public, can keep it Private and share it with up to 50 email addresses, or can download it from Creator Studio."),
        ],
        "table_after": {
            "heading": "How long do they stay?",
            "label": "Time limits",
            "narrow": True,
            "caption": "Words in quotes come from the companies' pages.",
            "head": ["Place", "What the company says", "Do this first"],
            "rows": [
                ["Google Photos", "\"If you don't use Google Photos for 2 years or more, your photos and videos might be deleted.\" Google says that it sends an email at least 3 months before.", "Open Google Photos and sign in with the old account."],
                ["Google Account (Gmail, Drive)", "After 2 years without use, Google calls the account inactive and says that it can delete the account and its data.", "Sign in with each old account."],
                ["Microsoft account (Hotmail, Outlook, OneDrive)", "\"you must sign in to your Microsoft account at least once in a two-year period to keep your account active.\"", "Sign in."],
                ["Dropbox Basic", "Dropbox looks at log-ins and file activity \"during the past 12 months\". It says that it sends reminder emails before it closes an account.", "Sign in, then open the folder Camera Uploads."],
                ["Shutterfly", "\"Simply make a purchase at least once every 18 months to remain active\" and keep the unlimited storage. Shutterfly says that it archives the photos of an inactive account, and that you can't download archived photos until they are restored.", "Sign in and look at your purchase history."],
                ["An old iCloud backup", "\"iCloud backups are available for 180 days after you disable or stop using iCloud Backup.\"", "In Settings, tap your name, tap iCloud, tap Storage or Manage Account Storage, then tap Backups. Look for the old iPhone."],
                ["Recently Deleted on your iPhone", "\"After 30 days, it's permanently deleted and you can't get it back.\"", "Look today."],
            ],
            "note": "We read these pages on December 27, 2026. The rules can change. Follow the links under this page before you decide something important.",
        },
        "faq": [
            ("Can an app bring back photos that I deleted long ago?", "Apple's page on Recently Deleted says: \"After 30 days, it's permanently deleted and you can't get it back.\" So look for a copy: in an email, in another account, or with the person who got the photo. On December 27, 2026 we read the US App Store pages of 52 iPhone apps with a name about photo or video recovery. In the text of 8 of them we found a sentence that says that some deleted photos cannot come back, for example photos deleted for good, or deleted before you installed the app. Look for a sentence like that before you pay. Some apps keep their own copies. The page of one of them writes: \"A photo deleted before you installed Repo cannot be brought back, and Repo cannot open Recently Deleted.\" We did not test the apps."),
            ("I found 300 old photos. How do I put them in the right year?", "Apple's steps in iOS 27: open the photo, tap the More button, tap Adjust Info, then tap Adjust Date & Time. In iOS 26, tap Adjust Date & Time right after the More button. Set the date, then tap Adjust. To change a batch of photos, tap Select, tap the thumbnails you want to change, then follow the same steps."),
            ("How do I find all videos of one person or one pet?", "Give them a name in Photos: tap Collections, tap People & Pets, tap the person or pet, then tap Name This Person or Name This Pet. Then search for the name. Apple's tip is to include a media type, such as Video, in the search field."),
            ("I look for the voice of a person who died. Where do I start?", "We are sorry. Start with the things that can go away. First the voicemails: in the Phone app, tap Calls, then a voicemail in the Recents list, or tap Voicemail, then a message. It depends on the layout of your Phone app. Tap the Share button to send yourself a copy. If you deleted the voicemail, tap Deleted Messages, tap the message, then tap the Undelete button. Apple says that in some countries or regions, the carrier can erase deleted messages for good. Apple says that messages are saved until you delete them, or until your carrier erases them if they are not stored in iCloud. Apple also says that voice messages may be deleted if you change your SIM card. Then the videos: ask the family and the friends who has one, and search your Photos for the name and the word Video. Google and Apple also have a request for families. Google says that it can, in certain cases, share specific data, and that every request gets a careful review. Google also says to wait to close the account until you have all the data you asked for, because the content of a closed account cannot be recovered. Apple says that it requires and checks legal papers, which generally include a death certificate and can include a court order. If the person added you as a Legacy Contact, Apple says that this is the easiest way. So it takes papers, and the answer can be no."),
            ("Does Cloudfull find lost photos?", "No. Cloudfull does not bring back deleted photos, and it does not look into your other accounts. It plays the photos and videos that are in your iPhone library, one after the other. Open the filter menu and tap Oldest first, and you start at the beginning. Cloudfull never uploads your photos or videos. It is free to start, then $9.99 once. It needs iOS 26."),
            ("Is this page from Apple or Google?", "No. We make Cloudfull. The quotes and the steps that we call Apple's, Google's or another company's come from the pages named below."),
        ],
        "modified": "2026-12-27",
        "updated_text": "Updated December 27, 2026",
        "sources_label": "Apple Support, the help pages of Google, Microsoft, Dropbox, Shutterfly and YouTube, and one App Store page",
        "sources": ["recoverdeleted", "missingphotos", "gmailsearch", "gmailattach", "gphotosinactive", "googleinactive", "gphotosdownload", "msinactive", "dropboxinactive", "dropboxcamera", "shutterfly", "storage", "messagesshare", "sharedalbums", "peoplepets", "sharephotos", "importexport", "backuplocate", "restorebackup", "restoreall", "ytunlisted", "info", "info26", "searchphotos", "voicemail", "googledeceased", "applededeceased", "storerepo"],
    },
    {
        "slug": "photo-search-words",
        "ct": "cfwas-g23",
        "published": "2026-12-27",
        "link": "3,515 names in a file of Apple's Photos",
        "title": "3,515 Names in a File of Apple's Photos: 40 to Try",
        "desc": "Type clown in your Photos search. Who came up? 40 fun words, 60 to clean with, 10 to keep, and how we counted 3,515 names in a file of Apple's Photos.",
        "h1": "3,515 names in a file of Apple's Photos, and 40 to try",
        "lead": "Open Photos, tap Search, and type clown. Who came up? A file of Apple's Photos holds 3,515 names in English. We read it on a Mac (macOS 27.0.1) and in the iOS 27.0 and iOS 27.1 simulators, and the English list is the same in all three. We did not test that each word finds photos, and the Apple pages that we read do not say that the search uses this file. Here are 40 words for fun, 60 words to clean with, and 10 words for pictures to keep. We saw the cleaning trick, and some of the clean words, in a post on Threads (link at the end). The groups and the other words are our own. We make Cloudfull, an iPhone app that plays your camera roll as a feed.",
        "table": {
            "label": "Words to type",
            "flat": "p",
            "narrow": True,
            "caption": "Type one word at a time. 40 words for fun, 60 for cleaning, 10 to keep.",
            "head": ["Group", "Words"],
            "rows": [
                ["Six sound words", "laughter, applause, cheering, music, speech, babble"],
                ["About the six sound words", "Two outside pages say that sound words such as laughter and applause find videos and Live Photos. The search can make a mistake, and it may find nothing on your iPhone. We did not test it. All six are names in another file of Apple's Photos, each with a key that starts with SEARCH_AUDIO_. On a Mac, the file is PhotoLibraryServices.loctable, in the folder PhotoLibraryServices.framework. In the iOS 27.0 and iOS 27.1 simulators, it is PhotoLibraryServices.strings, in the folder en.lproj of that framework. Cheering and Music are also names in the scene-name file that the marks below describe, and Speech is a second word there. The question \"Can I search Photos by sound?\" below gives the sources."],
                ["For fun: who came up? (40 words)", "clown, sandwich, statue, costume, duck, hat, sunglasses, pigeon, balloon, sock, toy, cake, pancake, banana, teddy bear, pizza, cheese, pineapple, ice cream, donut, pumpkin, santa claus, cactus, squirrel, goat, cow, flamingo, toilet seat, gargoyle, mannequin, fire hydrant, carousel, scarecrow, dinosaur, umbrella, llama, rainbow, shopping cart, trash can, selfie"],
                ["To clean: Paper and pickup", "receipt * [N], document * [N], envelope [N], business card [N], newspaper [N], calendar [N], menu * [N], ticket * [N]"],
                ["To clean: Shopping and parcels", "barcode * [N], cardboard box * [N], paper bag [N], box [N], gift card [N], shoes [N], clothing [N], bag [N]"],
                ["To clean: Screens and codes", "screenshot * [N], screen * [N], computer [N], laptop [N], computer monitor [N]"],
                ["To clean: Car and parking", "license plate * [N], parking lot * [N], car [N], dashboard [N], tire [N], speedometer [N], street sign [N]"],
                ["To clean: House and repairs", "electrical cable * [N], pipe [N], wall [N], floor [N], tool [N], appliance [N], thermometer [N], sofa [N]"],
                ["To clean: Work and school", "whiteboard * [N], chalkboard [N], presentation [N], handwriting [N], sticky note [N], diagram [N], chart [N]"],
                ["To clean: Food and drink", "food [N], pizza [N], coffee [N], drink [N], plate [N], nutrition facts [Y], medicine [N]"],
                ["To clean: Photos you need for one minute", "sign [N], map [N], mailbox [N]"],
                ["To clean: Text inside a picture", "password [T], code [T], delivery [T], package [T], reference [T], order [T], serial [T]"],
                ["To keep: pictures you want (10 words)", "sunset [N], dance [Y], cake [N], birthday [N], dog [N], beach [N], snow [N], singing [N], baby [N], fireworks [N]"],
            ],
            "note": "Marks: * = our 12 clean words to start with. N = a name in the English list of the file (the list marked en, with US words). Y = only a second word (synonym) for a name in that file. T = text inside a picture: not in the file. A mark is not a promise. We did not test these words on a real photo library, and your iPhone can differ. The words in the group Text inside a picture are not names in the file. Apple's search page lists \"Text (an email address or phone number, for example)\" as a thing that you can search for. Two words, receipt and license plate, are in news pages that show the search: Tom's Guide and iPhone Life, in the links at the end.",
        },
        "steps": [
            ("Open the Photos app and tap the Search button.", "It is in the bottom-right corner."),
            ("Type one word in the search field.", "Then tap one of the suggestions, or tap the Search button."),
            ("Swipe up to see all the results.", "Tap a picture to look at it. It can be a picture that you want."),
            (OVER_LIMIT[0], OVER_LIMIT[1] + " Save what you want to keep first."),
            ("To delete junk, use Apple's steps for the Photos app.", "CAUTION: Look at every picture before you confirm. A word can find the wrong picture. To delete one photo: select the photo or video that you want to delete. Tap the Trash button, then tap Delete Photo. To delete more than one photo: tap Select, then tap multiple photos or slide your finger across multiple photos to select more than one. Tap the Trash button, then confirm to delete the items. We did not test these buttons inside the search results."),
            ("Check Recently Deleted.", "In Photos, tap Collections, scroll down, then tap Recently Deleted under Utilities. Tap View Album, then use Face ID or Touch ID. To keep a picture, tap Select, tap the picture, tap the More button, then tap Recover. Tap Recover again to confirm."),
        ],
        "table_after": {
            "heading": "Who came up? 12 words to start",
            "label": "12 words to start",
            "flat": "ul",
            "narrow": True,
            "caption": "Type one word. Look at who came up.",
            "head": ["Word", "What to say"],
            "rows": [
                ["clown", "Type \"clown\" in your Photos search. I'm sorry in advance."],
                ["sandwich", "Type \"sandwich\". You have more than you think."],
                ["statue", "Type \"statue\". One of your friends may show up."],
                ["costume", "Type \"costume\". Somebody has explaining to do."],
                ["duck", "Type \"duck\". Why do you have so many ducks?"],
                ["hat", "Type \"hat\". Meet the hat era you forgot."],
                ["sunglasses", "Type \"sunglasses\". Everyone thought they were cool."],
                ["pigeon", "Type \"pigeon\". You photographed a stranger. A bird one."],
                ["balloon", "Type \"balloon\". Go back to that party."],
                ["sock", "Type \"sock\". I can't explain yours. Can you?"],
                ["toy", "Type \"toy\". Check who was still little."],
                ["cake", "Type \"cake\". Count the birthdays."],
            ],
        },
        "faq": [
            ("What can words not find?", "A word shows the pictures that match the word. It does not show you what you forgot to type. Cloudfull, our own app, plays your camera roll as a feed, one after the other, so you also see the pictures and videos that no word finds. For each one you can tap Keep, Share, Album or Delete, and a 4K video also has Shrink, which makes a 1080p copy. Cloudfull never uploads your photos or videos. It is free to start, then $9.99 once. It needs iOS 26."),
            ("How did you count the names?", "We read the file with a short script. On a Mac with macOS 27.0.1 (26A434) the file is scenetaxonomy.loctable, in the folder Versions/A/Resources of PhotosFormats.framework, in /System/Library/PrivateFrameworks. In the iOS simulators for iOS 27.0 (24A434) and iOS 27.1 (24A94232) the file is scenetaxonomy.strings, in the folder en.lproj of PhotosFormats.framework. Its English list is the same as on the Mac, entry for entry. We did not read the file on a real iPhone. The list has 3,515 names (3,487 different ones): 1,350 with a plain key such as clown, and 2,165 with a key such as Q130730, which is Great Egret. It also has 8,255 second words (synonyms), 7,934 of them different. 450 of the 3,515 names have no second word. The Mac file has 44 language versions. We compared only the English list. Reporters: we can send the full comparison with the 2016 list. Write to fluffy@cloudfull.app."),
            ("Does a name in the file mean that my iPhone finds it?", "No. We did not test that each word finds photos in the Photos search. The Apple pages that we read do not name this file or say that the search uses it. A word can find nothing, or the wrong picture. The Mac file has 44 language versions, and the iOS simulators have 57, so the names can differ by language. English has regional lists too: in the British list, License Plate is Number Plate, Parking Lot is Car Park and Trash Can is Dustbin."),
            ("Can I search Photos by sound?", "Two outside pages say yes, for videos and Live Photos. TapSmart says: \"Try searching for “applause” or “laughter” to surface videos and Live Photos containing that type of audio.\" The iDownloadBlog writer typed \"laughter\", and wrote that \"all of the video matches that I received for this particular search term happen to include laughter at some point or another.\" For \"applause\", the same writer saw one wrong result: a clip where the writer thinks that the sound of splashing waves was taken for applause. The writer also says: \"If no videos match the query, you won't get any results.\" Apple's page that we read names no sounds. Right after a sentence about Apple Intelligence, it says: \"You can also search video clips for key moments.\" We did not test any of this. In the file PhotoLibraryServices.loctable, on a Mac, the English list has six names with a key that starts with SEARCH_AUDIO_. Each name has other words. Applause: Clap, Claps, Clapped, Clapping. Babble: Babbling, Murmur, Chatter. Cheering: Cheers. Laughter: Laugh, Laughed, Laughing, Chuckle, Chuckled, Chuckling, Giggle, Giggling. Music: Song, Songs, Tune, Tunes, Melody, Melodies, Jingle, Jingles. Speech: Spoke, Speak, Speaking, Talk, Talked, Talking, Voice, Voiced."),
            ("What can I search by?", "Apple's page names date (month or year), place (city or state), business names, category (beach or sunset, for example), events, people or pets that you named in your photo library, text (an email address or phone number, for example), and caption. Apple's tip is to include a media type in the search field, such as Video or Portrait."),
            ("Is it safe to delete all the results?", "No. Look at every picture before you delete it. A word can find the wrong picture. Apple says that deleted photos and videos go to Recently Deleted for 30 days. If iCloud is over its limit, Apple says that they are removed at once and do not go to Recently Deleted. Apple also says that when you use iCloud Photos and delete a photo on one device, it is deleted on all other devices where you are signed in with the same Apple Account, and from iCloud."),
            ("Can I get a picture back?", "Yes, for 30 days, from Recently Deleted, unless iCloud is over its limit. Apple's iCloud storage page says: \"If you exceed your iCloud storage limit, your device immediately removes any photos and videos you delete and they won't be available for recovery in your Recently Deleted album.\" Apple says that after 30 days the picture is permanently deleted."),
            ("Did Photos have a list like this before?", "A list of search words was in the news in 2016. MacRumors wrote in June 2016 about a list that a Reddit user found in the first beta of iOS 10 and macOS Sierra. MacRumors wrote that the list appears to account for around 4,432 items, and that it was far from confirmed as accurate."),
            ("Is this page from Apple?", "No. We make Cloudfull. The steps that we call Apple's come from the Apple pages named below. The word lists are our own choice. Some clean words are also in the Threads post named below."),
        ],
        "modified": "2026-12-27",
        "updated_text": "Updated December 27, 2026",
        "sources_label": "Apple Support, six news and tips pages and one Threads post",
        "sources": ["searchphotos", "delete", "storage", "macrumorsutilities", "tomsguidecategories", "iphonelifeplate", "macrumors2016", "threadscleanwords", "idownloadblogsounds", "tapsmartsearch"],
    },
    {
        "slug": "camera-roll-games",
        "ct": "cfwas-g24",
        "published": "2026-12-27",
        "link": "3 party games with only your camera roll",
        "title": "3 New Year's Eve Games With Only Your Camera Roll",
        "desc": "No cards, no prep: 2 to 10 players and your phones. The rules of Keep or Delete, Guess the Year and First Reply Wins, for friends and families.",
        "h1": "3 New Year's Eve games with only your camera roll",
        "lead": "You need 2 to 10 people and the phones that are already in the room. There is nothing to buy. Games 1 to 3 need nothing to print. Game 4 is a bonus with two picture cards: save a card to your phone, show it on a second screen, or print it. Plan 10 to 20 minutes for each game. Each game uses the videos and photos in your own camera roll. One phone is enough for Game 1 and Game 2: the first step below shows how. All four games work with the Photos app that is on your iPhone, and you do not need Cloudfull. We make Cloudfull, an iPhone app that plays your camera roll as a feed. Cloudfull is free to start, then $9.99 once. It needs iOS 26.",
        "steps": [
            ("Do you want to play with one phone?", "Then play Game 1 or Game 2. For Game 3 and Game 4, everybody needs a phone. The owner of the phone is the host. The host takes one random video or photo, looks first, alone, and then turns the phone to the room. In Game 1, the host has 10 seconds to explain it, and then the room votes. In Game 2, the room guesses the year. After three turns, another player with a phone can be the host."),
            ("Do you want the room to see the video on a TV?", "Then choose the videos before the party, and watch all of them first, alone. On a TV, nobody can look first, because the room sees each video in the same second as you. So show only a video that you watched. Open it first, and check that no other video or photo shows on your screen. Then start the mirror. Stop the mirror before you swipe or go back to your library. On the TV, your fingers do not cover the date, so play only Game 1 there. Apple says that your iPhone and the TV need Wi-Fi turned on and the same network. Apple says that you need an Apple TV 4K or an AirPlay 2-enabled smart TV. To mirror your iPhone, open Control Center, tap the Screen Mirroring button, then choose your TV. To stop, open Control Center, tap the Screen Mirroring button, then tap Stop Mirroring. Notifications can show up on the TV, too: Apple says that they are allowed by default during Screen Mirroring. Before you start the mirror, go to Settings, tap Notifications, tap Screen Sharing, then turn off Allow Notifications."),
            ("How do you get a random video or photo in the Photos app?", "Swipe fast through your library. The person on your left says stop, and you stop with one finger. Tap the video or photo under your finger: Apple says that a tap on a photo shows it in full screen, and that a tap on a video plays it. For Guess the Year, tap the photo once more. Apple says that a tap on the photo hides the controls on the screen, and that a second tap shows them again. Check that the date is gone. If it is not, cover it with your thumb. After the guesses, swipe up to check the year: Apple says that this shows the details of a photo, such as the date and time that it was taken."),
            ("How do you get a random video or photo in Cloudfull?", "On a new install, the app opens on Videos, and the order is Random from the start. Videos play with sound, even when your iPhone is on silent: to turn the sound off, tap the speaker button at the top left. Swipe up for the next video. A video plays again and again until you swipe. If the filter button, the icon with three lines at the top, shows a number, tap it, then tap Reset. Then take the first video that you see. For photos, tap the round button with the video camera icon at the bottom right, then tap Photos. The Photos screen has its own filter button: if it shows a number, tap Reset there too. Live Photos also play on their own, with sound: to stop this, tap the Live Photos button at the top left. It turns on again when you come back to Photos. Then take the first photo that you see. Cloudfull shows the date and time of each photo and video. In Photos, they stand above the photo, and a line such as \"3 years ago\" stands below the photo, under the buttons. In Videos, they stand at the bottom left of the screen. So for Guess the Year cover these lines with your fingers, or use the Photos app."),
            ("How do you get a random video or photo on an Android phone?", "Use the photo app that is on the phone. Swipe fast, and stop with one finger. For Guess the Year, if you see the date, cover it with your thumb."),
            ("Game 1: Keep or Delete (3 to 10 players, good for friends).", "Hold up your random video. A photo is fine too. You have 10 seconds to save it: What is it? Why did you take it? Why must it stay? Then the room votes, thumbs up or thumbs down. You get one point for each video or photo that the room keeps. The first player with 3 points wins. The vote is only advice, and only the owner of the phone decides. In the Photos app, nobody taps Delete during the game. In Cloudfull, the owner can tap Keep or Delete after the vote, or do nothing. Turn the phone back to you first, or stop the mirror on the TV. After Delete, and after Keep on a photo, the next video or photo comes up at once. Delete puts it in the Bin of the app, and you can put it back. Keep adds it to an album in Photos with the name Cloudfull keeps. This is on by default. To turn it off, tap the round button at the bottom right, tap Settings, then turn off Add keeps to an album. With Limited access to your photos, Keep does not add it to the album."),
            ("Game 2: Guess the Year (2 to 10 players, good for families of all ages).", "Take turns. On your turn, hide the date as the steps above say, and hold up the video or photo. Count to three. Then the other players say a year out loud. Then show the date: take your fingers away, or swipe up in the Photos app. Each player with the right year gets 2 points, and each player one year off gets 1 point. A tip: look at the phones, the cars and the sofa. The first player with 10 points wins."),
            ("Game 3: First Reply Wins (2 to 10 players, good for the last hour before midnight).", "Everybody plays at the same time. Swipe until you see a person who is not at the party, who you still talk to, and who will be glad to get the video or photo. Send it to that person, and to nobody else, with two words: \"Remember this?\" Turn the sound on. The first reply wins. No reply by midnight? Then call them."),
            ("Game 4: Photo bingo (2 to 10 players, good for any hour of the evening).", "Each player needs a phone and a bingo card. Save the card to your phone, open it on a second screen, or print it. There are two cards below: Camera Roll Bingo and New Year's Eve Bingo. Pick one card, and use the same card for all players. The middle box is free. Everybody scrolls their own camera roll. When you find a photo or video that fits a box, mark that box with a pen, or remember it. Show it to the room. If you do not want to show it, only say \"got it\". The first player with a line of three boxes wins. A line goes across, down or corner to corner. Nobody taps Delete or Empty Bin during this game. The house rules below apply too. This game needs no app beyond the Photos app.", [
                ("bingo-card-1.png", "Camera Roll Bingo card with nine boxes: the moon, very small; where the car is parked; a dog that is not yours; six photos of one sunset; a free middle box that says this card, you just saved it; a screenshot, no idea why; your thumb, by mistake; food, before the first bite; a video of the floor.", 1080, 1350),
                ("bingo-card-2-new-years-eve.png", "New Year's Eve Bingo card with nine boxes: fireworks, but very blurry; a paper hat; the TV, filmed with a phone; a countdown on video; a free middle box that says this card, you just saved it; all smile, one blinks; food, before the guests; a friend who left at ten; a street with nobody on it.", 1080, 1350),
            ]),
            ("House rules for all four games.", "Your phone stays in your hand. Look first, alone. Everybody gets one skip for a dull video or photo. A video or photo that you do not want to show is always a free skip: swipe again, and nobody asks why. Nobody taps Empty Bin during the game. Do not film or post a video or photo of another person without a yes."),
        ],
        "faq": [
            ("Does every player need Cloudfull?", "No. All four games work with the Photos app, and one phone is enough for Game 1 and Game 2. Cloudfull is free to start, then $9.99 once."),
            ("What if a private video or photo comes up?", "You look first, so the room does not see it. Swipe again: a video or photo that you do not want to show is always a free skip, and nobody asks why. Would a person in it mind? Skip it too, for free. On a TV nobody can look first, so choose the videos before the party, and watch all of them first, alone. You can also hide photos before the party: open the photo in the Photos app, tap the More button, then tap Hide. Apple says: \"Hidden photos are moved to the Hidden collection. You can't view them anywhere else.\" Cloudfull does not ask Photos for hidden photos, so it does not show them."),
            ("Can I print the bingo cards?", "Yes. Under each card is a link, Save this card, to the picture file. Print the picture, save it to your phone, or keep it on a second screen. The game needs no app beyond the Photos app."),
            ("Can kids play?", "Yes. Guess the Year suits kids. The kids guess, and a grown-up holds the phone and looks at each video or photo first. Play Game 3 only on a grown-up's phone."),
            ("Can friends with an Android phone play?", "Yes. All four games work with the photo app of any phone. Cloudfull is only for iPhone."),
            ("What about older iPhones?", "Cloudfull needs iOS 26. On an older iPhone, play with the Photos app. The rules are the same."),
            ("Is a deleted photo gone?", "Not at once. In the Photos app, Apple says that a deleted photo stays in Recently Deleted for 30 days, unless iCloud is over its limit. Apple's iCloud storage page says: \"If you exceed your iCloud storage limit, your device immediately removes any photos and videos you delete and they won't be available for recovery in your Recently Deleted album.\" In Cloudfull, a tap on Delete puts the photo or video in the Bin of the app. Open the Bin with the box button at the top of the feed. You can put one item back: tap the round arrow on its thumbnail, or tap the thumbnail and then tap Restore. There is no button to put all items back. When you tap Empty Bin, your iPhone asks you to confirm the delete. Then the items go to Recently Deleted in the Photos app, the same as a delete in Photos. If iCloud is over its limit, Photos removes them right away, and you cannot get them back from Recently Deleted. So nobody taps Empty Bin during the game."),
            ("What does Cloudfull cost?", "Free to start, then $9.99 once. It is $29.99 if your photo library needs Apple's 6 TB plan, and $59.99 if it needs the 12 TB plan. Cloudfull has no sign-in of its own. Cloudfull never uploads your photos or videos."),
            ("Is a random photo from your camera roll a new idea?", "No. On December 27, 2015, Ryan Hoover wrote a post about a game called Camera Rollette. In it, a player scrolls through the camera roll in one big swipe and taps to stop on one random photo. The rules of the games on this page are different from his."),
            ("Is this page from Apple?", "No. We make Cloudfull. The quotes and the steps that we call Apple's come from the Apple pages named below. The facts about Cloudfull come from its own code."),
        ],
        "modified": "2026-12-27",
        "updated_text": "Updated December 27, 2026",
        "sources_label": "Apple Support, one blog post and the app's own code",
        "sources": ["photosview", "airplaymirror", "screensharing", "info", "deleteguide", "storage", "cancelsub", "camerarollette"],
    },
    {
        "slug": "live-photo-sound",
        "ct": "cfwas-g25",
        "published": "2026-12-27",
        "link": "How to hear the sound in a Live Photo",
        "title": "How to Hear the Sound in a Live Photo on iPhone",
        "desc": "Press and hold a Live Photo to play it. Apple's steps to find one and hear it, what can mute the sound, and how to turn it off before you share.",
        "h1": "How to hear the sound in a Live Photo on iPhone",
        "lead": "Yes, a Live Photo has sound. Apple says that a Live Photo captures what happens just before and after you take a photo, including the audio. In the Photos app, you press and hold the photo to play it. If you hear no sound, steps 3 to 6 list what to check, one by one. Here are Apple's steps, the things that can mute the sound, and one warning about private voices. Steps 1 to 6 work without Cloudfull. We make Cloudfull, an iPhone app that plays your camera roll as a feed. Cloudfull is free to start, then $9.99 once. It needs iOS 26.",
        "steps": [
            ("Find your Live Photos.", "Open the Photos app, then tap Collections. Scroll to Media Types, and tap Live Photos. Tap one of the photos to open it."),
            ("Play the Live Photo.", "Press and hold the screen to play the Live Photo. Apple says that your iPhone records what happens 1.5 seconds before and after you take a picture. That is about 3 seconds in all."),
            ("Check that the sound is not muted.", "Apple's steps: open the Live Photo in the Photos app, then tap the Edit button. Tap the Live Photo button. To mute a Live Photo, tap the Mute button at the top of the screen. Tap it again to unmute. Then tap Done."),
            ("Check the Live button.", "In the same edit view, Apple says: \"Make a still photo: Tap the Live button at the top of the screen to turn off the Live feature. The Live Photo becomes a still of its key photo.\" If the Live button is off, tap it to turn Live back on. Apple also describes a Live menu: open the Live Photo, then tap Live in the top-left corner. Apple says that Live Off \"Turns off the Live video playback feature or applied effect.\" To play it again, choose Live."),
            ("Check your iPhone.", "The iPhone Life site says: \"Before you begin, make sure your iPhone is not in Silent mode. In order to hear Live Photo audio, you'll need to have your ringer on.\" The Apple pages that we read do not say this. The site says that it tried its tip on iOS 17.4 or later. The same site says: \"If you're still having trouble hearing your Live Photo, make sure the volume is turned up and you're not connected to any Bluetooth speakers or headphones!\" We did not test these two tips."),
            ("Check how the Live Photo reached you.", "Apple says: \"If you share a Live Photo via Mail, the Live Photo is sent as a still image.\" Apple also says: \"When you receive a Live Photo on your iPhone or iPad via Messages, tap the photo to open it, then press and hold to see it come to life.\" Apple says that you can turn a Live Photo into a short video, for example to share with people not on Apple devices. Open the Live Photo, tap the More button in the top-right corner, then tap Save as Video."),
            ("Hear Live Photos in Cloudfull.", "On a new install, the app opens on Videos. Tap the round button with the video camera icon at the bottom right, then tap Photos. Live Photos play on their own, with sound. In the code of the app, the sound also plays when your iPhone is on silent, with one exception that a question below names. To stop them from playing on their own, tap the Live Photos button at the top left. It turns on again when you come back to Photos. To see only Live Photos, tap the filter button at the top of the Photos screen, then tap Live Photo under Type. Each photo has the buttons Keep, Album, Share and Delete. Delete puts the photo in the Bin of the app."),
        ],
        "faq": [
            ("Is there sound in a Live Photo?", "Yes. Apple says: \"A Live Photo captures what happens just before and after you take a photo, including the audio.\" Apple's page Take and edit Live Photos says that your iPhone records what happens 1.5 seconds before and after you take a picture."),
            ("Why does my Live Photo have no sound?", "Check these things, one by one. First the Mute button in the edit view. Then the Live button and the Live menu: a Live Photo that you turned into a still, or set to Live Off, does not move. Then the way it reached you: Apple says that a Live Photo that you share via Mail is sent as a still image. Then your iPhone: the iPhone Life site says to turn the ringer on and the volume up. The Apple pages that we read do not say whether silent mode stops the sound."),
            ("Can a private voice be in a Live Photo?", "Yes, it can. A Live Photo records sound around the moment. Apple's steps to share only the still photo: open the photo, then tap the Share button. Apple says: \"If you want to share the still photo and not the Live Photo, tap LIVE in the upper-left corner of the photo.\" You can also mute the Live Photo in the edit view before you share. We did not test whether a muted Live Photo stays muted in the copy that you send."),
            ("Does a Live Photo play with sound on a phone that is not an iPhone?", "We do not know. Apple says that you can turn a Live Photo into a short video to share with people not on Apple devices. Open the Live Photo, tap the More button, then tap Save as Video. We did not test the sound in that video."),
            ("Does Cloudfull play Live Photo sound when my iPhone is on silent?", "Yes, in the code of the app. Cloudfull plays the video part of a Live Photo with its own player, and that player keeps its sound when your iPhone is on silent. If the app cannot load the video part of a Live Photo, that Live Photo plays without sound when your iPhone is on silent. We read this in the code. We did not test it on an iPhone for this page. The Live Photos button at the top left stops the Live Photos from playing on their own, with sound. It turns on again when you come back to Photos."),
            ("What does Cloudfull cost?", "Free to start, then $9.99 once. It is $29.99 if your photo library needs Apple's 6 TB plan, and $59.99 if it needs the 12 TB plan. Cloudfull has no sign-in of its own. Cloudfull never uploads your photos or videos. It needs iOS 26."),
            ("Is this page from Apple?", "No. We make Cloudfull. The quotes and the steps that we call Apple's come from the Apple pages named below. The tips from iPhone Life come from the page named below. The facts about Cloudfull come from its own code."),
        ],
        "modified": "2026-12-27",
        "updated_text": "Updated December 27, 2026",
        "sources_label": "Apple Support, one tips page and the app's own code",
        "sources": ["livesupport", "livetake", "liveedit", "iphonelifesound"],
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

# Hand-made notes. Linked from the guides list only.
NOTES = [{"slug": "engineering", "link": "Engineering notes"}]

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


def flat_block(t):
    """The same rows as plain paragraphs (flat "p") or a list (flat "ul"), so nothing scrolls sideways."""
    lead = f"\n  <p>{esc(t['caption'])}</p>\n"
    if t["flat"] == "ul":
        body = "  <ul>\n" + "\n".join(f"    <li><strong>{esc(r[0])}</strong> {esc(r[1])}</li>" for r in t["rows"]) + "\n  </ul>\n"
    else:
        body = "".join(f"  <p><strong>{esc(r[0])}</strong> {esc(r[1])}</p>\n" for r in t["rows"])
    note = f"  <p class=\"note\">{glue(t['note'])}</p>\n" if t.get("note") else ""
    return lead + body + note


def table_block(t):
    """A data table with a caption, a header row, and a note. Store links become App Store links."""
    def cell(c, name=""):
        if c.startswith("https://apps.apple.com/"):
            return f"<a href=\"{html.escape(c, quote=True)}\" aria-label=\"{html.escape(name + ' on the App Store', quote=True)}\">App Store</a>"
        return esc(c)
    if t.get("flat"):
        return flat_block(t)
    head_cells = "".join(f"<th scope=\"col\">{esc(h)}</th>" for h in t["head"])
    rows = "\n".join(
        ("        <tr class=\"ours\"><th scope=\"row\">" if r[0].startswith("Cloudfull") else "        <tr><th scope=\"row\">") + esc(r[0]) + "</th>" + "".join(f"<td>{cell(c, r[0])}</td>" for c in r[1:]) + "</tr>"
        for r in t["rows"]
    )
    note = f"  <p class=\"note\">{glue(t['note'])}</p>\n" if t.get("note") else ""
    return f"""
  <div class="tablewrap{' narrow' if t.get('narrow') else ''}" tabindex="0" role="region" aria-label="{html.escape(t.get('label', 'Price table'), quote=True)}">
    <table>
      <caption>{esc(t['caption'])}</caption>
      <thead>
        <tr>{head_cells}</tr>
      </thead>
      <tbody>
{rows}
      </tbody>
    </table>
  </div>
{note}"""


def pictures(pics):
    """Optional third item of a step: pictures, each with a Save link under it."""
    out = ""
    for src, alt, w, h in pics:
        out += (f"\n      <figure class=\"pic\"><img src=\"{src}\" alt=\"{attr(alt)}\" width=\"{w}\" height=\"{h}\" loading=\"lazy\">"
                f"<figcaption><a href=\"{src}\">Save this card</a></figcaption></figure>")
    return out + "\n    "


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
    steps = "\n".join(f"    <li><strong>{esc(b)}</strong> {glue(t)}{pictures(p[0]) if p else ''}</li>" for b, t, *p in g["steps"])
    faq = "\n".join(
        f"  <details class=\"card\">\n    <summary>{glue(q)}</summary>\n    <p>{glue(a)}</p>\n  </details>"
        for q, a in g["faq"]
    )
    others = [o for o in GUIDES if o["slug"] != g["slug"]] + [OWNER_GUIDE]
    more = "\n".join(f"    <li><a href=\"../{o['slug']}/\">{glue(o['link'])}</a></li>" for o in others)
    tools = "\n".join(f"    <li><a href=\"../{t['slug']}/\">{glue(t['link'])}</a></li>" for t in TOOLS)
    sources = " &middot; ".join(f"<a href=\"{html.escape(A[k][1], quote=True)}\">{esc(A[k][0])}</a>" for k in g["sources"])
    table_html = table_block(g["table"]) if g.get("table") else ""
    after = g.get("table_after")
    after_html = (f"\n  <h2>{esc(after['heading'])}</h2>" + table_block(after)) if after else ""
    store = html.escape(STORE.format(ct=g["ct"]), quote=True)
    body = f"""<body>
<main>
  <a class="back" href="../guides/">&larr; Guides</a>
  <h1>{esc(g['h1'])}</h1>
  <p class="lead">{glue(g['lead'])}</p>
{table_html}
  <ol class="steps">
{steps}
  </ol>
{after_html}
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
    notes = "\n".join(
        f"    <li><a href=\"../{n['slug']}/\">{glue(n['link'])}</a></li>"
        for n in NOTES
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

  <h2>How it is built</h2>
  <ul class="guides">
{notes}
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

/* Data table (price guide). */
.tablewrap{overflow-x:auto;-webkit-overflow-scrolling:touch;margin:16px 0}
table{border-collapse:collapse;width:100%;min-width:860px;font-size:15px}
caption{text-align:left;color:var(--muted);padding-bottom:8px}
th, td{padding:8px 10px;text-align:left;vertical-align:top;border-bottom:1px solid var(--border)}
thead th{font-weight:600;white-space:nowrap}
tbody th{font-weight:600}
/* Picture cards inside a step (camera-roll-games). */
.pic{margin:12px 0 0 -24px}
.pic img{display:block;max-width:100%;height:auto;border-radius:12px}
.pic figcaption{margin-top:6px;font-size:14px}
.tablewrap.narrow table{min-width:560px}
.tablewrap:focus-visible{outline:2px solid currentColor;outline-offset:2px}
tr.ours th, tr.ours td{font-weight:700;background:var(--card);border-top:2px solid var(--fg);border-bottom:2px solid var(--fg)}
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
