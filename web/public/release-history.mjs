export const knownBuilds = [
  {
    "build": 124,
    "url": "https://echo-app-guide.lunarguide1.chatgpt.site/downloads/Echo-Android-124.apk",
    "notes": "#history-title",
    "prerelease": true,
    "size": 123507998,
    "digest": "4d7541757e62bfd3038d130a60a4c02dd21f8be4037c84481c05ff9705679fc2",
    "date": "2026-12-03T01:13:00Z",
    "body": "### Fixed\n- If the direct connection to Echo’s server times out, Android can connect through the official Echo website. Both routes use the same accounts.\n\n### Tested\n- A test account registered through the website API signed in on Android with the same email and password over a simulated slow mobile connection.\n\n### Updating\n- Open the signed APK and choose Update over your existing Echo installation."
  },
  {
    "build": 120,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-120/Echo-Android-120.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-120",
    "prerelease": true,
    "size": 123507998,
    "digest": "bc9b0881a63d4b2bc0f81993f31c0055b36cfe2cc723d9921dfcab007f010ad7",
    "date": "2026-12-01T04:26:38Z",
    "body": "### Fixed\r\n- Echo retries your saved sign-in when the server becomes reachable again, including on phones without a saved offline profile.\r\n- Echo can reconnect while it recovers older download records.\r\n- Tapping Download tries Echo’s server while Android is checking an active connection. If the file-size check times out, Echo can still request the authorized download.\r\n\r\n### Offline use\r\n- Previously loaded chats and downloaded voice notes, pictures, and videos keep their existing offline access rules. Automatic downloads still follow your data preferences.\r\n\r\n### Updating\r\n- Open Echo-Android-120.apk and choose **Update** over your existing installation to keep your app data.\r\n\r\n### Verification\r\n- The Flutter client reached the live Echo API with offline support enabled. All 22 focused session and offline-media tests passed. Physical Galaxy A16 upgrade and playback remain unverified."
  },
  {
    "build": 119,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-119/Echo-Android-119.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-119",
    "prerelease": true,
    "size": 123507998,
    "digest": "9268ee5acdef182f86a513450663091368eaee3c2b259ebf640523e8f1775622",
    "date": "2026-11-30T05:43:04Z",
    "body": "### Known connection issue\r\n- On some Android phones, Build 119 can show Echo as offline or fail to open online media while the phone has a connection.\r\n- [Build 120](https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-120) is available with connection recovery changes. Open its APK and choose **Update** over Build 119 to keep local app data.\r\n\r\n### New\r\n- Choose which chat media Echo automatically downloads on Wi-Fi, mobile data or roaming. Set a file-size limit for each connection.\r\n- Echo drafts keep unfinished writing and the original video on the phone. Open Echo Drafts to continue editing or retry publishing.\r\n\r\n### Improved\r\n- The active tab uses Echo’s deep orange in light mode.\r\n- Chats and Groups have taller conversation rows. Community, Marketplace, You, and the Echo and video editors have more room between items.\r\n- The five Community actions remain on a single line. Family Link appears first in You, followed by Wallet.\r\n- Chat downloads shows permanent downloads, temporary files and incomplete downloads separately.\r\n\r\n### Fixed\r\n- Eligible existing photos, voice notes, videos and documents move to encrypted storage scoped to your account. Downloads use stable attachment IDs and can resume where the server supports partial transfers.\r\n- Echo and Marketplace drafts save on the device. Publishing can resume from the last completed attachment. An interrupted video file retries from the start.\r\n\r\n### Updating\r\n- Install the update over your existing Echo app to keep local files and drafts.\r\n- Use You → Data and storage → Chat downloads to open saved copies or clear only temporary cache.\r\n\r\n### Testing\r\n- Offline playback passed immediately after updating from Build 116 on an Android 10 emulator. Offline access after reboot and clearing the temporary cache still needs confirmation on a phone."
  },
  {
    "build": 116,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-116/Echo-Android-116.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-116",
    "prerelease": true,
    "size": 122770718,
    "digest": "58cb0a6c98de189c9e2eb4496cf3d6c413c65050a0abfd6904e0a59ebc5b4ad2",
    "date": "2026-11-26T22:50:11Z",
    "body": "### New\r\n\r\n- Choose English, French or your phone language under You → Language.\r\n- Translate text between English and French from a message’s menu in direct and group chats. Translation runs on the phone after it downloads the language files.\r\n- Save your birthday under You → Birthday, receive a private greeting from Echo and choose whether to share it with your groups. Group members can select a birthday wish that mentions you.\r\n\r\n### Improved\r\n\r\n- Chats, conversations, Groups and Community now use the warm cream and ivory palette.\r\n- Birthday gifts use the sender’s Echo Wallet with a 70/20/10 split. Live sending requires configured and enabled wallets.\r\n- New screens and key app controls support French. Some older screens and server messages remain in English.\r\n\r\n### Fixed\r\n\r\n- New requests for private chat photos and thumbnails respect blocks.\r\n- Supported native realtime connections use an authorization header for the session.\r\n\r\n### Updating\r\n\r\nOpen the signed APK and choose Update. This release supports in-app birthday notices. Physical-device translation and install checks are still pending."
  },
  {
    "build": 115,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-115/Echo-Android-115.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-115",
    "prerelease": true,
    "size": 56957541,
    "digest": "9d81547fb6ae0ff90197a8187947049ec7f6215209aeb0b6753c77e89833defd",
    "date": "2026-11-26T12:45:15Z",
    "body": "### New\r\n\r\n- All and Unread filters in Chats, with search across loaded conversations.\r\n- Group rows show the latest visible sender and message, the time, and available unread counts.\r\n- Message text drafts stay available when you leave and reopen a conversation during the same session.\r\n\r\n### Improved\r\n\r\n- Community shows more Echoes sooner. Like, Comment, ReEcho, Share and Save stay in one row when available. The row adapts to narrow screens and larger text.\r\n- Chats and Groups use shorter rows, clearer timestamps and accessible action menus. Conversations use grouped bubbles and a compact composer.\r\n- You puts profile actions, saved Echoes, orders, businesses and downloads within easier reach. Settings are grouped by purpose.\r\n\r\n### Fixed\r\n\r\n- Community actions no longer wrap to a second line. Labels and controls adapt to smaller screens.\r\n- Group previews follow membership and message visibility rules, including blocked messages.\r\n\r\n### Updating\r\n\r\nOpen the downloaded APK and select **Update** when Android prompts. This signed testing build uses the existing Echo package and release certificate. Physical-device upgrade and low-end performance checks are pending."
  },
  {
    "build": 114,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-114/Echo-Android-114.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-114",
    "prerelease": true,
    "size": 56793701,
    "digest": "dc3a289963657dcb986cc816acbad448c49614fc6afb6561bfdf26dd7efc04d7",
    "date": "2026-11-26T03:37:17Z",
    "body": "### What’s new\r\n\r\n- New light and dark themes, clearer sign-in and onboarding, and navigation that keeps your place.\r\n- Refreshed Community feed, Echo composer, profiles, notifications, and settings.\r\n- Chat attachments stay available to retry after a connection interruption. Data Saver waits for you to press Play before loading videos.\r\n\r\n### Updating from build 113\r\n\r\nOpen `Echo-Android-114.apk` on your Android phone and choose **Update**. Keep your existing Echo installation. This APK is signed with the same release certificate and uses a higher Android version code.\r\n\r\nThis is a signed testing release. Physical-device upgrade and accessibility checks are still outstanding."
  },
  {
    "build": 113,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-113/Echo-Android-113.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-113",
    "prerelease": true,
    "size": 56199781,
    "digest": "160d51bd0483cd5721b200ea1d7d5439dfa920cf9917f1b1d96dc25832025e5b",
    "date": "2026-11-25T17:14:04Z",
    "body": "Open a written Echo and tap Share. Choose Share written text to send the original words, or Share as Echo Card to preview and share the writing as an image. Long Echoes are split into cards with the original author credited. The author’s export settings control who can share the writing.\r\n\r\nThis update restores the original Sankofa bird and community artwork with the Echo name and improves typography and spacing in the app.\r\n\r\nDownload Echo-Android-113.apk and choose Update if you already have an official signed build installed."
  },
  {
    "build": 112,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-112/Echo-Android-112.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-112",
    "prerelease": true,
    "size": 56105467,
    "digest": "fc83bd498e3d776a5478098d23afd8fd78fbc681e3cc8882b67130ad5f41c959",
    "date": "2026-11-25T13:53:44Z",
    "body": "Echo is the new name for Sankofa Connect. Connecting Beyond Our Imaginary Boundaries.\r\n\r\nThis signed Android test build includes Echoes and ReEchoes, mixed-media galleries, and creator-authorized watermarked downloads and Echo Cards.\r\n\r\nDownload the APK and open it from Downloads. If you have the official build 111 installed, choose Update to keep your app data. Test account restoration after a restart, ReEcho notifications, and photos and voice notes on your mobile connection."
  },
  {
    "build": 111,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-111/Sankofa-Connect.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-111",
    "prerelease": false,
    "size": 56502693,
    "digest": "2e63d72d7ea328360cd3155036cc7c36fbc48a7cd1628bb18fd928b293340cd0",
    "date": "2026-11-24T21:29:11Z",
    "body": "This build fixes Android APK packaging for devices that use 16 KB memory pages. Download Sankofa-Connect.apk below and open it from your Downloads folder. If you already have the official signed version installed, update it in place to keep your app data."
  },
  {
    "build": 110,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-110/Sankofa-Connect.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-110",
    "prerelease": false,
    "size": 56456831,
    "digest": "5f27adde351317521334114b98419840b99dc64fcc19cee426e3797e00228560",
    "date": "2026-11-24T19:36:18Z",
    "body": "Download Sankofa-Connect.apk below and open it on your Android phone.\r\n\r\n- Open saved chats while reconnecting on weak mobile data.\r\n- Find downloaded photos, videos, and voice notes in You → Chat downloads.\r\n- Read and open alerts from the updated in-app notification inbox.\r\n- Forward group text and voice notes, and manage muting and admin-only posting.\r\n- See who viewed or liked your status. Edit videos with filters, stickers, captions, and covers."
  },
  {
    "build": 109,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-109/Sankofa-Connect.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-109",
    "prerelease": false,
    "size": 56194597,
    "digest": "721807d9f378a8c2b7f27772198813e5f21d027d1b7b42ab2e4fc4b2601d9205",
    "date": "2026-11-22T23:48:42Z",
    "body": "Download Sankofa-Connect.apk under Assets, then open it on your Android phone.\r\n\r\n- Phone and email signup can recover from a lost response on an intermittent connection.\r\n- The app makes fewer requests to restore a saved session.\r\n- The password checklist shows which requirements are met while you type."
  },
  {
    "build": 108,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-108/Sankofa-Connect.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-108",
    "prerelease": false,
    "size": 56177848,
    "digest": "4c7e177bd484e714d63d542463f61ee075eec32124462db4e6f98d2dda0bf6cc",
    "date": "2026-11-22T23:16:59Z",
    "body": "Download Sankofa-Connect.apk under Assets, then open it on your Android phone.\r\n\r\n- Group voice notes, group photos, admin roles and invitation links\r\n- Smaller recordings and better recovery from intermittent connections\r\n- Opt-in discovery for saved phone contacts\r\n- Marketplace stock filtering and nearby sorting"
  },
  {
    "build": 107,
    "url": "https://github.com/VNACI/sankofa-connect-downloads/releases/download/android-build-107/Sankofa-Connect.apk",
    "notes": "https://github.com/VNACI/sankofa-connect-downloads/releases/tag/android-build-107",
    "prerelease": false,
    "size": 55169251,
    "digest": "3db0bff0f7f7c6f516652492ded6be421aeff8c747eaa376bff607b007f767e4",
    "date": "2026-11-21T12:21:29Z",
    "body": "Download **Sankofa-Connect.apk** under Assets. Open the downloaded file on your Android phone to install Sankofa Connect.\r\n\r\nThis is the signed Android test build, with video likes, comments, sharing, and creator-controlled downloads and following.\r\n\r\nSHA-256 `3db0bff0f7f7c6f516652492ded6be421aeff8c747eaa376bff607b007f767e4`"
  }
];
