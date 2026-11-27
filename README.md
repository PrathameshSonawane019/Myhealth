# Transformation

Transformation is an Android-first Flutter diary for the Samsung Galaxy S24 Ultra. Phase 4 adds workout logging, timed walks, an audio library, and progress views. The diary also includes nutrition, hydration, and optional Astra coaching.

## Build and verify

The build uses Flutter 3.44.8 stable, Dart 3.12.2, JDK 17.0.20, Android SDK 36 (platform revision 2), Android Build Tools 36.0.0, NDK 28.2.13676358, Gradle 9.1.0, and Android Gradle Plugin 9.0.1. The app supports Android API 26 and higher and targets API 36.

```powershell
flutter pub get
dart format --output=none --set-exit-if-changed lib test
python -B -m unittest discover -s gateway/tests -v
flutter analyze
flutter test
flutter build apk --debug --flavor personal
```

The personal APK is emitted at `build/app/outputs/flutter-apk/app-personal-debug.apk`. Dependency versions are locked in `pubspec.lock`, including Camera 0.12.2, Image Picker 1.2.4, Drift 2.35.4, sqlite3 3.5.2, timezone 0.11.2, intl 0.20.3, and uuid 4.6.0. Android barcode decoding uses ZXing 3.5.4. Build tools may download dependencies for the initial build. The app stores daily entries, photos, meal plans, and groceries locally.

## Personal and fixture data

The personal app uses Android package `de.sonawane.transformation`. A fresh install begins at setup with an empty measurements history and blank daily targets. The proposed goal has a separate confirmation. The default morning prompt runs until noon in Europe/Berlin and can be adjusted in the routine.

To build with a private starter profile, use `flutter build apk --debug --flavor personal --dart-define-from-file=.private/personal-profile.json`. The file holds one key, `TRANSFORMATION_PERSONAL_SETUP`, whose value is a JSON string with `name`, `gym`, `diet`, `goal`, optional `stretch`, `checkpoint`, `baselineDay`, and a `measurements` map keyed by metric. The starter profile initializes a fresh diary. Keep the file and APK local because the build embeds those values.

Run the fixture flavor with `flutter run --flavor fixtures`. It installs alongside the personal app as `de.sonawane.transformation.fixtures` and shows a development label. Each flavor opens a different SQLite file under Android’s private no-backup directory. Each file also records its profile type. Automated tests create in-memory or temporary databases.

The personal app keeps its Android package ID. The current SQLite schema is version 5 and preserves earlier diary records and Coach preferences. The fixture flavor uses a separate diary and local development replies.

## Daily flow

- **Today** shows the check-in first on an unused morning. Each answer saves immediately. The plan stays accessible after skipping or answering.
- **Daily plan** uses confirmed training days and shows meal and water shortcuts. Plan B previews a shorter session, a move later that day, or rest. The confirmed revision retains the earlier plan and recorded session status.
- **Pain and strain** stores the original report and each update. A relevant active report takes priority over the planned movement. A resolved report stays in history and can be linked to a recurrence.
- **Food** accepts decimal commas and supports per-100-g, per-100-ml, serving and package values. A unit conversion requires a source-declared size. Repeat uses the latest confirmed portion. Estimates and per-nutrient coverage stay visible in the diary.
- **Hydration** provides quick and custom amounts, an optional usual amount, date and time corrections, and Undo. An optional Android reminder uses one chosen Berlin time and skips delivery after a drink in the preceding 90 minutes.

## Food, recipes, and shopping

- **Capture and review.** Open **Log food** from Today or the diary. Choose **Label**, **Barcode**, or **Meal photo**. The app remembers the chosen mode. Barcodes look up matching labels in your saved foods. For a label or meal photo, **Analyze photo** lets you inspect the outgoing crop before sending it. **Describe or dictate food** accepts an editable description. Check the returned source, original units, and uncertainties. Add or correct values, confirm the portion, and save. Unknown nutrition fields remain blank. Photo estimates retain their source label. Manual entry remains available offline.
- **Saved foods and recipes.** Open **Saved meals** to search, favorite, edit, or log a portion. Add recipe ingredients from saved foods, capture a label, or enter ingredients manually. Log a portion against the finished weight or declared servings. Nutrition uses the pinned ingredient versions. A nutrient with incomplete coverage stays unknown.
- **Meal suggestions.** Open **Plan my meals**, choose a style, and review one option for each remaining meal. Apply your choices with **Use plan**. Today and the daily plan show planned and logged meals separately. A confirmed swap changes that meal’s linked grocery quantities.
- **Grocery list.** Confirm availability with **Need it** or **Have it**. **Bought** and **Have it** move rows to **Checked items**, and **Undo** restores the prior state. Add and edit manual items alongside linked ingredients.

## Coach and voice

- **Coach** accepts typed messages and editable dictation. Each send shows the options for sharing today's summary and the prior exchange. **Evidence** shows the records used. **Ask about meals** considers remaining slots, listed preparation times, and confirmed ingredient availability.
- Plan proposals show the current and proposed values. **Apply change** rechecks the plan and current constraints. The local pain and strain rules guide affected movement. Meal changes use your existing grocery reconciliation.
- **Review my week** shows the diary summary locally. Generating the draft sends that summary to the gateway. It produces a review you can read or listen to.
- Dictation uses the on-device Android speech recognizer on API 31 or higher. Read-aloud uses an installed offline Android voice. Set English or German under **Coach settings**. Android requests the microphone when you first dictate. You can edit the transcription before sending.

## Training, walks, and progress

- **Train** shows a dated training week. Review a starter template, choose the short workout, or preview and confirm a move to a new time or day. **Live workout** prefills the last logged load and reps. Completing a set saves it and starts rest. You can undo the latest set, extend or end rest, swap before logging sets for an exercise, and finish partial. A pain report from the workout pauses it and links the exercise. The timer and saved sets restore from the diary.
- **Walk and listen** opens from Today or Train. Choose a duration, start, pause, resume, and save the actual time with an optional effort rating. Playback and walking have separate controls.
- **Audio library** accepts local audio selected through Android’s file picker. It saves the episode order and remembers positions. If a file moves, relink the episode to keep its position. Android’s media session exposes playback controls during background playback. [Android media controls](https://developer.android.com/media/implement/surfaces/mobile)
- A saved **YouTube playlist** opens in YouTube or a browser. YouTube manages its playback position and account features. The app uses files you select for offline listening. [YouTube background play](https://support.google.com/youtube/answer/6308116)
- **Progress** shows dated weight, waist, estimated body fat, heaviest logged loads by exercise, and body check-ins. The weight chart shows a seven-day average when at least three distinct weigh-in days support it. Measurements can be corrected with the original record retained. Progress photos are optional private copies. **Weekly review** works offline for current and past weeks and offers an optional Coach draft.

## Health Connect steps

Tap **Steps** on Today, then **Allow steps** and grant the Android read permission. The same total appears on **Walk and listen**. The app uses Health Connect’s aggregate for the current Berlin calendar day, so overlapping sources follow your Health Connect priority settings. This connection uses the Android 14 or newer system service. [Android Health Connect aggregation](https://developer.android.com/health-and-fitness/health-connect/aggregate-data)

The app refreshes while in use and when you return to it. The step screen shows the last successful check and offers **Refresh steps** and **Manage Health Connect access**. Step totals are saved in the private diary.

## Connect the private gateway

Run the Python 3.11+ gateway on a private host reachable from the phone over HTTPS. Supply `OPENAI_API_KEY` to the gateway process through the host's secret settings. The OpenAI project needs access to `gpt-6.2-astra`. The gateway also supports a loopback listen socket behind a trusted HTTPS reverse proxy with `serve --behind-proxy`. Use the proxy's request limits and keep body and authorization logging disabled.

```text
python -m gateway.server --state /private/transformation/state.sqlite3 serve --host 0.0.0.0 --port 8443 --tls-cert /private/transformation/fullchain.pem --tls-key /private/transformation/key.pem
python -m gateway.server --state /private/transformation/state.sqlite3 create-enrollment
```

In **Coach settings**, enter the HTTPS origin and the one-time enrollment code. The code expires after 20 minutes. The app stores its installation credential with Android Keystore protection. Disconnect clears the credential on the phone. To revoke it on the host, copy the installation ID from settings and run `python -m gateway.server --state /private/transformation/state.sqlite3 revoke INSTALLATION_ID`.

The gateway hashes enrollment codes and installation credentials. It stores request IDs and timestamps to enforce limits. Operational logs contain routes, status codes, and elapsed time. Prompts, photo crops, and provider replies pass through during the request. Responses use `store=false`. OpenAI's retention and abuse monitoring depend on the project's data controls. [OpenAI API data controls](https://developers.openai.com/api/docs/guides/your-data)

The gateway tests use synthetic requests and a local provider substitute. Live coaching and extraction require the deployed gateway and an enrolled phone. Check label readings against real German and English packaging during the device run.
