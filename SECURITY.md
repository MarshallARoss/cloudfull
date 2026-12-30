# Security

## Our server: get.cloudfull.app

The friend offer ("Give a month, get a month") uses one server of our own. Photos, price screens and purchases work when it is down.

What the app sends:

- A read of the on and off switches (`/config/v1.json`, or `/config/v1-test.json` for TestFlight and test copies). It holds no id.
- After you share your link or add a friend's code, and one time after you install Cloudfull again: Apple's signed `AppTransaction`, which holds Apple's number for your copy of Cloudfull. It is the only proof of who calls. There is no account.
- With it, as needed: the code, how you added it (link, paste or typed) and when, your kind of plan (monthly, trial, Lifetime, early, family or none), and the numbers of friends that you have seen.
- The push address of your iPhone, only if you ask for messages about friends.
- A request to delete your data, when you ask for it at `get.cloudfull.app/delete`.
- The App Clip sends the code of the link and one of two words: the card opened, or "Get the app" was tapped.

What the app never sends to this server: photos, videos, or anything about your library; your name, email address or contacts; your location; your payments or card data; the usage record or its install id.

The server asks Apple if a purchase was made. It does not take that from the app.

## Report a vulnerability

Do not report security problems in public issues.

Use GitHub's private reporting:

1. Go to the [Security tab](https://github.com/MarshallARoss/cloudfull/security) of this repository.
2. Click **Report a vulnerability**.
3. Describe the problem, the affected version, and the steps to reproduce it.

If you cannot use GitHub, email fluffy@cloudfull.app.

You get a reply within 7 days. Please give us a reasonable time to fix the problem before you disclose it.

## Supported versions

Only the latest version on the App Store and the `main` branch get security fixes.

## Scope

In scope: the Cloudfull iOS app and its App Clip in this repository, the website in `docs/`, and our server at `get.cloudfull.app`. The server code is not in this repository.

Out of scope: Apple services that the app uses (PhotoKit, CloudKit, Apple Maps). Report those to Apple.
