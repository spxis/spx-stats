# Data releases

DS1 is the only place data is written. Production changes only through numbered, checked, logged releases that the owner approves
at `/admin/data`. Release numbers look like `2026.10.12-1`. The runner on the NAS (`runner/README.md`) does the work.

    python3 -I scripts/release/release.py prepare --title "NHL 2012 games" --tables core.game,core.team_season [--ticket ..] [--notes ..] [--replace]
    python3 -I scripts/release/release.py prepare --kind ds1_step --title "Add column" --file db/migrations/046_x.sql
    python3 -I scripts/release/release.py --by daily-job prepare --kind daily_scores [--title ".."]   # the daily job; see "Automatic approval"
    python3 -I scripts/release/release.py rollback --release 2026.10.12-1
    python3 -I scripts/release/release.py checks | status | drift | run

Needs python3 (standard library only), `psql`, DS1 (`SPX_DS1_HOST` or `PGHOST`, `PGPASSWORD`) and `SUPABASE_ACCESS_TOKEN`.
Exit code: 0 ok, 1 refused or blocked or (drift) differences found, 2 error.

## The flow

1. **prepare** runs `db/checks/*.sql` on DS1, compares the tables with production by key (`scripts/sync/compare.py`), and writes a
   pending release to `meta.data_release` on DS1 (full content) and on production (so the site can show it). The preview lists
   rows to add, change and remove per table, the size change and any blockers (failed check, table would shrink by more than
   5 percent without `--replace`, the peak size estimate would pass 450 MB, a column or table missing on production). See "The size guard".
2. **approve**: the owner taps Approve at `/admin/data`. The site calls `api.approve_release` (below). Nothing else approves.
3. **run** (every minute on the NAS): for each approved release it checks that production's row matches DS1's copy (same digest,
   tables, options), re-runs the checks and the comparison and refuses if anything changed since the preview, saves the rows
   it will change (gzip TSV under `RELEASE_SNAPSHOT_DIR/<number>/` and DS1 schema `backup_release_<id>`; never in production),
   loads the changed rows into staging tables on production, then applies everything in ONE `do` block (one statement, so one
   transaction whatever the API does), in the order below, then check row counts, reset identity sequences and drop the staging
   tables. It then verifies by bucket fingerprint that production equals DS1 and runs
   `api.refresh()`. If verification fails it restores the snapshot and marks the release failed. If the apply fails, production
   is unchanged and the release is failed with the error. Whenever an apply has committed (done, failed verification, after a
   restore, and a rollback) the runner runs `select api.refresh();` on production and records `refresh` in the result (`ok`, or
   `failed: <error>`, which does not change the release outcome). A failure before the commit runs no refresh.
4. **ds1_step** runs one `db/migrations` or `db/build` file on DS1 in one transaction at the git sha pinned at prepare (the
   file must be committed and on `origin/main`); prepare does a dry run first. It rolls back if any check gets worse, and refuses
   files with psql backslash commands. Production is not touched; a migration must also be applied on production by hand (AGENTS.md item 4).
5. **rollback** prepares a release that restores the snapshot of an earlier publish (updated and deleted rows back, inserted rows
   removed). It needs approval like any other, and is refused if a later release touched the same tables.
6. **drift** (nightly) compares every `core`, `meta`, `ref` table, writes `meta.sync_status` on both sides and, if anything
   differs, proposes one pending fix release (replacing the previous proposal). It never approves.

### The order inside the apply block

Production's foreign keys are not deferrable and the release never changes them, so the block orders its statements so that every
foreign key and unique key holds after each one. "Fresh" means a table no foreign key points at (checked on DS1 and on production);
every other table in the release is "referenced". Tables are in parents-first order (`compare.apply_order`): a table comes after
every table of the release that it has a foreign key to, from the keys of DS1 and production put together, `NOT VALID` ones included,
in any schema (names are read from `pg_namespace`/`pg_class`, not `regclass::text`, which quotes `ref."position"` and so never matched
`ref.position`: releases 2026.10.13-11 and -13). Tables with no key between them keep the order they were given in. A key from a table to
itself needs no order. A loop of keys between the tables of a release is refused by `prepare` (and by `run`) with the loop and the key
names, because no order can satisfy it. A trigger that reads another table is not a key and is not seen: give it a key or check the
order by hand.

1. **Fresh tables, children first:** delete the listed removals, then delete the rows about to be written. A row replaced by one with
   another id but the same natural key (`franchise_brand`, `award_winner`), or rows that swap unique values, cannot collide, and nothing
   references what is deleted. Fresh tables are then written with a plain insert.
1b. **Exclusion constraints on referenced tables:** a referenced table with `EXCLUDE USING gist (... valid_during WITH &&)` (production's,
   not deferrable, never changed by the block) can hold a removed row that overlaps an incoming row with a new id (release 2026.10.15-11,
   `core.franchise_identity`). So before any insert the block sets the range column of the rows about to be removed, and of the rows about
   to be updated to a different range, to the empty range, which overlaps nothing; updated rows get their final range in step 2 and the
   removed rows are deleted in step 3. `compare.neutral_columns` reads production's catalog (`guard` in `CATALOG_SQL`) and does this only
   when it is safe: every exclusion element on the column uses `&&`, no check constraint names the column, no unique index or foreign key
   covers it and no update trigger fires for it. Otherwise the table keeps the plain order, and a collision fails the block with the reason
   (`Table.excl_notes`) added to the error. Generic for any table; nothing about `franchise_identity` is special-cased.
2. **All tables, parents first:** insert or update the changed rows. New parents (a rebuilt `division` with new ids) exist before the
   children that point at them, and children (`team_season`) are re-pointed away from the rows about to go.
3. **Referenced tables, children first:** delete the listed removals (old divisions, then old conferences). No kept row points at them now.

(Release 2026.10.13-8 failed because removals were deleted before the upserts: `team_season` still pointed at the old `division` rows.)
One case cannot be ordered: a referenced table where a removed row and an incoming row share a unique natural key. The block then fails
on that key, and production is unchanged (the release is failed with the error). The restore after a failed verification and the rollback
build their plan from the snapshot and go through the same block, so a restore also inserts the old parents, re-points the children, and
only then deletes the rows the release had inserted. One restore cannot work: a table whose old rows hold a value that a `NOT VALID` key refuses
(`core.person.primary_position` while it still holds free text instead of a position code), because the key is checked on every write of
that column. The restore then fails as a whole and leaves production as the release made it (the release is marked failed with the error).

### Rehearsal at prepare

Releases 2026.10.15-9 to -11 were approved and then failed on production. So `prepare` (publish, daily_scores and rollback) now proves the
apply before the owner sees the release, when it has no other blocker: it stages the release on production exactly as the real apply does
(`stage_plan`, the same batches), then sends the same DO block with one more statement, a final `raise exception` (`rehearse`,
`rehearsal_block`). The statement therefore never completes, so nothing in it can commit, whatever the Management API does around a
query text; it needs no begin/rollback and survives being wrapped in one (tested with psql autocommit, `psql -1` and `begin; ...; commit;`).
The rehearsal takes only ROW EXCLUSIVE and ROW SHARE locks (measured with `pg_locks` on a scratch copy), which never block a read; it sets `lock_timeout` to
10 s so it gives up instead of queueing. All the staging tables of a plan are created in ONE request (production's PostgREST reloads its schema cache for every DDL
transaction: 14 reloads for 8 tables one by one, 4 in one request), and the staging inserts are `RELEASE_STAGE_PAUSE` (0.25) seconds apart. The rehearsal block has no `setval` (the one statement a rollback would not undo), the staging tables are dropped afterwards, and a
leftover from a killed run is dropped by the next one. The result is `preview.rehearsal` (`ok`, `error`, `seconds`; `prepare` prints it).
A failure is a blocker with the exact database error, so the release cannot be approved. A release that is still pending needs no
second proof: the runner's re-check (`run_publish`) compares fingerprints and the apply is the same block. Cost: one more staging upload
and apply per prepare (a release of 150k staged rows took 5 s against a local Postgres; on the API it is the request round trips, about
one per 900 KB). `RELEASE_REHEARSAL=off` skips it (tests only).

### Withdrawing a pending release

    python3 -I scripts/release/release.py --by "<who>" withdraw --release 2026.10.15-11 --reason "<why>"

Takes a pending release off the owner's list. It is stored as status `rejected` (a status the site, the runner and the dashboard already
handle, so there is no migration and no change to `api.approve_release`), with no approver, `error` = `Withdrawn by <who>: <why>` (which
`/admin/data` shows under the title) and `result.withdrawn` = `{by, reason}`. Production is updated first, only while it is still
`pending` there: a release the owner approved in the meantime is refused and nothing changes on DS1. An approved, running or finished release
cannot be withdrawn; a reason is required.

`prepare` withdraws by itself the older pending releases a new one supersedes: same tables (as a set), same kind, same `created_by`, not
held, still pending, and only when the new release has no blocker (a blocked release cannot replace a good one). The reason names the new
number. Another actor's releases and approved ones are never touched.

## Turso as a second target

Production is on the 500 MB plan (457 MB on 2026-10-18, and `prepare` refuses above 450 MB), so the admin and bulky tables live in Turso
(free plan, 5 GB). `scripts/release/turso.py` holds the list (`TABLES`) and the code; `release.py` dispatches on it. **A table in that
list is published to Turso and never to production; one release goes to one target** (a mix is refused at `prepare`, naming both
sides). The flow is the same as for production: preview, `db/checks`, snapshot, apply, read-back that must equal DS1, rollback, drift.
`scripts/mac/same-data.py` (the deploy gate of `deploy-prebuilt.sh`) reuses `turso.load_tables` and `turso.diff_table` to compare these tables DS1 against Turso instead of against production.

| DS1 object | Turso table | Notes |
|---|---|---|
| `meta.verification`, `meta.data_issue`, `core.betting_line`, `core.batted_ball_player` | `meta_verification`, `meta_data_issue`, `core_betting_line`, `core_batted_ball_player` | as DS1 |
| `core.batted_ball_player_hand` | `core_batted_ball_player_hand` | a player's located MLB batted balls of a regular season split by the side the batter hit from, as batter and as pitcher, packed like `core.batted_ball_player` (migration 165, db/build/237); the player page's spray charts read it; about the size of `core.batted_ball_player` (60,000 rows, 12 MB) |
| `core.game_field` | `core_game_field` | what the game page draws on the field (MLB batted balls, NFL drives; migration 164, db/build/235 and 236): one row per game and kind, text up to a few KB; about 97,000 rows and 60 MB for the whole archive, just under the 100,000-row comparison limit |
| `core.external_id` | `core_external_id` | still without the `game` rows (`PUBLISH_FILTER`) |
| `api.person_admin` (matview) | `api_person_admin` | the matview on DS1 is the source: refresh it (`api.refresh()`) before you prepare |
| derived, computed live on DS1 | `api_totals`, `api_quality`, `api_provenance`, `api_grey_only_rows` | the counts that used to come from the three production matviews (migrations 015, 056), and DS1's `api.grey_only_rows` (migration 153, which reads `meta.verification` and so cannot exist on production); `''` stands for null in a key |

Rules and behaviour:

- **Values.** Every DS1 column is read as text and turned into one canonical value (integer, boolean 0/1, real, or text; arrays are JSON
  text, bytea is hex, timestamps are UTC text), the same way from DS1 and from Turso, so "equal" is exact. SQLite types: INTEGER, REAL,
  TEXT. Table names are `schema_table` (SQLite has no schemas).
- **Compare.** In Python over the whole table (all are under 100,000 rows), in the shape `compare.py` returns, so the preview, the
  fingerprint test ("changed since the preview"), `meta.sync_status` and the drift check work unchanged. The "production rows" column of
  the preview, of `meta.sync_status` and of `/admin/data` holds **Turso's** row count for these tables; the preview says `target: turso`.
- **No size guard, no rehearsal.** Turso has no 500 MB cap, so the size estimate is skipped (a Turso release can be prepared while
  production is over 450 MB). There is no rehearsal: the batches are idempotent and the read-back plus the snapshot are the safety net.
  The 5 percent shrink rule still applies.
- **Apply.** Deletes first, then `insert or replace` by primary key, in transactions of at most 300 rows (and 600 KB) each, over the HTTP
  pipeline API. A release is therefore not one transaction. If a batch fails, or the read-back differs from DS1, the snapshot is
  restored (rows saved before the apply in `release-snapshots/<number>/*.tsv.gz` and in DS1 schema `backup_release_<id>`) and the release
  is marked failed; if the restore itself fails the error says so (`AfterCommit`) and the drift check shows the table as differing.
- **Rollback** (`release.py rollback --release <n>`) restores the same snapshot the same way.
- **Drift.** The nightly check compares these tables with Turso, and proposes a separate "Drift fix ... (Turso)" release, and another,
  "(Turso records)", for the record-keeping tables below, so one kind never blocks the other. If the runner has
  no `TURSO_DATABASE_URL` the tables show as "differs: Turso is not configured" and nothing is proposed.
- **Daily scores.** `prepare --kind daily_scores` now defaults to `core.game` only, and the daily hook leaves Turso tables (`meta.verification`,
  `meta.data_issue`) out of its releases; their changes reach Turso with the record-keeping copy below. Only `kind publish` goes to Turso.
- **Site cache.** After a Turso release the runner revalidates the tags `turso` and `turso:<table>` (`web/src/lib/turso/client.ts`).
- **Schema.** `python3 -I scripts/release/release.py turso-schema [--tables a,b]` prints the `create table/index if not exists` statements
  built from DS1's catalog; `--apply` runs them on Turso (idempotent; a column added on DS1 later needs `alter table ... add column` by hand,
  and `prepare` says so as a blocker). Indexes the site needs are listed in `turso.py`.
- **Environment (names only).** `TURSO_DATABASE_URL` (`libsql://...` or `https://...`) and `TURSO_AUTH_TOKEN`, in the runner's `release-runner.env`
  and on Vercel. Tests use `--turso-url http://127.0.0.1:<port>` against a local libSQL server. `RELEASE_TURSO_TABLES=none` (test hook) makes the
  Turso names plain production tables again, which is how the older tests still use them.
- **Dropping them from production.** `db/migrations/131_drop_turso_tables_production.sql` (production only, not applied) after the checklist in its
  header. `api.games` / `api.soccer_matches` keep their columns and answer `null` for `checked`; the site fills it from Turso.

## The record-keeping copy publishes itself

`api.provenance`, `api.quality`, `api.totals`, `api.grey_only_rows`, `meta.data_issue` and `meta.verification` in Turso publish
themselves after each scores run (`turso_records_pass`, a step of `run`). Nothing else does: every other table waits for the owner, and
production is never written this way.

- **When.** The newest finished run in `ingest.daily_run` (`ok`, `warning`, or any that committed data) has not been looked after, no
  run is going on, and "Hold all auto-approvals" is off. The runner prepares one release of the tables that differ, approves it as
  `auto:turso-records` and applies it in the same pass.
- **One attempt per run**, remembered in `.turso-records-run` beside the run lock (delete it to try again). Nothing differs: no release.
- **Reads of Turso per publish: three** (compare, check right before the apply, read back). Nothing differs: one.
- **It waits for the owner**, with the reason shown, when there is a blocker (a failed check, the 5 percent shrink rule, a missing table)
  or more than 20,000 rows would change. The next run replaces it.
- **Moved data** between prepare and apply: the release is withdrawn and the next finished run makes a new one.
- **A failure** is recorded on the release and raises an alert. It never pauses the automatic approval of scores. The snapshot is
  restored as for any Turso release.
- A pending drift proposal of only these tables is withdrawn once this has published.

## Tables published in part (`PUBLISH_FILTER`)

Production is on the 500 MB plan, so some DS1 rows are not published. `PUBLISH_FILTER` in `scripts/sync/compare.py` maps a table to a
SQL condition; today two entries: `core.external_id`: `entity_kind <> 'game'` (437k game ids, about 80 MB with indexes, read by
no api view, page or function and referenced by no foreign key; DS1 keeps them) and `core.person_jersey`: `source_key not like 'jersey-roster:%'`
(57k rows, about 20 MB, copies of `core.roster_stint`; no page reads `api.person_jersey`; DS1 keeps them). The condition is applied to the DS1 side only
(`Table.src(side)`, true for the side labelled `DS1`), everywhere the release reads that table:

- the preview and the runner's re-comparison (`build_preview`, `diff_tables`): row counts, bucket fingerprints, row hashes and the
  keys to add, change and remove. Production rows that fail the condition are "only in production", so a release removes them; the
  5 percent shrink rule applies as always, so removing the game ids needs `--replace`;
- the copy to production (`read_tuples`, `publish_plan`) and the apply block's expected row count (`expected` is the filtered count);
- verification after the apply (production's buckets against DS1's filtered buckets), the snapshot and the restore (the snapshot
  holds the removed rows, so a rollback puts the game ids back in production), `row_hashes`;
- the nightly drift check and `meta.sync_status` (its `ds1_rows` is the published count), `compare.py`, `auto_gate`.

New game ids on DS1 are therefore not drift and need no release. Add a table only if nothing reads the excluded rows and no key
points at the table (the apply order and the fresh-table pass assume the filter never changes which rows are referenced).
**The runner must run code that has the filter before a release that removes the rows is approved**, or its verification would
compare production with unfiltered DS1 and fail (and restore the snapshot).

## Automatic approval (daily scores)

`prepare --kind daily_scores` (default tables `core.game` and, while they are production tables, `meta.verification,meta.data_issue`; no `--replace`) writes an ordinary release
with a policy verdict in `preview.auto` (`eligible`, `reasons`). Exit 1 with "nothing to release" means DS1 and production already match.

Policy, checked at prepare, again by the runner right before it approves, and again right before it applies (on the same
comparison it applies): only those three tables; `core.game` rows change only in `status`, `home_score`, `away_score`,
`went_to_overtime`, `decided_by_shootout`, `overtime_periods`, `decided_by`, `updated_at`; only games that are not `final` in
production; no inserts, no deletes, at most 500 games; `meta.verification` and `meta.data_issue` changes are new rows only
(`entity_id` / `entity_key` of a changed game, at most 2000); no blocker (every check passes, size limit); and the release is
unchanged since its preview. One narrow exception: an existing `meta.data_issue` row may be updated when its source is
`wikipedia_daily`, `entity_kind` is `game`, `entity_key` is a game changed in the same release, and the only changed columns are
`resolution` and `resolved_at` (resolving or re-opening). Any other update to an existing data issue (other column, other source,
other kind, a game not in the release) makes the release ineligible, with the reason.

- **Eligible:** the runner approves it as `auto:daily-scores` once it is 10 minutes old (measured from `created_at` on production's
  clock, never earlier), at most one release per run, oldest first, then applies it in the same run. The runner approves nothing
  else except "The record-keeping copy publishes itself" above: at apply time an `auto:` approval is refused unless the release is `daily_scores` and approved as exactly
  `auto:daily-scores`, and a release that no longer meets the policy (or changed since the preview) goes back to `pending`
  with the reasons, untouched.
- **Ineligible:** stays pending for the owner, reasons shown at `/admin/data`. The owner can approve it by hand as usual.
- **Hold** (per release, `/admin/data`): `api.hold_release` puts an eligible pending release, or one the runner approved but has
  not started, back to pending and sets `held_at`; the runner never auto-approves a held release.
- **Hold all auto-approvals** (`meta.auto_approval`, migration 047, on production and mirrored to DS1): releases are still prepared
  but stay pending. The runner reads production's switch before approving and the approval and the start of every automatic
  release are conditional on it in the same SQL statement; a release approved but not started goes back to pending. A switch
  that cannot be read stops the automatic step. Resume (`api.resume_auto_approvals`) only clears the switch; the runner then
  re-checks and approves the queue, one release per run, oldest first. The owner's own approvals are never affected.
- **Auto-pause** (actor `system`, reason recorded): an automatic release failed or was refused, an automatic approval is on a
  release that is not a daily_scores or does not match DS1's copy, a runner stopped during an automatic release, or the nightly
  drift check finds production rows that an automatic release wrote (row hashes are saved in the result's `touched`, kept 14 days)
  changed or missing in production. DS1 moving ahead of production is not a mismatch.

## Score update requests and "Check now" (migration 053)

Production cannot reach DS1, so the site cannot start a scores update itself. At `/admin/data` (Settings tab) a signed-in admin presses
**Request scores update**; on the Drift tab **Check now** asks for a drift check the same way. Each press calls a `security definer` function
(`api.request_score_update` / `api.request_drift_check`: approval secret, signed-in admin and Origin check on the server, as for approvals)
that adds ONE row to `meta.score_update_request` and nothing else. The table has row level security on and no grants for `anon` or
`authenticated`; it is not a release table (the drift comparison skips it). Rules in SQL: one queued or running request at a time (a
unique index, so two clicks make one row), about 10 minutes after the last request of the same kind ended, no `auto:`, `request:` or
`system` names as the requester. Status: `queued`, `running`, `done`, `failed`, `nothing` (nothing new), a short `summary`, and the
`release_number` it prepared. The page shows them, with the note that Wikipedia often updates hours after games end.

The runner needs no extra timer: `release.py run` (every minute) also reads the queued request from production. Scores request:

1. It takes the **shared lock** (below) and checks the daily job's heartbeat (`ingest.daily_run` has no `running` row started in the last
   30 minutes); otherwise the request stays queued and is looked at again next minute. If a `daily_scores` release is already open
   (pending, approved or running) no job is started and the request says so.
2. It runs `scripts/daily/run.py --apply` against DS1 with the runner's own checkout and environment (cache in `RELEASE_DAILY_CACHE`,
   default `daily` next to the snapshot folder; the first run fetches all pages), with the job's release hook switched on
   (`DAILY_PREPARE_RELEASE=1`, `DAILY_RELEASE_KIND=daily_scores`). It never changes that job's rules; it only calls it.
3. The job prepares a `daily_scores` release. The runner approves it as `request:<admin email>`, with no 10 minute wait, only if the
   release is `daily_scores`, Hold all auto-approvals is off, the policy passes now (`auto_gate`, the same checks as the automatic
   approval) and the release is unchanged since its preview. Otherwise it stays pending with the reason for the owner. A release that
   changes more than scores (the job's review route) is never approved this way.
4. A `request:` approval is treated like an automatic one right before the apply: policy and Hold are checked again (a release that fails
   goes back to pending), only `daily_scores` with a non-empty name is accepted, a failure pauses automatic approvals, and the drift check
   watches the rows it wrote for 14 days. The site cannot make such an approval: `approve_release` refuses `request:` names.

Outcomes written on the request: `done` (release approved, or prepared and waiting for the owner, with the reason), `nothing` (the job found
nothing new), `failed` (the job exited non-zero or timed out after `RELEASE_DAILY_TIMEOUT` seconds, default 2400; or the release could not be
prepared). A request left `running` by a runner that stopped is marked `failed`.

**One league (migration 150).** `/admin/ops` has a "Scores by league" table with **Update now** on each row. It calls `api.request_league_update`
(`api.queue_request` with a league), which adds the same kind of row with `league` set (`nhl`, `nba`, `mlb`, `nfl` or `cfl`; the check is a
pattern, the runner knows the list: `DAILY_LEAGUES` in `release.py`, the same as `run.py`'s `LEAGUES` and `ops.py`'s `SCORE_LEAGUES`, which
`test_league_request.py` compares). The runner runs `run.py --apply --league <league>` under the same lock, with the same open-release check and the
same approval policy; a league it does not know ends the request as `failed` without running anything. Still one open request at a time (whatever
the league), and about 10 minutes after the last request for the same league. The request's `summary` and run log entry name the league. The
read of `league` is `to_jsonb(q) ->> 'league'`, so a runner rebuilt before the migration is applied still works (it sees no league).

**Refresh of the live scores (migration 156).** The admin buttons on a scoreboard and the scores update dialog on `/admin/data` call `api.request_live`, which
adds a row with `scope` (`game`, `day`, `league`, `main5`, `all`), `game_id` or `game_day` and `league`, and `sources` (the ids ticked). `kind = 'live'` is a
refresh of Turso's live layer alone: the runner runs `run.py --dry-run --live-only --live-request <id> --by <who> --scope <scope> ...` (read-only on DS1, no
DS1 lock, no release) and copies its last line onto the request. Live requests are served before the slow path in each pass, have their own "one open request"
(so a refresh never waits for a long scores job to be asked for), and need about 30 seconds between two requests for the same target. `kind = 'scores'` with a
scope (a league, the main five, all sports; never a game or a day) runs the same refresh first and then the usual slow path, with the 10 minute rule. The runner
checks the league against `DAILY_LEAGUES` and each source against `LIVE_SOURCES` (the same as `run.py`'s, compared by `test_live_request.py`) before it runs
anything, so a forged row naming a confirm-only or forbidden source fails without a request. One run log entry per request: who pressed it, scope, sources, outcome.

Drift request: the runner runs the drift check right away (same code as the nightly one), writes `meta.sync_status`, proposes the fix
release if tables differ, and writes a summary (`Checked N tables: ...`).

**The shared lock.** `scripts/release/daily_lock.py` is a Postgres advisory lock on DS1 (key 7243907711) held by one idle psql session; it
works between the runner and the daily job's container and frees itself if the holder dies. The runner takes it around a requested run.
The scheduled daily job (`daily/entry.sh`, a separate container on the NAS, owned by the daily session) does not take it yet: until it
does, only the heartbeat check above protects a requested run from a scheduled run already in progress, not the other way round. To
close that, run its command through the lock: in `daily/entry.sh` `run_once`, replace `python3 -I "$RUN" "${args[@]}" ...` with
`python3 -I "$DIR/scripts/release/daily_lock.py" --wait 3600 -- python3 -I "$RUN" "${args[@]}" ...` (it needs the same `PG*` variables the
job already has; exit 75 means the lock stayed taken).

## Scores by league: the snapshot section and the admin alerts (scripts/release/ops.py)

`ops.py` adds a `scores` section to the status snapshot it already pushes every 15 minutes (one more small query on DS1, no new production
call, no new timer): for each league of the daily job, its newest result from the heartbeat (`ingest.daily_run.summary.league_results`: outcome,
the job's own reason, clubs and games left out), the last good load (newest run with `ok` or `warning`), when games last changed, and the games
that were played and have no score (`core.game` `scheduled` or `in_progress`, regular season or playoffs, started more than `SCORES_WAIT_HOURS` (4)
ago, within 30 days; the oldest three are named). A run that stopped as a whole (no per-league results) counts as every league's last attempt.
Two flags come out of it, and the page and the alerts both read them, so the table and the banner cannot disagree:

- `stale`: the league's last attempt failed (or was skipped while games wait) and it has had no good load for `SCORES_STALE_HOURS` (6; never in
  30 days counts). A league that is simply out of season (skipped, nothing waiting) is not stale.
- `overdue`: a game that started more than `SCORES_OVERDUE_HOURS` (12) ago still has no score.

The same snapshot tick raises and resolves admin alerts through the run log (`scripts/runlog`; the banner is on every admin page):
`scores-stale:<league>` (error), `scores-overdue:<league>` (warning) and `scores-no-run` (error: no run has started for `SCORES_NO_RUN_HOURS`,
20; the job runs at 03:00 and 10:00 Toronto time). Each is raised when it starts, again every 24 hours while it lasts (so one an admin dismissed
comes back) and resolved when it clears; the state is in the ops state file. They add to the job's own `daily:<league>` alerts, which only fire
when a run ends. This needs the runner rebuilt at the commit that has this change (`RELEASE_REF`), and migration 150 on DS1 and production first.

## Sync status after every release

After every release that committed (including a failed verification and a rollback), the runner compares that release's tables again and
rewrites their rows in `meta.sync_status` on both sides (`result.sync_status` records `ok` or the error). `/admin/data` shows the time of the
comparison, and a table reported as different whose release finished after that comparison is called out of date, not a mismatch.

## Site cache refresh after a release

After each committed release (`done`, failed verification after commit, rollback) the runner `POST`s to the site
(`REVALIDATE_URL`, with `REVALIDATE_SECRET` as a Bearer token) the cache tags, a few at a time: `data-version` alone, then batches of `REVALIDATE_BATCH`
(6) tags, `REVALIDATE_GAP` (5) seconds apart, growing the batches rather than taking longer than `REVALIDATE_SPREAD` (45) seconds (`REVALIDATE_GAP=0`: one
request). A tag expires its pages on their next visit, so spreading the tags spreads the pages that regenerate against production at once. The first
failed request stops the rest; no retries. A wide `api` tag is sent alone. The site's fetches carry the tags
`api`, `api:<view>` and `api:<view>:<league>` (or `:all`, for a query that names no league), so the route calls `revalidateTag` for what the
release touched: the api views that read the release's tables (found in DS1's catalog), and for a `daily_scores` release the leagues of the
games it changed (`api:<view>:<league>` and `api:<view>:all`); a release that cannot say which leagues refreshes `api:<view>`, and a table no
view reads refreshes `api`. `data-version` (the footer) is always included. If the variables are unset the runner logs it and the pages
refresh within the hour as before; a failure is recorded in `result.revalidate` and never fails the release. The URL must be https (plain
http only for this computer, for tests).

## Checks

`db/checks/*.sql` are single `select` statements that return the problem rows. A header `-- baseline: N` is the number of known
problem rows today: the check blocks a release only when it returns more than N. Lower the number when the data is cleaned up.

## How the approval is secured

- Migration 047 adds `meta.auto_approval` (the switch) with the same lock-down and three more functions, each needing the secret and
  validating the change in SQL: `hold_release(p_secret, p_id, p_actor)`, `pause_auto_approvals(p_secret, p_actor, p_reason)` and
  `resume_auto_approvals(p_secret, p_actor)`. `approve_release` and these refuse an actor that starts with `auto:` or is `system`,
  so the site cannot imitate the runner. The site never approves automatically; only the runner (which holds the Supabase token) does.
- `meta.data_release`, `meta.sync_status` and `meta.release_secret` have no grants for `anon` or `authenticated` and row level
  security on: the public key cannot read or write them. The only way in is three `security definer` functions in `api`
  (migration 045): `release_dashboard(p_secret)`, `approve_release(p_secret, p_id, p_approve, p_actor)` and the view `api.data_version`
  (release number and time only, for the footer).
- Migration 053 adds `request_score_update` and `request_drift_check` (one queued row each, see above) and `release_summary` (three counts for
  the admin bar: releases waiting, a drift fix proposed, Hold on), all behind the same secret; they refuse `auto:`, `request:` and `system` names.
- Both functions need the approval secret: a random string of 32 or more characters held in the site's environment as
  `RELEASE_APPROVAL_SECRET` (server only). The database stores only its sha256 in `meta.release_secret`.
  `approve_release` can only turn a `pending` release into `approved` or `rejected`, and refuses an approval when the preview has blockers.
- The site checks the signed-in admin and the request's Origin on the server before it uses the secret. The admin's verified email is
  recorded as the approver.
- The runner trusts DS1's copy of a release, not production's: it refuses an approved release whose digest, tables or options differ from
  DS1's, and a release DS1 never prepared. Production's row can only say "approved".

One-time setup (the coordinator):

    S=$(openssl rand -hex 32); printf %s "$S" | pbcopy   # the secret, on the clipboard: paste it into the site's environment as RELEASE_APPROVAL_SECRET
    printf %s "$S" | shasum -a 256 | cut -d' ' -f1       # the hash to store (not secret)
    -- on production: insert into meta.release_secret (secret_hash) values ('<hash>') on conflict (id) do update set secret_hash = excluded.secret_hash;

Apply `db/migrations/045_data_releases.sql` on DS1 (`scripts/mac/ds1-apply.sh`) and on production first. To rotate the secret, repeat.

## Exact values and restore

Float columns are hashed and compared by their exact bits (`float8send` / `float4send`), because the Management API prints floats
with 15 digits while the stored value is the same. DS1 sessions set `extra_float_digits=3`; production rows read for a snapshot
come back as bits and are written as exact text. A restore (after a failed verification, or a rollback) deletes and re-inserts the
rows it restores in tables that no foreign key references, so natural unique keys that swap between rows cannot collide; tables
that other tables reference are still upserted by primary key. A publish does the same (see "The order inside the apply block"). Releases prepared before this change have different row
hashes for tables with float columns (`core.person`): prepare them again.

## The size guard

`prepare` and the runner's re-check before an apply both call `build_preview`, which estimates (`estimate_bytes`, one function) what each
table adds, from its own average heap row (heap plus toast, divided by its rows; a table with no rows yet uses DS1's copy) and its
index/heap ratio:

- an inserted row takes its size once, plus the growth of the table's indexes (the ratio);
- a changed row counts once more at the end (its new version) and twice at the peak (old and new stand until vacuum);
- a deleted row frees nothing until vacuum: 0 at the end, once at the peak as a margin.

The preview shows `end_bytes` (when the apply is done) and `peak_bytes`. The blocker fires when the **peak** passes `RELEASE_MAX_DB_MB`
(default 450, the runner sets 480) and says both numbers: "production would reach about 423 MB while the release is applied and end at
about 423 MB once it is done (limit 450 MB on the peak)". The old formula doubled every insert (2 x (add + change) x row), which made the
roster release of 2026-10-15 read 514 MB for a real 369 MB, and 2026.10.15-4 (108,967 rows, about 56 MB real) 482 MB.

## Refreshing the views after a release

After an apply (or a rollback, or a restore after a failed verification) the runner refreshes production's `api` materialized views with
migration 097's functions: `api.refresh_order()` lists them, then `api.refresh_one(view)` runs once per view, each as its own statement
under its own `statement_timeout` (`RELEASE_REFRESH_VIEW_SEC`, default 600). A view that fails or times out is recorded and the others still
run. The release result carries `refresh` (`ok`, or `failed: api.player_index, ...`) and `views` (`{view: "ok" | "failed: <why>"}`). A
production without migration 097 gets the one `api.refresh()` call as before. A failed view does not fail the release: refresh it by hand
with `select api.refresh_one('api.<view>')`.

## Tests

    python3 -I scripts/release/test/test_release.py
    python3 -I scripts/release/test/test_auto.py     # automatic approval, hold, pause, resume, auto-pause (migration 047)
    TEST_ORDER_PORT=<free port> python3 -I scripts/release/test/test_guard.py   # the size estimate with the two real releases of 2026-10-15, and the per-view refresh (own throwaway Postgres; stops it after)
    python3 -I scripts/release/test/test_apply_order.py  # the apply block's order against non-deferrable keys (own throwaway Postgres, port 7740; stops it after; includes the position-release shape, exclusion constraints, the rehearsal, withdraw and superseding, and the foreign key loop refusal)
    python3 -I scripts/release/test/test_quiet.py    # staging in one request, paced inserts, the rehearsal's lock timeout, the batched site refresh (no database, no network)
    python3 -I scripts/release/test/test_ops.py      # the /admin/ops snapshot builder, requests and migrations 104/105 (SQL part needs PGHOST/PGPORT/PGUSER on a scratch Postgres)
    TEST_PG_PORT=<scratch Postgres> python3 -I scripts/release/test/test_turso.py   # releases to Turso against a local libSQL server (docker run ghcr.io/tursodatabase/libsql-server on 127.0.0.1:7742, --turso to change): schema, prepare, run, rollback, drift, a failing batch restored, a changed DS1
    TEST_PG_PORT=<scratch Postgres> python3 -I scripts/release/test/test_drop_migration.py   # migration 131 on a stand-in for production
    python3 -I scripts/release/test/test_request.py  # score update and drift requests, the shared lock, sync status, site cache refresh (053)

Uses the local Docker Postgres (`spx-stats-local`): builds a small template database from `spx_stats` (only read), makes scratch copies
standing in for DS1 and production, and `mock_api.py` stands in for the Management API. Covers prepare, approval through the function,
run, guardrail refusals, a failure mid-apply (production unchanged), a lost answer after commit, rollback, drift, ds1_step, float
values through an API that rounds them, a restore with swapped unique keys, the per-view refresh after a commit (also after a failed verification; its own arithmetic and failure cases are in `test_guard.py`). `filter_case` in `test_release.py` runs the whole `PUBLISH_FILTER` flow through the CLI (prepare with and without `--replace`, approve, run, drift, new DS1 game ids, rollback); `test_apply_order.py` has the same in process (`scenario_publish_filter`, no template database). `test_auto.py` simulates time by moving `created_at` back and covers the data issue resolve and re-open rule.
