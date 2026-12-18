"""Run only after routine_security.sql on the disposable localhost fixture."""
import argparse
import subprocess
import time
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--port", type=int, default=55437)
args = parser.parse_args()
root = Path(__file__).resolve().parents[2]
database = "routine_lifecycle_fixture"
owner = "00000000-0000-0000-0000-000000000001"
sample = (root / "assets/templates/default_routines.json").read_text(encoding="utf-8")


def command(db, application="routine-test"):
    connection = (
        f"host=127.0.0.1 port={args.port} dbname={db} "
        f"user=postgres application_name={application}"
    )
    return ["psql", "-X", "-v", "ON_ERROR_STOP=1", "-At", "-d", connection]


def run(db, sql=None, migration=None):
    process = command(db)
    if migration is not None:
        process += ["-f", str(migration)]
    return subprocess.run(process, input=sql, capture_output=True, text=True)


def timetable_import(start, end):
    return (
        f"select public.import_timetable('{start}', '{end}', "
        f"$sample${sample}$sample$::jsonb, false, auth.uid());"
    )


login = (
    "set role authenticated;"
    f"select set_config('request.jwt.claim.sub','{owner}',false);"
    "select set_config('routine_test.today','2026-12-12',false);"
)
with subprocess.Popen(
    command(database, "routine-race-a"),
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    text=True,
) as first:
    first.stdin.write(
        login + "begin;" + timetable_import("2027-02-01", "2027-02-10")
        + "select pg_sleep(4); commit;\n"
    )
    first.stdin.close()
    first.stdin = None
    for _ in range(60):
        probe = run(database, """
            select count(*) from pg_stat_activity
            where application_name = 'routine-race-a' and wait_event = 'PgSleep';
        """)
        if probe.stdout.strip() == "1":
            break
        if first.poll() is not None:
            raise AssertionError(first.stderr.read())
        time.sleep(.05)
    else:
        raise AssertionError("First import did not obtain its lock")
    second = run(database, login + timetable_import("2027-02-10", "2027-02-14"))
    _, error = first.communicate(timeout=20)
    assert first.returncode == 0, error
    assert second.returncode != 0 and "Timetable overlaps" in second.stderr, second.stderr
print("Concurrent inclusive-overlap import rejected.")

legacy = "routine_legacy_fixture"
created = run("postgres", f"create database {legacy};")
assert created.returncode == 0, created.stderr
bootstrap = run(legacy, """
    create schema auth;
    create table auth.users (id uuid primary key, raw_user_meta_data jsonb);
    create function auth.uid() returns uuid language sql stable as $$
      select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
    $$;
""")
assert bootstrap.returncode == 0, bootstrap.stderr
migration_dir = root / "supabase/migrations"
base = run(legacy, migration=migration_dir / "20261209000000_routine_os.sql")
assert base.returncode == 0, base.stderr
first_id = "50000000-0000-0000-0000-000000000001"
second_id = "50000000-0000-0000-0000-000000000002"
seed = run(legacy, f"""
    insert into auth.users values ('{owner}','{{}}');
    insert into public.routine_templates (id,user_id,start_date,end_date,routine_data,archived) values
    ('{first_id}','{owner}','2027-01-01','2027-01-07','{{}}',true),
    ('{second_id}','{owner}','2027-01-07','2027-01-10','{{}}',false);
""")
assert seed.returncode == 0, seed.stderr
failed = run(legacy, migration=migration_dir / "20261209000200_timetable_lifecycle.sql")
assert failed.returncode != 0 and first_id in failed.stderr and second_id in failed.stderr, failed.stderr
assert run(legacy, "select count(*) from public.routine_templates;").stdout.strip() == "2"
print("Legacy overlap reported both IDs and preserved both versions.")
