# Thingsbook for iPhone & iPad (No App Store Required)

Every Thingsbook GitHub Release automatically builds and attaches **`Thingsbook-iOS.ipa`** (`Thingsbook-iOS-vX.Y.Z.ipa`) alongside the macOS `.dmg` and Android `.apk`.

You can install it privately on your iPhone tomorrow using **any** of the methods below — **no App Store publication required**.

---

## Option 1 — No Xcode Needed (Sideload `.ipa` in 2 Minutes, $0 Free Apple ID)

1. Download **`Thingsbook-iOS.ipa`** from the latest GitHub Release:
   `https://github.com/petrosvassiliou/thingsbook-android/releases/latest`
2. On your iPhone (`iOS 16+ / 17+ / 18+`), enable **Developer Mode** once:
   - Open **Settings → Privacy & Security → Developer Mode** → toggle **On** and restart.
3. Install using **AltStore Classic**, **SideStore**, or **Sideloadly** on your Mac:
   - **Sideloadly (Fastest 1-click USB/Wi-Fi install):** Open Sideloadly, drag **`Thingsbook-iOS.ipa`** onto the window, enter your Apple ID, and click **Start**.
   - **AltStore / SideStore (Automatic background 7-day refresh):** Open AltStore or SideStore on your iPhone, tap **My Apps → `+`**, and pick **`Thingsbook-iOS.ipa`** (subsequent updates can be installed in 1 tap directly inside **Thingsbook → Settings → App Updates → Install via SideStore / AltStore**).
4. First launch on Free Apple ID:
   - Go to **Settings → General → VPN & Device Management → Developer App (your Apple ID)** → tap **Trust**.

---

## Option 2 — Direct Install from Xcode (Free Apple ID or €99 Developer Account)

If you have Xcode installed on your Mac:

1. Open `ios/ThingsbookIOS.xcodeproj` in Xcode.
2. Select the **ThingsbookIOS** target → **Signing & Capabilities**:
   - Select your **Team** (Personal Team for free Apple ID, or your paid Apple Developer Team).
   - If using a free Apple ID, append your initials to **Bundle Identifier** (e.g. `com.thingsbook.ios.pv`) so Apple registers a unique provisioning profile for your account.
3. Connect your iPhone via USB (wireless Wi-Fi debugging works automatically after the first run), select your iPhone in the top toolbar, and press **`⌘R` (Run)**.

---

## Option 3 — Private TestFlight ("Internal Testing", €99/yr Developer Account)

- In Xcode, choose **Product → Archive → Distribute App → TestFlight (Internal Only)**.
- Internal Testing requires **zero App Store Review**, never lists the app publicly, and lets you update from anywhere via Apple's official **TestFlight** app (each build stays valid for 90 days).

---

## Feature Parity Included in `ThingsbookIOS`

- **All GTD Smart Views:** Inbox, Today (with Workload Capacity & Interactive Timeblocking Timeline), This Evening, Upcoming, Anytime, Someday, Logbook, Trash, and Custom Perspectives
- **Projects & Areas:** Progress pie rings, collapsible Phases (Headings), swipeable **Kanban Board**, and **Gantt Roadmap** with 1-tap PDF export
- **Real-Time Cloud Sync:** Instant bidirectional sync with macOS & Android (`Firebase` + `ntfy` wake stream + 1-tap **Continue with Google** via native `ASWebAuthenticationSession`)
- **Calendars & Capture Bridges:** 2-Way **"Thingsbook" Google Calendar** sync, **Google Tasks → Inbox**, **Apple Calendar**, and **Apple Reminders** (`EventKit`)
- **Voice & Gemini AI:** Speech-to-Text Quick Capture, Magic Checklist Breakdown, Brain Dump → GTD, AI Project Architect, Plan My Day, and Logbook Reflection
- **Security & Backups:** Face ID / Passcode App Lock, full `.tbbackup` (`THINGSBOOK_BACKUP_V1` AES-256-GCM) cross-platform backup/restore, and CSV import/export
