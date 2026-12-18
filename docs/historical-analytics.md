# Historical analytics migration

Apply `supabase/migrations/20261216000000_routine_analytics_archive.sql` after the existing RoutineOS migrations. For an already linked Supabase project, run `supabase db push` from the repository root before deploying the updated app. The migration adds nullable fields for the original timetable ID and boundary and updates the existing timetable deletion RPC. It reuses the owner-scoped daily routines, activity logs, and snapshot RPC, including their existing access controls.

Analytics reads saved daily plans and completion records, including recorded Cheat Days. The displayed range starts at the first available saved day for that account. Records removed before the migrations require a trusted backup to recover.

Apply `supabase/migrations/20261217000000_purge_timetable_history.sql` after the historical analytics migration and before deploying the updated app. Permanent deletion removes the selected timetable, its linked daily snapshots, cascading activity logs, and completion operation receipts. Analytics and future schedules use the remaining plans.

The migration cleans up previously detached history when its original timetable ID no longer exists for the same account. New Cheat Day overrides save a timetable ID when ownership can be established. Legacy Cheat Days without a saved owner remain because their original timetable cannot be verified.

Apply `supabase/migrations/20261217000100_materialize_imported_routine_days.sql` before releasing the updated importer. Import saves the timetable and all applicable dates through today in one transaction, then returns the committed snapshot. The first sync also materializes missing elapsed days from existing active and expired versions. Later syncs advance a per-timetable date marker. Future dates continue to use the timetable for scheduling and enter historical analytics once their routine day starts.

Existing pinned days, overrides, and completion revisions take precedence over generated plans. A historical import records its planned activities and leaves their completion logs unchecked.

The PostgreSQL integration test in `test/sql/historical_analytics.sql` takes `sample_path` set to the absolute path of `assets/templates/default_routines.json`. Run it against an empty disposable database.

Apply `supabase/migrations/20261217000200_rename_sunday.sql` before releasing the app version that uses the canonical `sunday` mode. It updates timetable JSON and saved day modes while preserving daily IDs, activity logs, and completion receipts. The new app also normalizes older device caches. Legacy JSON imports with `sunday_revision` are accepted and exported as `sunday`. Files containing both keys are rejected.
