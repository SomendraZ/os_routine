# RoutineOS progress export

Settings > Export progress data offers three JSON snapshots. Complete progress contains both data sections. Routine progress and Roadmap progress contain only their selected section. Manager exports remain importable definition files.

Each progress export identifies RoutineOS, schema version 2, export type, UTC export time and the Asia/Kolkata timezone. Synchronization metadata reports the selected stores' status, queued changes, unapplied changes, and whether a successful sync was verified in this session. Export works from the account's local snapshot. Pending records are marked and projected into the current state. When a required store has no usable snapshot, export stops with an error.

- Routine includes timetable versions, dated routines and activity logs. Activity history availability is explicit for accounts whose cache predates the history migration. Minutes are scheduled study durations, including when marked complete. Summaries follow each timetable’s routine day in IST and omit Cheat Days from scoring. Weekly summaries start Monday.
- Roadmap includes definitions in canonical course order, keyed topic records, archived progress, revision history and overall and per-subject summaries. A rating code of 0 means unset. Codes 2, 3 and 4 mean Weak, Average and Strong. The underlying implementation and practice fields are preserved.
- The pending and unapplied change lists preserve local work separately from effective records. Authentication credentials and sync tokens are excluded.

Apply `supabase/migrations/20261210000300_progress_snapshot_history.sql` after the earlier migrations. It adds account-owned activity history to the routine snapshot and records server completion timestamps for new Roadmap writes. Run `supabase db push` against the intended linked project or execute the migration in that project's SQL Editor.
