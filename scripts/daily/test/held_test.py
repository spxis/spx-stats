#!/usr/bin/env python3
"""The scenarios of held-test.sh: each on a fresh copy of a scratch database. `held_test.py <port> [scripts/daily to test]`."""
import contextlib, datetime, io, os, shutil, subprocess, sys, tempfile

PORT = sys.argv[1]
CODE = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
sys.path.insert(0, CODE)
import apply as A, games as G, parsers as P, teams as T

FAILS = []
SAME_DAY = "211_ingest_same_day_match.sql"
ALL_MIGRATIONS = list(A.MIGRATIONS)
WORK = tempfile.mkdtemp(prefix="spx-held-test-")
DB = "spx"


def psql(sql, db=None):
    p = subprocess.run(["psql", "-h", "127.0.0.1", "-p", PORT, "-U", "postgres", "-d", db or DB, "-X", "-q", "-At", "-v", "ON_ERROR_STOP=1", "-f", "-"],
                       input=sql, capture_output=True, text=True)
    if p.returncode: raise RuntimeError(p.stderr.strip())
    return p.stdout.strip()


def template():
    psql("create database tmpl", "postgres")
    psql("create role anon nologin; create role authenticated nologin;", "tmpl")
    psql(open(os.path.join(CODE, "test", "scratch-schema.sql")).read(), "tmpl")
    for m in ALL_MIGRATIONS: psql(A.strip_txn(m), "tmpl")
    psql("""create schema api; create function api.refresh() returns void language sql as 'select';
insert into ref.sport values ('baseball', 'Baseball'); insert into ref.country (country_code, name) values ('US', 'United States');
insert into ref.league (league_code, sport_code) values ('nhl', 'baseball'), ('nba', 'baseball'), ('nfl', 'baseball');
insert into meta.source (code, name, kind) values ('spx_database', 'SPX', 'website');
insert into core.franchise (sport_code, source_id, source_key) select 'baseball', source_id, g::text from meta.source, generate_series(1, 32) g where code = 'spx_database';
insert into core.franchise_identity (franchise_id, valid_during, location, nickname, full_name, country_code)
select franchise_id, daterange('1990-01-01', null), 'Town ' || source_key, 'Club' || source_key, 'Club ' || source_key, 'US' from core.franchise;""", "tmpl")


class League:
    """One league in its own database. A game is (day, home, away, home score, away score); both clubs' articles list every game."""

    def __init__(self, name, league, clubs, same_day_match=True):
        global DB
        DB = name
        psql("create database %s template tmpl" % name, "postgres")
        psql("insert into core.franchise_league (franchise_id, league_code, valid_during, source_id) select franchise_id, '%s', daterange('1990-01-01', null), source_id from core.franchise" % league)
        shim = os.path.join(WORK, name + ".sh")
        with open(shim, "w") as f: f.write('#!/bin/sh\nexec psql -h 127.0.0.1 -p %s -U postgres -d %s "$@"\n' % (PORT, name))
        os.chmod(shim, 0o755)
        A.DS1 = shim
        A.MIGRATIONS = [m for m in ALL_MIGRATIONS if same_day_match or not m.endswith(SAME_DAY)]
        if not same_day_match:      # the template has the new matcher: put 044's back, then what 162 replaces
            for m in ALL_MIGRATIONS:
                if not m.endswith(SAME_DAY): psql(A.strip_txn(m))
        self.league, self.clubs, self.runs = league, clubs, 0
        self.roster = T.Roster(league, [dict(fid=i, name="Club %d" % i, location="Town %d" % i, nickname="Club%d" % i, abbr="C%d" % i, fkey="spx_database:%d" % i)
                                        for i in range(1, clubs + 1)])

    def run(self, games, spoil=None):
        """One day's apply() of these games. `spoil` changes the observations. -> (rc, result, output)"""
        self.runs += 1
        claims = []
        for day, h, a, hs, as_ in games:
            h, a = "Club %d" % h, "Club %d" % a
            for page in (h, a):
                claims.append(P.claim("2026 %s season" % page, (h, a), None if hs is None else {h: hs, a: as_}, h,
                                      datetime.date(2026, 10, 1) + datetime.timedelta(days=day), "scheduled" if hs is None else "final", "regular"))
        for c in claims: c["revid"] = self.runs
        built = G.build_games(claims, self.league, 2026)
        staged = [A.staging_row(g) for g in built]
        observations = [A.observation(g, self.roster) for g in built]
        if spoil: spoil(observations)
        todo, state = [], {}
        for c in self.roster.clubs:
            title = "2026 %s season" % c["name"]
            path = os.path.join(WORK, "%s-%d-%d.wikitext" % (DB, self.runs, c["fid"]))
            with open(path, "w") as f: f.write("%s run %d" % (title, self.runs))
            todo.append(dict(league=self.league, season=2026, kind="team", title=title, team=c["name"], path=path, claims=[x for x in claims if x["page"] == title]))
            state[title] = dict(revid=self.runs, timestamp="2026-10-01T00:00:00Z", fetched_at="2026-10-01T00:00:00Z")
        result, out = {}, io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = A.apply(todo, state, WORK, staged, observations, [(self.league, 2026)], None, os.path.join(WORK, "logs"), result=result, league=self.league)
        return rc, result, out.getvalue()


def season(clubs, n, start=0):
    """n finals, every club once a day, no pair on two days running."""
    out, day = [], start
    while len(out) < n:
        order = [1] + [2 + (i + day * 2) % (clubs - 1) for i in range(clubs - 1)]
        out += [(day, order[i], order[clubs - 1 - i], 3 + (day + i) % 4, 1 + i % 2) for i in range(clubs // 2)]
        day += 1
    return out[:n]


def stored():
    return psql("select coalesce(string_agg(concat_ws(' ', g.game_date, h.franchise_id, a.franchise_id, g.status, g.home_score, g.away_score), ';' order by g.game_date, h.franchise_id, a.franchise_id), '') "
                "from core.game g join core.team_season h on h.team_season_id = g.home_team_season_id join core.team_season a on a.team_season_id = g.away_team_season_id").split(";")


def row(g):
    day, h, a, hs, as_ = g
    return "%s %d %d %s" % (datetime.date(2026, 10, 1) + datetime.timedelta(days=day), h, a, "scheduled" if hs is None else "final %d %d" % (hs, as_))


def check(what, ok, got=""):
    print("%s %s%s" % ("ok  " if ok else "FAIL", what, "" if ok else ": %s" % str(got)[-700:]))
    if not ok: FAILS.append(what)


def flip(g): return (g[0], g[2], g[1], g[4], g[3])


def open_issues():
    return int(psql("select count(*) from meta.data_issue where resolved_at is null and entity_kind = 'game' and issue like 'daily: left out%'"))


def doubled(name, league, clubs, size, flips=0, repeats=0):
    """The incident: a changed home side (flips, against a stored game) and a game listed twice (repeats), with the matcher of 044."""
    lg = League(name, league, clubs, same_day_match=False)
    first = season(clubs, size)
    rc, r, out = lg.run(first)
    check("%s day 1: %d games load" % (name, size), rc == 0 and len(stored()) == size, out)
    later = season(clubs, clubs, start=first[-1][0] + 2)
    bad = [first[i * 3] for i in range(flips)]
    twice = later[:repeats]
    day2 = [flip(g) if g in bad else g for g in first] + later + twice
    rc, r, out = lg.run(day2)
    held = r.get("games_held", [])
    want = sorted([row(g) for g in first] + [row(g) for g in later if g not in twice])
    check("%s day 2: the league loads with %d game(s) held, %d good new games in" % (name, flips + 2 * repeats, len(later) - len(twice)),
          rc == 0 and len(held) == flips + 2 * repeats, out + str(r.get("reason")))
    check("%s day 2: stored games untouched, held games not loaded" % name, sorted(stored()) == want, sorted(set(stored()) ^ set(want)))
    check("%s day 2: one open data issue for each held game" % name, open_issues() == len(held) and all(h["reason"].startswith("no duplicate games") for h in held), (open_issues(), held))
    rc, r, out = lg.run(day2)
    check("%s day 3: same sources: done again, no second issue" % name, rc == 0 and len(r.get("games_held", [])) == len(held) and open_issues() == len(held) and sorted(stored()) == want, out)
    rc, r, out = lg.run(first + later)
    check("%s day 4: sources fixed: nothing held, issues closed, everything in" % name,
          rc == 0 and not r.get("games_held") and open_issues() == 0 and sorted(stored()) == sorted(row(g) for g in first + later), out)


def one_bad(name, setup, reason, size=200):
    """A trigger stands in for a fault: one game of the second day is at fault, the others must load."""
    lg = League(name, "nhl", 8)
    first = season(8, size)
    rc, r, out = lg.run(first)
    later = season(8, 8, start=first[-1][0] + 2)
    target = later[0]
    ref = "wpdaily:nhl:2026:regular:%s:Club %d:Club %d:0" % (datetime.date(2026, 10, 1) + datetime.timedelta(days=target[0]), target[1], target[2])
    spoil = setup(ref)
    rc, r, out = lg.run(first + later, spoil=spoil)
    held = r.get("games_held", [])
    check("%s: held, the other new games load" % name, rc == 0 and [h["game"] for h in held] == [ref] and held[0]["reason"].startswith(reason)
          and sorted(stored()) == sorted(row(g) for g in first + later[1:]), out + str(r.get("reason")))


def refused(ref):
    def spoil(observations):
        next(o for o in observations if o["game_ref"] == ref)["home_key"] = next(o for o in observations if o["game_ref"] == ref)["away_key"]
    return spoil


def not_made(ref):
    psql("create function public.drop_game() returns trigger language plpgsql as $$ begin if new.source_key = '%s' then return null; end if; return new; end $$;\n"
         "create trigger drop_game before insert on core.game for each row execute function public.drop_game();" % ref)


def reported_twice(ref):
    """Two different reports under one key: the second pass of the report cannot be a no-op."""
    def spoil(observations):
        observations.append(dict(next(o for o in observations if o["game_ref"] == ref), verdict="single"))
    return spoil


def changed_final():
    lg = League("changed_final", "nhl", 8)
    first = season(8, 200)
    lg.run(first)
    psql("update core.game set source_id = (select source_id from meta.source where code = 'spx_database'), source_key = 'spx:' || game_id "
         "where game_id = (select min(game_id) from core.game)")
    psql("create function public.rewrite() returns trigger language plpgsql as $$ begin if new.outcome = 'confirmed' and new.game_id = (select min(game_id) from core.game) then "
         "update core.game set home_score = home_score + 1 where game_id = new.game_id; end if; return null; end $$;\n"
         "create trigger rewrite after update of outcome on ingest.game_observation for each row execute function public.rewrite();\n"
         "update ingest.game_observation set outcome = null where game_id = (select min(game_id) from core.game); delete from ingest.game_observation where game_id = (select min(game_id) from core.game);")
    before = stored()
    later = season(8, 8, start=first[-1][0] + 2)
    rc, r, out = lg.run(first + later)
    check("changed_final: a final of another source that would change is held; its score stays, the new games load",
          rc == 0 and len(r.get("games_held", [])) == 1 and r["games_held"][0]["reason"].startswith("a final game of another source")
          and sorted(stored()) == sorted(before + [row(g) for g in later]), out + str(r.get("reason")))


def already_doubled():
    lg = League("already_doubled", "nhl", 8)
    first = season(8, 200)
    lg.run(first)
    psql("insert into core.game (season_id, phase, game_date, home_team_season_id, away_team_season_id, status, home_score, away_score, source_id, source_key) "
         "select season_id, phase, game_date, away_team_season_id, home_team_season_id, status, away_score, home_score, source_id, 'stray' from core.game order by game_id limit 1")
    before = stored()
    later = season(8, 8, start=first[-1][0] + 2)
    rc, r, out = lg.run(first + later)
    check("already_doubled: a doubled game already stored is held and left as it is; the new games load",
          rc == 0 and len(r.get("games_held", [])) == 1 and sorted(stored()) == sorted(before + [row(g) for g in later]), out + str(r.get("reason")))


def moved_football():
    lg = League("moved_football", "nfl", 8)
    lg.run([(20, 1, 2, None, None), (20, 3, 4, None, None)])
    rc, r, out = lg.run([(19, 1, 2, 10, 17), (20, 3, 4, None, None)])
    held = psql("select game_date - date '2026-10-01', original_date - date '2026-10-01', status, home_score, away_score from core.game order by 1")
    check("moved_football: a game played a day early stays one game, with its new date and score", rc == 0 and held == "19|20|final|10|17\n20||scheduled||", held + out)
    rc, r, out = lg.run([(20, 1, 2, None, None), (20, 3, 4, None, None)])
    again = psql("select game_date - date '2026-10-01', original_date - date '2026-10-01', status, home_score, away_score from core.game order by 1")
    check("moved_football: an old listing seen again changes nothing", again == held, again + out)


def too_many():
    lg = League("too_many", "nhl", 8, same_day_match=False)
    first = season(8, 200)
    lg.run(first)
    before = stored()
    bad = first[0:12:4]
    rc, r, out = lg.run([flip(g) if g in bad else g for g in first] + season(8, 8, start=first[-1][0] + 2))
    check("too_many: 3 games at fault of 208 (2 allowed) block the league; nothing written", rc == 1 and stored() == before and "more than the 2 allowed" in r.get("reason", ""), r.get("reason"))


def broad(name, setup):
    """A fault no game can be named for blocks the league, with or without a game at fault beside it."""
    lg = League(name, "nhl", 8, same_day_match=False)
    first = season(8, 200)
    lg.run(first)
    before = stored()
    setup()
    later = season(8, 8, start=first[-1][0] + 2)
    for label, games in (("alone", first + later), ("with a bad game", [flip(first[0])] + first[1:] + later)):
        rc, r, out = lg.run(games)
        check("%s (%s): blocks the league, nothing written" % (name, label), rc == 1 and stored() == before and not r["committed"], r.get("reason"))


def wrong_hash():
    psql("create function public.corrupt() returns trigger language plpgsql as $$ begin new.data := new.data || '\\x00'::bytea; return new; end $$;\n"
         "create trigger corrupt before insert on legacy_files.raw_archive for each row execute function public.corrupt();")


def no_identity():
    psql("update core.team_season set franchise_identity_id = null; create function public.forget() returns trigger language plpgsql as $$ begin new.franchise_identity_id := null; return new; end $$;\n"
         "create trigger forget before update on core.team_season for each row execute function public.forget();")


def main():
    template()
    for scene in (lambda: doubled("one_flip", "nhl", 8, 200, flips=1), lambda: doubled("one_repeat", "nba", 8, 200, repeats=1),
                  lambda: doubled("two_bad", "nhl", 8, 200, flips=2),
                  lambda: doubled("incident_nhl", "nhl", 32, 1344, flips=1), lambda: doubled("incident_nba", "nba", 30, 1200, repeats=5),
                  lambda: one_bad("refused", refused, "the database refused the report"), lambda: one_bad("not_made", not_made, "every result and cancelled game"),
                  lambda: one_bad("second_report", reported_twice, "the same report a second time"),
                  changed_final, already_doubled, moved_football, too_many, lambda: broad("archive_hash", wrong_hash), lambda: broad("team_identity", no_identity)):
        try:
            scene()
        except Exception as e:
            check("scene stopped", False, "%s: %s" % (type(e).__name__, e))
    shutil.rmtree(WORK, ignore_errors=True)
    print("held: %s" % ("all passed" if not FAILS else "%d FAILED" % len(FAILS)))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
