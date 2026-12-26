# Install Wrist

GitHub builds Wrist, but Apple only lets a device install an app that is signed with its owner's Apple Account. So there is one step on a computer: signing. After that Wrist runs without it.

Pick a way:

- **[Sideload the IPA](#sideload-the-ipa):** no Xcode, works on a Mac, Windows or Linux
- **[Xcode](#with-xcode):** if you have it already
- **[TestFlight](#with-testflight):** installs over the air, needs the paid membership

| | Free Apple Account | Apple Developer Program (paid) |
| --- | --- | --- |
| Install on your own iPhone and watch | Yes | Yes |
| Works for | 7 days, then install again | 1 year, or 90 days per TestFlight build |
| TestFlight | No | Yes |

For everyday use, the paid membership is the practical choice.

## Sideload the IPA

The tool must keep the watch app inside the IPA. Many tools remove it. [WatchBridge](https://github.com/AdminZachary/WatchBridge) is an open-source one made for this. It is not part of Wrist, and Wrist has **not been installed with it yet**. You sign in to it with your Apple Account, so read about it and decide whether you trust it.

1. Download `Wrist-unsigned.ipa` from the [latest release](https://github.com/palermostest25/T3-Wrist/releases/latest), and WatchBridge from [its releases](https://github.com/AdminZachary/WatchBridge/releases/latest).
2. Connect your iPhone with a cable, unlock it and trust the computer. Keep your watch unlocked and nearby.
3. In WatchBridge, pair the watch and request **Developer Mode**. On the watch, open **Settings → Privacy & Security → Developer Mode**, turn it on, let the watch restart and confirm.
4. Sign in with your Apple Account, choose `Wrist-unsigned.ipa` and install.
5. On the iPhone, trust your certificate in **Settings → General → VPN & Device Management**, and turn on Developer Mode in **Settings → Privacy & Security**.

With a free account you repeat step 4 within 7 days, or leave WatchBridge installed to renew by itself. Your sign-ins stay.

If the complication always says **Open Wrist**, the tool couldn't add the app group that it needs. The app itself works without it.

## With Xcode

You need a Mac with Xcode 26, your iPhone and your paired watch.

1. Turn on **Developer Mode** on both devices: **Settings → Privacy & Security → Developer Mode**. It appears after the device has been connected to Xcode once.
2. Clone the repository:

   ```sh
   git clone https://github.com/palermostest25/T3-Wrist.git
   cd T3-Wrist
   ```
3. Create `apps/config/Signing.local.xcconfig` with your own identifier and team. Git ignores this file.

   ```
   WRIST_BUNDLE_ID = com.yourname.wrist
   DEVELOPMENT_TEAM = ABCDE12345
   ```

   Your team ID is in **Xcode → Settings → Accounts**, or on [developer.apple.com/account](https://developer.apple.com/account) under Membership.
4. Open `apps/Wrist.xcodeproj`, choose the **Wrist** scheme and your iPhone, and press Run. Xcode creates the certificates and profiles.
5. Install the watch app: open Apple's **Watch** app on your iPhone, find Wrist under **Available Apps** and tap **Install**. You can also run the **WristWatch** scheme on your watch.

Then [connect your environments](setup.md).

## With TestFlight

This needs the paid membership. Installing and updating then works without a cable.

1. Set up `Signing.local.xcconfig` as above.
2. In [App Store Connect](https://appstoreconnect.apple.com), create an app with your `WRIST_BUNDLE_ID`.
3. In Xcode, choose the **Wrist** scheme and **Any iOS Device**, then **Product → Archive**.
4. In the Organizer, choose **Distribute App → TestFlight Internal Only**. The archive contains the iPhone app, the watch app and the complication.
5. In App Store Connect, add yourself to an internal testing group. Install Wrist from TestFlight on your iPhone. The watch app installs with it.

Raise `CURRENT_PROJECT_VERSION` in `apps/project.yml` and run `scripts/generate-project.sh` before each new upload.

If you distribute it to other people, keep the name, icon and "unofficial" wording clear of T3 Tools' brand. T3 Code's code is MIT licensed, its trademarks are not.

## The files in a release

Each [release](https://github.com/palermostest25/T3-Wrist/releases) has two compiled builds:

- `Wrist-unsigned.ipa` has the iPhone app, the watch app and the complication. It must be [signed as you install it](#sideload-the-ipa).
- `Wrist-simulator.zip` has both apps for the iOS and watchOS simulators.

## Updates

Install the new IPA the same way, pull the new version and run it again, or upload a new TestFlight build. Your sign-ins and settings stay, as long as the bundle identifier is the same. To go back, install an older release.
