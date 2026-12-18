# RoutineOS

RoutineOS 1.0.0 manages daily routines, study schedules, completion, reminders and progress on Android and Web. A routine day starts at the primary Sleep activity in IST and lasts 24 hours. If Sleep starts at 06:00, Sunday at 05:59 is still Saturday’s routine. The interface displays 12-hour times and scheduled study durations.

## Run the local demo

Install Flutter stable and Chrome. For Android, install Android Studio and select the Android SDK, SDK Platform-Tools, Build-Tools and Command-line Tools in SDK Manager. The project was developed with Flutter 3.50.2 and Dart 3.14.2. Use the JDK bundled with Android Studio. [Flutter Android setup](https://docs.flutter.dev/platform-integration/android/setup) · [Flutter Web setup](https://docs.flutter.dev/platform-integration/web/setup)

From PowerShell in the project folder, run these commands.

```powershell
flutter doctor -v
flutter pub get
flutter run -d chrome --web-port=8080
```

If Flutter reports missing Android licenses, run `flutter doctor --android-licenses` and accept them. For a phone, enable Developer options and USB debugging, connect by USB, and accept the authorization prompt. You can also start an emulator from Android Studio’s Device Manager. Replace `DEVICE_ID` with a value from `flutter devices`.

```powershell
flutter devices
flutter run -d DEVICE_ID
```

With both Supabase values omitted, RoutineOS runs in **Local demo** mode. It stores the demo timetable and progress on the current device or browser origin. Use the same Web port to keep the same browser data. Demo data is separate from signed-in accounts.

## Set up Supabase synchronization

1. In a new Supabase project, open **SQL Editor**. Run the [initial RoutineOS migration](supabase/migrations/20261209000000_routine_os.sql), then the [historical completion migration](supabase/migrations/20261209000100_historical_completion.sql) in a second query and the [timetable lifecycle migration](supabase/migrations/20261209000200_timetable_lifecycle.sql) in a third query, then the [timetable coverage migration](supabase/migrations/20261209000300_remove_preparation_date.sql) in a fourth query. For an existing RoutineOS database, follow the upgrade instructions below.
2. In **Authentication**, enable the Email provider and allow new users to sign up. Keep email confirmation enabled for a hosted app. Configure email delivery, including custom SMTP if the project requires it. [Supabase Flutter quickstart](https://supabase.com/docs/guides/getting-started/quickstarts/flutter) · [Supabase Auth SMTP](https://supabase.com/docs/guides/auth/auth-smtp)
3. Open **Authentication → URL Configuration**. Add `http://localhost:8080` and `com.example.routineos://auth` to Redirect URLs. When hosting the Web app, add its exact HTTPS origin and set it as the Site URL. For a subdirectory deployment, include its full URL in Redirect URLs and set `SUPABASE_AUTH_REDIRECT` in the Web build configuration. The Android build uses its app link by default. Keep the built-in confirmation and reset email links, or preserve the confirmation redirect behavior if you customize templates. [Supabase redirect configuration](https://supabase.com/docs/guides/auth/redirect-urls) · [Flutter deep links](https://supabase.com/docs/guides/auth/native-mobile-deep-linking?platform=flutter)
4. Find the **Project URL** and **publishable key** in the project’s Connect dialog. Copy the example below, open your copy, and replace both values. Database passwords, service-role keys, and secret keys belong on the server. The publishable key is visible in the client build. [Supabase initialization](https://supabase.com/docs/reference/dart/initializing)

```powershell
Copy-Item config/supabase.example.json config/supabase.local.json
notepad config/supabase.local.json
flutter run -d chrome --web-port=8080 --dart-define-from-file=config/supabase.local.json
flutter run -d DEVICE_ID --dart-define-from-file=config/supabase.local.json
```

Choose **Create an account**, enter your name, confirm your email, and sign in. Use the same account on Android and Web. For password recovery, request the link from the sign-in screen and open it from the app or browser that requested it so Supabase can complete its PKCE session exchange.

The app refreshes cloud data on startup, resume, network reconnection, and about every 20 seconds while active. A completion toggle updates the view immediately and persists in a user-scoped device queue before sync. The server rejects operations with obsolete routine generations or revisions, including updates targeting future days. The app shows a sync message when it rejects a queued change. Once a timetable is cached, you can record completions offline at the start of a new routine day. The server checks that the timetable and mode still match when the changes sync. Cloud timetable imports, mode changes and settings edits need a connection.

### Upgrade an existing RoutineOS database

1. Back up the project and verify that the initial and [historical completion](supabase/migrations/20261209000100_historical_completion.sql) migrations have been applied.
2. In **Supabase Dashboard ? SQL Editor ? New query**, paste the entirety of [20261209000200_timetable_lifecycle.sql](supabase/migrations/20261209000200_timetable_lifecycle.sql) and select **Run**. Keep the migration files in source control. Apply subsequent migration files in filename order, including [Sleep-based routine day boundaries](supabase/migrations/20261210000600_sleep_based_routine_day.sql), before using the updated import flow.
3. If the editor reports legacy overlaps, the migration rolls back and reports the user, timetable IDs, and ranges in the error detail. You can list the same pairs with this read-only query.

```sql
select a.user_id, a.id as first_id, a.start_date as first_start,
       a.end_date as first_end, b.id as second_id,
       b.start_date as second_start, b.end_date as second_end
from public.routine_templates a
join public.routine_templates b on b.user_id = a.user_id and a.id < b.id
where a.start_date <= b.end_date and b.start_date <= a.end_date;
```

Include archived versions in the review. For each reported pair, export both timetable definitions and the associated progress, then determine which version owns each affected date. Have a database administrator apply the approved resolution in a separate transaction. Preserve pinned daily snapshots and resolve any ambiguous Cheat Day ownership before changing coverage or removing a version. Run the read-only query again and rerun the migration when it returns zero rows.

For a database already on the timetable lifecycle migration, open **Supabase Dashboard ? SQL Editor ? New query** and run the entire [20261209000300_remove_preparation_date.sql](supabase/migrations/20261209000300_remove_preparation_date.sql) file. It replaces the completion RPC in place. Existing daily snapshots remain pinned, and any earlier date covered by a timetable can now receive its first completion.

## Import and use your timetable

1. Open **Settings → Routine Manager → Import Timetable**.
2. Choose your start and end dates. To use the original sample, select **10–31 December 2026** and paste the contents of [the bundled sample JSON](assets/templates/default_routines.json) into the editor.
3. Once the checklist validates all three routines, select **Validate & Preview**. Review the three routines and the date range, then select **Confirm import**. Home shows activities when the current IST routine date falls within that range.

For a custom timetable, paste one combined JSON object with `regular`, `day_off` and `sunday`. **Copy JSON Syntax** copies a minimal example you can edit before pasting. A 10:00 PM to 4:00 AM activity uses `22:00`, `04:00`, and `"crosses_midnight": true`. Open **View Timetable** on any version to review its three routines, or choose **Export JSON** to share that version.

Each user can have one timetable version per date. Both endpoints count, so a new version may start the day after the preceding version ends. Each mode needs one activity in the sleep category. All three Sleep activities must start at the same time. Activity intervals must cover 24 consecutive hours from that time, with no gaps or overlaps.

To replace a version, open **Routine Manager ? Delete ? Delete permanently** while signed in and online, then import the replacement. Deletion removes the selected version, associated daily routines and completion logs, and uniquely attributable saved Cheat Days. The server commits all of these changes together. A replacement receives a new timetable ID. Android reconciles old reminders when the phone next synchronizes after a Web deletion.

When the current timetable will expire and there is a coverage gap ahead, Home links you to Routine Manager.

Use the **Home** dropdown to change today’s routine. Confirming resets progress for that routine date. Calendar lets you correct activity completion on today and past routine days. Future dates show the plan. Historical routine modes and timetable snapshots stay locked. Daily Analytics counts each scheduled activity in the study category as one block. It excludes dedicated revision, PYQ and practice sessions identified by their category, name or activity ID. Recognized subjects use their existing labels. Other subjects use the activity name with a trailing numbered block label removed. Dates use their applicable timetable and saved completion records. Timetable and progress exports share a JSON file or download it through the browser’s supported share flow.

## Android reminders

Open **Alarms → Request permissions**. Allow notifications and, for precise scheduling, allow **Alarms & reminders** in Android’s special app access settings. You can enable or disable sound, vibration, and reminders for individual activities in RoutineOS. Android notification channels and Do Not Disturb can also control delivery. [Android notification plugin setup](https://pub.dev/packages/flutter_local_notifications/versions/19.5.0#-android-setup)

The Alarms list shows upcoming reminders for the current routine day. Android schedules a rolling seven-routine-day window, with reminders due five minutes before each activity. If Sleep starts at 06:00, it belongs to the new routine day and its reminder is due at 05:55 on that clock date. The app refreshes the window while running and on resume. Android restores pending reminders after a reboot through the notification receiver. Without exact alarm access, RoutineOS requests approximate delivery. Android’s battery restrictions, permissions, force-stop behavior and device settings can affect delivery in either mode.

Open the Android app periodically to extend its scheduling window and receive Web changes. Android local scheduling cannot cancel an obsolete reminder immediately while the phone is offline or while the app is unable to receive updates. Web shows the same preferences and upcoming reminder times.

## Verify and build

```powershell
flutter pub get
dart format .
flutter analyze
flutter test
flutter build web
flutter build apk --debug
```

The debug APK is `build/app/outputs/flutter-apk/app-debug.apk`. With a connected device, use `flutter install -d DEVICE_ID --debug` to install it. To package Supabase mode, append `--dart-define-from-file=config/supabase.local.json` to the corresponding build command. The Android project uses a development application ID and debug signing for local builds. Set up a release identity, signing and matching auth redirects before distributing a release.

Flutter writes the Web build to `build/web`. To preview it locally, start a static server and open the URL. For a Supabase-enabled local preview, use the allowlisted `http://localhost:8080` origin.

```powershell
python -m http.server 8080 --bind 127.0.0.1 --directory build/web
```

To deploy after you have chosen an HTTPS static host, upload the contents of `build/web`, set the matching auth redirect and Site URL in Supabase, and serve `index.html` as the entry page. For a subdirectory, rebuild with `--base-href /your-folder/` plus the matching auth configuration. [Flutter Web deployment](https://docs.flutter.dev/deployment/web)

The PostgreSQL integration suite in [test/sql](test/sql/routine_security.sql) requires an **empty disposable database** and creates mock Supabase auth roles. Run it from the project root with a local test superuser and the absolute JSON asset path.

To exercise concurrent imports and legacy-overlap rollback, run the same suite first in an empty database named `routine_lifecycle_fixture` on a disposable localhost cluster. Then run `python test/sql/timetable_concurrency.py --port 55437` using the cluster's port. That fixture uses the local `postgres` account and creates a second disposable database for the migration rollback check.

```powershell
$sample = (Resolve-Path assets/templates/default_routines.json).Path.Replace('\', '/')
psql -h 127.0.0.1 -p 55439 -U routine_test -d postgres -v "sample_path=$sample" -f test/sql/routine_security.sql
```

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Chrome or phone is missing | Run `flutter devices`. Open Chrome, start an emulator, or authorize USB debugging. |
| Cloud build shows the demo label | Restart using both build-time values in `config/supabase.local.json`. |
| Account confirmation or reset link fails | Check the allowed redirect URLs, email delivery, and the browser port. Open the recovery link where it was requested. |
| Cloud sign-in works but the dashboard shows a sync error | Verify the migration ran successfully in the same Supabase project as the URL and publishable key. |
| No routine configured | Check the date on Home and import a timetable whose inclusive range covers it. |
| Android reminders arrive late | Check notification permission, exact timing access, notification channel settings, and battery restrictions. |
| Gradle or SDK downloads fail | Run `flutter doctor -v`. Check Android Studio’s SDK Manager and network access to Google Maven and Gradle distribution servers. |

## Project layout

- `lib/domain` contains timetable validation, routine-day math and analytics.
- `lib/data` and `lib/state` handle per-account persistence, cloud RPCs and the offline queue.
- `lib/features` contains the five main screens, authentication and Routine Manager.
- `lib/services` handles timezone-aware Android scheduling.
- `assets/templates`, `supabase/migrations`, and `test` contain the import asset, database schema, and verification suites.

## Study Roadmap

Open **Roadmap** to track syllabus completion, understanding, revisions, and practical work independently of your daily routine. Open **Settings → Roadmap Manager** to import, update, export, back up, restore, or delete a definition. The four tracks load in this order: Full Stack, Full Stack Project, DSA, GATE CS. No syllabus data is seeded automatically. See the [roadmap JSON format and example](docs/roadmap-json.md).

For a Supabase-backed installation, apply the existing RoutineOS migrations in order first if they are pending. Then open **Supabase Dashboard → SQL Editor → New query**, paste all of [20261210000000_study_roadmaps.sql](supabase/migrations/20261210000000_study_roadmaps.sql), and select **Run**. If the project already tracks its migrations with the Supabase CLI, deploy this migration using its existing migration workflow instead. The migration adds owner-scoped roadmap tables and transactional RPCs. It does not require a production data reset or a service-role key in Flutter.
