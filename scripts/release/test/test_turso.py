#!/usr/bin/env python3
"""End-to-end test of data releases to Turso: two scratch Postgres databases stand in for DS1 and production (as in test_release.py),
mock_api.py stands in for the Management API, and a local libSQL server (sqld, Docker image ghcr.io/tursodatabase/libsql-server)
stands in for Turso. Nothing real is touched.

    docker run -d --name <name> -p 127.0.0.1:7742:8080 ghcr.io/tursodatabase/libsql-server:latest
    TEST_PG_PORT=7741 python3 -I scripts/release/test/test_turso.py [--turso http://127.0.0.1:7742]

Exit code: 0 all passed, 1 a check failed.
"""
import argparse
import http.server
import json
import os
import subprocess
import sys
import threading
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, ".."))
import test_release as TR  # noqa: E402
import turso as T  # noqa: E402

os.environ.pop("RELEASE_TURSO_TABLES", None)   # test_release sets it to none; here the real table list applies
T.TABLES.clear()
T.TABLES.update(T.SPECS)

ok, psql, DS1, PROD = TR.ok, TR.psql, TR.DS1, TR.PROD
USED = ["core.external_id", "meta.verification", "meta.data_issue", "core.batted_ball_player", "core.betting_line", "api.person_admin", "api.quality", "api.provenance"]


def turso_rows(side, table):
    return side.query("select * from %s order by 1" % table)


def reset_turso(side):
    for n in side.tables():
        side.exec_script(["drop table %s" % '"%s"' % n])


def seed_ds1():
    psql(DS1, """
        delete from ingest.daily_run;
        drop materialized view if exists api.person_admin cascade;
        drop materialized view if exists api.provenance cascade;
        insert into core.person (full_name, kind) select 'Turso Person ' || g, 'player' from generate_series(1, 30) g;
        create materialized view api.person_admin as
          select person_id, full_name as name, lower(full_name) as search, substring(lower(full_name) from '^[a-z]') as letter_first,
                 substring(lower(full_name) from '([a-z])[^ ]*$') as letter_last, kind::text as kind, 'CA'::text as country,
                 date '1980-02-03' + (person_id % 100)::int as birth_date, extract(year from date '1980-02-03')::smallint as birth_year,
                 array['hockey','baseball']::text[] as sports, (person_id % 2 = 0) as has_seasons, 1.5::float8 as score
          from core.person where full_name like 'Turso Person %';
        create unique index on api.person_admin (person_id);
        create materialized view api.provenance as select 'game'::text as kind, 'NHL'::text as league, 'spx'::text as source,
          null::text as checked_by, 'single'::text as outcome, 3 as n;
        insert into core.external_id (entity_kind, entity_id, source_id, external_key)
          select 'person', person_id, (select min(source_id) from meta.source), 'ext-' || person_id from core.person where full_name like 'Turso Person %';
        insert into core.external_id (entity_kind, entity_id, source_id, external_key)
          select 'game', game_id, (select min(source_id) from meta.source), 'g-' || game_id from core.game limit 5;
        insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
          select (select min(source_id) from meta.source), 'game', 'k' || g, 'Tab' || E'\\t' || 'and "quote" ' || g, case when g % 2 = 0 then null else 'ok' end
          from generate_series(1, 12) g;
        insert into meta.verification (entity_kind, entity_id, field, status, source_id, evidence_url, their_value)
          select 'game', game_id, '*', 'confirmed', (select min(source_id) from meta.source), 'https://example.org/' || game_id, null from core.game limit 10;
        insert into core.betting_line (game_id, source_id, source_key, favourite, point_spread, total, recorded_at, offered_during)
          select game_id, (select min(source_id) from meta.source), 'bl' || game_id, 'home', 3.5, 44.5, now()::timestamp,
                 tsrange('2012-10-01', '2012-10-02') from core.game limit 6;
        insert into core.batted_ball_player (person_id, season_id, role, n, traj, cells, source_id)
          select (select min(person_id) from core.person where full_name like 'Turso Person %'), (select min(season_id) from core.season), 'bat', 7,
                 '\\x0102ff'::bytea, '\\xabcd'::bytea, (select min(source_id) from meta.source);
        analyze;
    """)
    psql(PROD, "select 1")


def main_flow(env, side):
    TR.fresh()
    seed_ds1()
    reset_turso(side)
    rc, out, err = env.rel("turso-schema", "--tables", ",".join(USED))
    ok("turso-schema prints definitions from DS1's catalog", rc == 0 and 'create table if not exists "core_external_id"' in out and '"traj" TEXT' in out, out + err)
    ok("the schema has the indexes and the key", 'primary key ("person_id")' in out and "core_betting_line_game_idx" in out, out)
    rc, out, err = env.rel("turso-schema", "--apply", "--tables", ",".join(USED))
    ok("turso-schema --apply creates the tables", rc == 0 and "core_external_id" in side.tables(), out + err)
    rc, out, err = env.rel("turso-schema", "--apply", "--tables", ",".join(USED))
    ok("and is safe to repeat", rc == 0, out + err)

    # a mix of targets is refused
    rc, out, err = env.rel("prepare", "--title", "Mixed targets", "--tables", "core.person,meta.verification")
    ok("a release to two places is refused", rc == 1 and "one release goes to one place" in err, out + err)

    prod_before = psql(PROD, "select md5(string_agg(t::text, ',')) from (select * from core.person order by person_id) t")
    rc, out, err = env.rel("prepare", "--title", "First Turso load", "--tables", ",".join(USED))
    n1 = TR.number_of(out)
    ok("prepare to Turso succeeds with no blocker", rc == 0 and n1 and "BLOCKER" not in out, out + err)
    pv = json.loads(psql(DS1, "select preview::text from meta.data_release where number = '%s'" % n1))
    ok("preview counts (30 people, 5 non-game external ids, 12 issues, 10 checks, 6 lines)",
       (pv["tables"]["api.person_admin"]["add"], pv["tables"]["core.external_id"]["add"], pv["tables"]["meta.data_issue"]["add"],
        pv["tables"]["meta.verification"]["add"], pv["tables"]["core.betting_line"]["add"]) == (30, 30, 12, 10, 6), pv["tables"])
    ok("the preview says Turso and has no size estimate", pv.get("target") == "turso" and pv["tables"]["api.person_admin"]["bytes_delta"] == 0, pv)
    ok("the release is pending on both sides", TR.status(n1) == "pending" and TR.status(n1, DS1) == "pending")
    ok("Turso is still empty", turso_rows(side, "core_external_id") == [])
    TR.approve(n1)
    rc, out, err = env.rel("run")
    ok("run applies the Turso release", rc == 0 and TR.status(n1) == "done" and TR.status(n1, DS1) == "done", out + err + TR.status(n1))
    res = json.loads(psql(PROD, "select result::text from meta.data_release where number = '%s'" % n1))
    ok("result says Turso, verified", res.get("target") == "turso" and res["verified"] is True, res)
    ok("Turso rows match DS1: people", len(turso_rows(side, "api_person_admin")) == 30)
    pa = side.query("select * from api_person_admin order by person_id limit 1")[0]
    ok("arrays are JSON text, booleans 0/1, floats real", pa["sports"]["value"] == '["hockey","baseball"]' and pa["has_seasons"]["type"] == "integer"
       and pa["score"]["type"] == "float" and pa["birth_year"]["type"] == "integer", pa)
    di = side.query("select issue, resolution from meta_data_issue order by data_issue_id limit 1")[0]
    ok("text with tabs and quotes survives", di["issue"]["value"].startswith("Tab\tand \"quote\"") and di["resolution"]["type"] in ("text", "null"), di)
    bb = side.query("select traj, cells from core_batted_ball_player")[0]
    ok("bytea is hex text", bb["traj"]["value"] == "0102ff" and bb["cells"]["value"] == "abcd", bb)
    bl = side.query("select point_spread, offered_during from core_betting_line limit 1")[0]
    ok("numeric and ranges keep their text", bl["point_spread"]["value"] == "3.5" and "2012-10-01" in bl["offered_during"]["value"], bl)
    ok("the external id publish filter keeps games out", side.query("select count(*) as n from core_external_id where entity_kind = 'game'")[0]["n"]["value"] == "0")
    ok("production was not touched", psql(PROD, "select md5(string_agg(t::text, ',')) from (select * from core.person order by person_id) t") == prod_before
       and psql(PROD, "select count(*) from core.external_id") == "0")
    ok("snapshot written, DS1 backup schema made", os.path.exists(os.path.join(env.snap, n1, "manifest.json"))
       and psql(DS1, "select count(*) from information_schema.schemata where schema_name = 'backup_release_%d'" % TR.rid(n1)) == "1")

    # nothing differs now
    rc, out, err = env.rel("prepare", "--title", "Again", "--tables", ",".join(USED))
    ok("nothing to release when Turso equals DS1", rc == 1 and "already match" in err, out + err)

    # change, add, remove
    psql(DS1, """
        update meta.data_issue set resolution = 'changed' where entity_key = 'k1';
        delete from meta.verification where entity_id in (select entity_id from meta.verification order by entity_id limit 2);
        insert into core.betting_line (game_id, source_id, source_key, favourite, point_spread, total)
          select game_id, (select min(source_id) from meta.source), 'bl2' || game_id, 'away', 1.5, 40 from core.game order by game_id desc limit 3;
        refresh materialized view api.person_admin;
    """)
    pre = {t: turso_rows(side, t) for t in ("meta_verification", "core_betting_line", "meta_data_issue")}
    rc, out, err = env.rel("prepare", "--title", "Second Turso load", "--tables", ",".join(USED), "--ticket", "T-2", "--replace")
    n2 = TR.number_of(out)
    pv = json.loads(psql(DS1, "select preview::text from meta.data_release where number = '%s'" % n2))["tables"]
    ok("second preview: 1 change, 2 removals, 3 additions", (pv["meta.data_issue"]["change"], pv["meta.verification"]["remove"], pv["core.betting_line"]["add"]) == (1, 2, 3), pv)
    TR.approve(n2)
    rc, out, err = env.rel("run")
    ok("second release runs", TR.status(n2) == "done", out + err + TR.status(n2))
    ok("Turso now has the change, the removals and the additions",
       side.query("select resolution from meta_data_issue where entity_key = 'k1'")[0]["resolution"]["value"] == "changed"
       and len(turso_rows(side, "meta_verification")) == 8 and len(turso_rows(side, "core_betting_line")) == 9)

    # rollback
    rc, out, err = env.rel("rollback", "--release", n2)
    n3 = TR.number_of(out)
    ok("rollback of a Turso release is prepared", rc == 0 and n3 and TR.status(n3) == "pending", out + err)
    TR.approve(n3)
    rc, out, err = env.rel("run")
    ok("rollback runs", TR.status(n3) == "done" and TR.status(n2) == "rolled_back", out + err + TR.status(n3))
    ok("Turso is exactly as before the second release", all(turso_rows(side, t) == pre[t] for t in pre))

    # drift
    rc, out, err = env.rel("drift")
    ss = psql(DS1, "select table_name || ':' || state from meta.sync_status where table_name in ('meta.verification', 'core.betting_line') order by 1")
    ok("drift compares Turso tables: they differ (the second release was rolled back)", rc == 1 and "core.betting_line:differs" in ss, out + err + ss)
    prop = psql(DS1, "select title from meta.data_release where status = 'pending' and created_by = 'drift'")
    ok("drift proposes a Turso fix release", "(Turso)" in prop, prop)
    sp = psql(PROD, "select prod_rows from meta.sync_status where table_name = 'core.betting_line'")
    ok("sync status holds Turso's row count", sp == "6", sp)


def failure_cases(env, side):
    TR.fresh()
    seed_ds1()
    reset_turso(side)
    env.rel("turso-schema", "--apply", "--tables", ",".join(USED))
    psql(DS1, "insert into core.external_id (entity_kind, entity_id, source_id, external_key) select 'person', 900000 + g, (select min(source_id) from meta.source), 'many-' || g from generate_series(1, 700) g")
    rc, out, err = env.rel("prepare", "--title", "Load", "--tables", "core.external_id")
    n = TR.number_of(out)
    TR.approve(n)
    env.rel("run")
    ok("a 730-row table loads in several batches", len(turso_rows(side, "core_external_id")) == 730 and TR.status(n) == "done", err)
    before = turso_rows(side, "core_external_id")

    # a row Turso refuses, in the last batch
    psql(DS1, "insert into core.external_id (entity_kind, entity_id, source_id, external_key) select 'person', 910000 + g, (select min(source_id) from meta.source), 'zzz-' || g from generate_series(1, 700) g;"
              "insert into core.external_id (entity_kind, entity_id, source_id, external_key) values ('person', 920000, (select min(source_id) from meta.source), 'zzz-boom')")
    side.exec_script(["create trigger boom before insert on core_external_id when new.external_key = 'zzz-boom' begin select raise(abort, 'boom'); end"])
    rc, out, err = env.rel("prepare", "--title", "Fails halfway", "--tables", "core.external_id")
    n = TR.number_of(out)
    TR.approve(n)
    rc, out, err = env.rel("run")
    ok("a failing apply marks the release failed on both sides", TR.status(n) == "failed" and TR.status(n, DS1) == "failed", out + err)
    msg = psql(PROD, "select error from meta.data_release where number = '%s'" % n)
    ok("the error says the snapshot was restored", "snapshot was restored" in msg and "boom" in msg, msg)
    ok("Turso is exactly as before", turso_rows(side, "core_external_id") == before)
    side.exec_script(["drop trigger boom"])

    # DS1 moved after the preview
    rc, out, err = env.rel("prepare", "--title", "Moves", "--tables", "core.external_id")
    n = TR.number_of(out)
    TR.approve(n)
    psql(DS1, "delete from core.external_id where external_key = 'zzz-1'")
    rc, out, err = env.rel("run")
    ok("a release is refused when DS1 changed after the preview", TR.status(n) == "failed" and "changed since the preview" in psql(PROD, "select error from meta.data_release where number = '%s'" % n), out + err)
    ok("Turso is unchanged by the refused release", turso_rows(side, "core_external_id") == before)

    # shrinking needs replace
    psql(DS1, "delete from core.external_id where external_key like 'zzz-%' or external_key like 'many-%'")
    rc, out, err = env.rel("prepare", "--title", "Shrink", "--tables", "core.external_id")
    ok("shrinking by more than 5 percent is a blocker for Turso too", "would shrink" in out, out + err)

    # no Turso: a clear error, nothing half done
    rc, out, err = env.rel("prepare", "--title", "No Turso", "--tables", "core.external_id", env={"TURSO_DATABASE_URL": "", "TURSO_AUTH_TOKEN": ""}, no_turso=True)
    ok("without TURSO_DATABASE_URL the error names it", rc == 2 and "TURSO_DATABASE_URL" in err, out + err)


RECORDS = ["api.provenance", "api.quality", "api.totals", "api.grey_only_rows", "meta.data_issue", "meta.verification"]
ACTOR = "auto:turso-records"
NOWHERE = "http://127.0.0.1:1"   # no Turso there: a run that compares says so, a run that does not stays quiet


class Counter:
    """Stands in front of the libSQL server and counts the whole-table reads (the first page of one), by table."""

    def __init__(self, upstream):
        self.reads = []
        counter = self

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_POST(self):
                body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
                for r in json.loads(body).get("requests", []):
                    sql = (r.get("stmt") or {}).get("sql", "")
                    if sql.startswith("select ") and " order by " in sql and " limit 5000" in sql and " where " not in sql:
                        counter.reads.append(sql.split(' from "')[1].split('"')[0])
                with urllib.request.urlopen(urllib.request.Request(upstream + self.path, data=body, headers={"content-type": "application/json"})) as u:
                    out = u.read()
                self.send_response(200)
                self.send_header("Content-Length", str(len(out)))
                self.end_headers()
                self.wfile.write(out)

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        self.url = "http://127.0.0.1:%d" % self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()


def scores_run(outcome="ok", committed=None, finished=True):
    summary = json.dumps({} if committed is None else {"committed": committed})
    psql(DS1, "insert into ingest.daily_run (outcome, finished_at, summary) values ('%s', %s, '%s')" % (outcome, "clock_timestamp()" if finished else "null", summary))


def change(tag):
    """Something for the record-keeping copy to publish: one more data issue on DS1."""
    psql(DS1, "insert into meta.data_issue (source_id, entity_kind, entity_key, issue) values ((select min(source_id) from meta.source), 'game', '%s', 'x')" % tag)


def releases(where="true"):
    got = psql(PROD, "select string_agg(number, ',' order by id) from meta.data_release where %s" % where)
    return got.split(",") if got else []


def mine():
    return releases("created_by = '%s'" % ACTOR)


def field(num, what):
    return psql(PROD, "select %s from meta.data_release where number = '%s'" % (what, num))


def paused():
    return psql(PROD, "select paused from meta.auto_approval") == "t"


def alerts(side):
    return {r["key"]["value"]: r["state"]["value"] for r in side.query("select key, state from alert")} if "alert" in side.tables() else {}


def as_actor(num, actor=ACTOR):
    psql(PROD, "update meta.data_release set status = 'approved', approved_by = '%s', approved_at = now() where number = '%s'" % (actor, num))


def records_start(env, side):
    """A fresh pair of databases with the record-keeping copy already published once."""
    TR.fresh()
    seed_ds1()
    reset_turso(side)
    mark = os.path.join(env.snap, ".turso-records-run")
    if os.path.exists(mark):
        os.remove(mark)
    rc, out, err = env.rel("turso-schema", "--apply", "--tables", ",".join(RECORDS + ["core.external_id", "core.betting_line"]))
    ok("the record tables exist in Turso", rc == 0, out + err)


def records_publish(env, side):
    scores_run()
    rc, out, err = env.rel("run")
    return mine()[-1] if mine() else None, out + err


def records_flow(env, side):
    records_start(env, side)
    rc, out, err = env.rel("run")
    ok("no finished scores run: nothing happens", mine() == [] and rc == 0, out + err)
    scores_run(finished=False, outcome="running")
    rc, out, err = env.rel("run")
    ok("a scores run in progress: nothing happens", mine() == [], out + err)
    psql(DS1, "delete from ingest.daily_run")
    scores_run(outcome="failed")
    rc, out, err = env.rel("run")
    ok("a failed run that committed nothing: nothing happens", mine() == [], out + err)
    scores_run(outcome="failed", committed=True)
    scores_run(finished=False, outcome="running")
    rc, out, err = env.rel("run")
    ok("a finished run waits while another is going on", mine() == [], out + err)
    psql(DS1, "delete from ingest.daily_run where outcome = 'running'")
    rc, out, err = env.rel("run")
    n = mine()[-1] if mine() else None
    ok("a failed run that committed data counts: one release, applied in the same pass", n and TR.status(n) == "done" and TR.status(n, DS1) == "done", out + err)
    ok("approved by its own name, on both sides", n and field(n, "approved_by") == ACTOR and psql(DS1, "select approved_by from meta.data_release where number = '%s'" % n) == ACTOR)
    tables = field(n, "array_to_string(tables, ',')").split(",")
    ok("only tables of the set, and only those that differ", set(tables) <= set(RECORDS) and "meta.data_issue" in tables, tables)
    ok("the other Turso tables are left for the owner", turso_rows(side, "core_external_id") == [] and turso_rows(side, "core_betting_line") == [])
    ok("Turso has the data issues and checks", len(turso_rows(side, "meta_data_issue")) == 12 and len(turso_rows(side, "meta_verification")) == 10)
    ok("sync status says they match, with Turso's counts",
       psql(PROD, "select state || ' ' || prod_rows || ' ' || detail from meta.sync_status where table_name = 'meta.data_issue'") == "same 12 Turso")

    counter = Counter(env.turso)
    change("c1")
    scores_run()
    rc, out, err = env.rel("run", env={"TURSO_DATABASE_URL": counter.url})
    n2 = mine()[-1]
    ok("the next run publishes what changed", n2 != n and TR.status(n2) == "done", out + err)
    changed = field(n2, "array_to_string(tables, ',')").split(",")
    ok("three whole reads of each table published, one of each that did not differ",
       all(counter.reads.count(T.tname(t)) == (3 if t in changed else 1) for t in RECORDS) and len(counter.reads) == 6 + 2 * len(changed),
       (changed, counter.reads))

    change("c2")
    rc, out, err = env.rel("run", env={"TURSO_DATABASE_URL": NOWHERE})
    ok("one attempt for each scores run: the same run is not compared again", mine()[-1] == n2 and "was not prepared" not in out, out + err)
    records_publish(env, side)
    n3 = mine()[-1]
    scores_run()
    counter.reads.clear()
    rc, out, err = env.rel("run", env={"TURSO_DATABASE_URL": counter.url})
    ok("nothing differs: no release, one read of each", mine()[-1] == n3 and len(counter.reads) == 6, (out + err, counter.reads))
    change("c3")
    rc, out, err = env.rel("run", env={"TURSO_DATABASE_URL": counter.url})
    ok("and no comparison again until the next finished run", mine()[-1] == n3 and len(counter.reads) == 6, out + err)
    counter.server.shutdown()

    psql(PROD, "update meta.auto_approval set paused = true")
    scores_run()
    rc, out, err = env.rel("run")
    ok("the paused switch stops it", mine()[-1] == n3, out + err)
    psql(PROD, "update meta.auto_approval set paused = false")
    rc, out, err = env.rel("run")
    n4 = mine()[-1]
    ok("after resume that run is looked after", n4 != n3 and TR.status(n4) == "done", out + err)
    ok("scores approvals never paused", not paused())


def records_refusals(env, side):
    records_start(env, side)
    published, _ = records_publish(env, side)
    before = {t: turso_rows(side, t) for t in ("meta_data_issue", "core_external_id")}

    def forged(name, args, actor=ACTOR):
        psql(PROD, "update meta.auto_approval set paused = false, paused_by = null, reason = null")
        rc, out, err = env.rel(*args)
        n = TR.number_of(out)
        ok("prepared: " + name, n is not None, out + err)
        as_actor(n, actor)
        rc, out, err = env.rel("run")
        ok("refused: " + name, TR.status(n) == "failed" and field(n, "error").startswith("Refused"), out + err + TR.status(n))
        ok("Turso untouched: " + name, all(turso_rows(side, t) == v for t, v in before.items()))
        ok("and it pauses, as any wrong automatic approval does: " + name, paused())

    change("f1")
    forged("a table outside the set", ("prepare", "--title", "Outside", "--tables", "core.external_id"))
    forged("one outside table in the list", ("prepare", "--title", "Mixed", "--tables", "meta.data_issue,core.external_id"))
    psql(PROD, "update core.venue set city = city || ' (t)' where venue_id = (select min(venue_id) from core.venue)")
    venue = psql(PROD, "select md5(string_agg(t::text, ',' order by venue_id)) from core.venue t")
    forged("a production table", ("prepare", "--title", "Production", "--tables", "core.venue"))
    ok("production untouched", psql(PROD, "select md5(string_agg(t::text, ',' order by venue_id)) from core.venue t") == venue)
    psql(PROD, "update core.game set status = 'scheduled', home_score = null, away_score = null where game_id = (select min(game_id) from core.game where status = 'final')")
    forged("a daily_scores release", ("prepare", "--kind", "daily_scores", "--title", "Scores as records"))
    forged("the wrong kind, tables of the set", ("rollback", "--release", published))
    forged("the scores actor on the record tables", ("prepare", "--title", "Scores actor", "--tables", "meta.data_issue"), actor="auto:daily-scores")


def records_limits(env, side):
    records_start(env, side)
    records_publish(env, side)
    before = turso_rows(side, "meta_data_issue")

    psql(DS1, "insert into meta.data_issue (source_id, entity_kind, entity_key, issue) select (select min(source_id) from meta.source), 'game', 'big' || g, 'x' from generate_series(1, 20001) g")
    n, out = records_publish(env, side)
    ok("more than 20,000 rows stays pending", TR.status(n) == "pending" and turso_rows(side, "meta_data_issue") == before, out)
    ok("with the reason shown", "the limit is 20000" in field(n, "preview -> 'auto' ->> 'reasons'") and field(n, "preview -> 'auto' ->> 'eligible'") == "false")
    ok("and raises an alert, without pausing", alerts(side).get("release:" + n) == "open" and not paused(), alerts(side))
    as_actor(n)
    rc, o, e = env.rel("run")
    ok("approved by the actor anyway: the limit sends it back before the apply", TR.status(n) == "pending" and turso_rows(side, "meta_data_issue") == before, o + e)

    psql(PROD, "update meta.data_release set held_at = now(), held_by = 'tester@example.com' where number = '%s'" % n)
    psql(DS1, "delete from meta.data_issue where entity_key like 'big%'")
    change("h1")
    n2, out = records_publish(env, side)
    ok("a held release stops it: nothing new, nothing applied", n2 == n and TR.status(n) == "pending" and turso_rows(side, "meta_data_issue") == before, out)
    psql(PROD, "update meta.data_release set held_at = null where number = '%s'" % n)
    rc, o, e = env.rel("run")
    n3 = mine()[-1]
    ok("released from the hold: the stale one is withdrawn and a new one publishes",
       n3 != n and TR.status(n) == "rejected" and TR.status(n3) == "done", o + e)
    ok("and the old alert is closed", alerts(side).get("release:" + n) == "resolved", alerts(side))

    check = os.path.join(env.repo, "db", "checks", "001_flag.sql")
    with open(check, "w") as f:
        f.write("-- what: a test blocker\nselect 1 from meta.data_issue where entity_key = 'bad'\n")
    change("bad")
    held = turso_rows(side, "meta_data_issue")
    n4, out = records_publish(env, side)
    ok("a failing check keeps it pending", n4 != n3 and TR.status(n4) == "pending" and "check 001_flag" in field(n4, "preview -> 'auto' ->> 'reasons'")
       and turso_rows(side, "meta_data_issue") == held and not paused(), out)
    os.remove(check)

    psql(DS1, "delete from meta.data_issue where data_issue_id in (select data_issue_id from meta.data_issue order by data_issue_id limit 6)")
    n5, out = records_publish(env, side)
    ok("shrinking by more than 5 percent keeps it pending", n5 != n4 and TR.status(n5) == "pending" and "would shrink" in field(n5, "preview -> 'auto' ->> 'reasons'")
       and turso_rows(side, "meta_data_issue") == held, out)


def records_failures(env, side):
    records_start(env, side)
    records_publish(env, side)
    before = turso_rows(side, "meta_data_issue")

    # DS1 moves between prepare and apply
    change("m1")
    rc, out, err = env.rel("--by", ACTOR, "prepare", "--title", "Moves", "--tables", "meta.data_issue")
    n = TR.number_of(out)
    as_actor(n)
    change("m2")
    rc, out, err = env.rel("run")
    ok("data moved between prepare and apply: withdrawn, not left pending or failed",
       TR.status(n) == "rejected" and TR.status(n, DS1) == "rejected" and "moved between prepare and apply" in field(n, "error"), out + err + TR.status(n))
    ok("and nothing written, nothing paused", turso_rows(side, "meta_data_issue") == before and not paused())
    n2, out = records_publish(env, side)
    ok("the next finished run publishes a new one", n2 != n and TR.status(n2) == "done" and len(turso_rows(side, "meta_data_issue")) == len(before) + 2, out)

    # a row Turso refuses
    before = turso_rows(side, "meta_data_issue")
    side.exec_script(["create trigger boom before insert on meta_data_issue when new.entity_key = 'boom' begin select raise(abort, 'boom'); end"])
    change("boom")
    n3, out = records_publish(env, side)
    ok("a failing apply is recorded on the release and restored", TR.status(n3) == "failed" and "snapshot was restored" in field(n3, "error")
       and turso_rows(side, "meta_data_issue") == before, out)
    ok("it raises the alert and does not pause the scores approvals", alerts(side).get("release:" + n3) == "open" and not paused(), alerts(side))
    rc, out, err = env.rel("run")
    ok("and is not tried again for the same run", mine()[-1] == n3 and "running release" not in out, out + err)
    side.exec_script(["drop trigger boom"])

    # the check right before the apply cannot read Turso
    rc, out, err = env.rel("--by", ACTOR, "prepare", "--title", "Unreadable", "--tables", "meta.data_issue")
    n4 = TR.number_of(out)
    as_actor(n4)
    rc, out, err = env.rel("run", env={"TURSO_DATABASE_URL": NOWHERE})
    ok("a check that cannot be made fails the release once, without pausing", TR.status(n4) == "failed" and not paused(), out + err + TR.status(n4))

    # the runner stopped half way
    rc, out, err = env.rel("--by", ACTOR, "prepare", "--title", "Stopped", "--tables", "meta.data_issue")
    n5 = TR.number_of(out)
    for db in (DS1, PROD):
        psql(db, "update meta.data_release set status = 'running', approved_by = '%s' where number = '%s'" % (ACTOR, n5))
    rc, out, err = env.rel("run")
    ok("a release left running is marked failed, without pausing", TR.status(n5) == "failed" and not paused(), out + err)

    # Turso cannot be read at the comparison
    count = len(mine())
    scores_run()
    rc, out, err = env.rel("run", env={"TURSO_DATABASE_URL": NOWHERE})
    ok("a comparison that fails says so and does not pause", "was not prepared" in out and len(mine()) == count and not paused(), out + err)
    rc, out, err = env.rel("run", env={"TURSO_DATABASE_URL": NOWHERE})
    ok("and does not loop", "was not prepared" not in out, out + err)


def records_drift(env, side):
    records_start(env, side)
    records_publish(env, side)
    change("d1")
    psql(DS1, "insert into core.betting_line (game_id, source_id, source_key, favourite) select game_id, (select min(source_id) from meta.source), 'd' || game_id, 'home' from core.game limit 1 offset 20")
    rc, out, err = env.rel("drift")
    pend = {field(n, "array_to_string(tables, ',')"): n for n in releases("status = 'pending' and created_by = 'drift'")}
    records = [n for t, n in pend.items() if set(t.split(",")) <= set(RECORDS)]
    others = [n for t, n in pend.items() if not set(t.split(",")) & set(RECORDS) and "core.betting_line" in t]
    ok("drift proposes the record tables apart from the other Turso tables", rc == 1 and len(records) == 1 and len(others) == 1, (pend, out + err))
    ok("named as such", records and field(records[0], "title").endswith("(Turso records)"))
    n, out = records_publish(env, side)
    ok("publishing withdraws the drift proposal of record tables only",
       TR.status(n) == "done" and records and TR.status(records[0]) == "rejected" and others and TR.status(others[0]) == "pending", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--source", default="spx_stats")
    ap.add_argument("--turso", default=os.environ.get("TEST_TURSO_URL", "http://127.0.0.1:7742"))
    ap.add_argument("--only")
    a = ap.parse_args()
    TR.make_base(a.source)
    env = TR.Env()
    # db/checks of this checkout need newer tables than the scratch database has: a small repository with one empty check stands in
    env.repo = os.path.join(env.tmp, "repo")
    os.makedirs(os.path.join(env.repo, "db", "checks"))
    with open(os.path.join(env.repo, "db", "checks", "000_none.sql"), "w") as f:
        f.write("-- what: always empty\nselect 1 where false\n")
    for cmd in (["init", "-q"], ["add", "."], ["-c", "user.name=t", "-c", "user.email=t@example.org", "commit", "-q", "-m", "x"]):
        subprocess.run(["git", "-C", env.repo] + cmd, check=True, capture_output=True)
    base_rel = env.rel
    spool = os.path.join(env.tmp, "runlog.jsonl")

    def rel(*args, env=None, no_turso=False):
        e = dict(env or {})
        if not no_turso:
            e.setdefault("TURSO_DATABASE_URL", a.turso)
        e.setdefault("RUNLOG_SPOOL", spool)
        return base_rel(*args, env=e)
    env.rel, env.turso = rel, a.turso
    side = T.TursoSide(a.turso)
    try:
        for fn in (main_flow, failure_cases, records_flow, records_refusals, records_limits, records_failures, records_drift):
            if a.only and fn.__name__ not in a.only.split(","):
                continue
            print("--- " + fn.__name__, flush=True)
            fn(env, side)
    finally:
        env.close()
    print("\n%d failed" % len(TR.failures) if TR.failures else "\nall passed")
    for f in TR.failures:
        print("  FAILED: " + f)
    return 1 if TR.failures else 0


if __name__ == "__main__":
    sys.exit(main())
