# Data sources: how each league and dataset is loaded

Moved word for word from [AGENTS.md](../AGENTS.md) on 2026-10-30, so that file stays short enough to load in every session. Read the entry for a source or league before you load, rebuild or change it, and copy the nearest one when you add a new one. "Item N" means that numbered step in [data-work.md](data-work.md). Which sources may be used at all is AGENTS.md section 3.

- **Ongoing scores** (the season in progress, all five leagues) come from English Wikipedia's club-season articles, with nflverse
  as the NFL's second check: `scripts/daily/run.py --apply` writes them to DS1 only (see `scripts/daily/README.md`). The NHL API
  (no new requests of any kind, section 3) and MLB statsapi are not used for new scores.
- **The harvest job** (`harvest/`, `scripts/harvest/`, a Docker job on the NAS next to the daily one) reads English Wikipedia and Wikidata around the clock,
  one request at a time, for what DS1 does not hold yet (gaps first: NBA, NFL and CFL rosters, team statistics, awards, drafts, bios), then re-reads by revision
  id. It writes `legacy_files.raw_archive` and `legacy_wikipedia_harvest` / `legacy_wikidata_harvest` on DS1 only and builds no `core` rows. State of the queue:
  `python3 -I scripts/harvest/status.py`; setup, limits and the missing build steps: `harvest/README.md`.
- **Venue names and facts** (every name a home venue carried with its years, plus capacity, opened, owner, surface, roof, address) come
  from Wikidata (CC0) and the "Former names" of English Wikipedia infoboxes (CC BY-SA). Refresh once a year (February) or after a
  rename: the command list is in `scripts/wikidata_venues/README.md`; production gets `core.brand_venue_name` and
  `core.brand_venue_info` through a data release (item 5), after migration 052 is on production.
- **Club rosters** (the players of each NBA, NFL and CFL club season, `core.roster_stint`): NBA and CFL from Wikidata P54 and the Roster tables of
  club-season articles on English Wikipedia, NFL from nflverse's `roster_<season>.csv` (its ESPN and Pro Football Reference id columns are dropped at
  download and never stored). Fetch, load and build order are in `scripts/rosters/README.md` (build steps 179 and 181; the roster table on a club's
  season page reads `api.team_season_roster`, migration 093, for leagues with no player statistics).
- **Player season statistics, NBA and NFL** (`core.player_season_stat`, groups `basketball`, `passing rushing receiving defense kicking punting`): NBA from the
  "Player statistics" tables of the club-season articles on English Wikipedia (CC BY-SA 4.0; `source_key` is `enwiki:<title>@<revision id>`, `stat_basis` says whether the
  numbers are totals or averages), NFL from nflverse's `stats_player` files (CC BY 4.0, 1999 on, one line per club). Fetch, load and build steps, the order and the release
  split are in `scripts/player_stats/README.md`. A line is placed only through a Wikidata number or the NFL's gsis id and a roster stint, never on a name.
- **The NFL from 1920 (the APFA in 1920-21), the AFL (1960-1969) and the AAFC (1946-1949)** come from English Wikipedia (CC BY-SA 4.0): each season article, its standings templates and every
  club's season article, fetched and parsed by `scripts/nfl/season.py [--league afl] YEAR` into `legacy_wikipedia_nfl` / `legacy_wikipedia_afl` (migrations 054, 109), the raw wikitext
  archived first (`wikipedia-<league>/<year>/...`). `db/build/151` builds games, standings, franchises and names, `165` and `166` the champions, `178` the alignment.
  The AFL is its own league (`afl`: `core.season` is one row per league and year) whose clubs are today's franchises (`core.franchise_league` gives each `afl` to 1970-03-01, `nfl` after);
  clubs that only existed before today's 32 are franchises of their own (`db/seed/nfl_club.csv` says which name is which franchise in which years). The 1966-69 Super Bowls join two leagues and are not
  loaded; each league's last playoff game is its own championship game. The AAFC (1946-49, `scripts/nfl/season.py --league aafc` into `legacy_wikipedia_aafc`, migration 111) is a league of its own the same way: the Browns and the 49ers are today's franchises and the original Colts the franchise of the 1950 Colts, each with an `aafc` membership to 1950-03-01; its other clubs are franchises of their own (`AAFC*` keys in the seed), and AAFC records are never added to NFL records. Standings that do not agree with the games
  (the 1920s tables count games against clubs outside the league) are logged in `meta.data_issue` and left out, as for 1973-98.
- **The NHL's rival and predecessor leagues** (NHA 1909-10 to 1916-17, PCHA 1911-12 to 1923-24, WCHL and its last season as the WHL 1921-22 to 1925-26, WHA 1972-73 to 1978-79) come from English Wikipedia
  (CC BY-SA 4.0): the season articles, their standings templates, the league articles' tables of seasons and histories, a few club articles, fetched and parsed by `scripts/hockey/season.py LEAGUE`
  into `legacy_wikipedia_hockey` (migration 113, one `league` column), the raw wikitext archived first (`wikipedia-hockey/<league>/<year>/...`; `season.py --extras` archives the league and club articles).
  `db/build/154` builds them: each is a league of its own (`nha`, `pcha`, `wchl`, `wha`), never counted in the NHL's; their clubs that played on are one franchise across leagues (`db/seed/hockey_club.csv`
  says which club name is which franchise: the Canadiens, Wanderers, Senators and Bulldogs in the NHA, the WHA's Oilers, Whalers, Nordiques and Jets, the Millionaires/Maroons, Aristocrats/Cougars,
  Metropolitans, Tigers and Eskimos of the PCHA and WCHL). Standings and champions for every season, games where the articles tabulate them (the NHA's and PCHA's regular seasons and playoffs, the WCHL's playoffs),
  playoff series told as results in `core.series`. A Stanley Cup challenge or final stays in `core.cup_series` and the NHL's own season, and a game between clubs of two leagues (an interlocking PCHA-WCHL game)
  is in neither league's games (so none is counted twice). The champions come from the league article's table (a season's infobox may name the regular-season winner), not from the games (165 skips these leagues).
  Step 154 merges the NHL API's two franchises for the Millionaires and Maroons (VMI, VMA): run it again after any rerun of 145. A rival league has a parent (`PARENT` in `web/src/lib/leagues.ts`):
  no menu entry of its own, the parent's page lists it under "Other leagues", its pages carry the trail "NHL > PCHA > 1919-20", addresses `/pcha/...`.
- **College football** (the NCAA's top division, called FBS from 2006; league `ncaaf`) comes from English Wikipedia (CC BY-SA 4.0): the season articles, their conference
  standings templates and every team-season article's schedule, fetched and parsed by `scripts/ncaaf/season.py` into `legacy_wikipedia_ncaaf` (migration 159), the raw wikitext archived first
  (`wikipedia-ncaaf/<year>/...`). `db/build/230` builds games (regular season, conference championship games, bowls as `playoffs`), standings, conferences, divisions, the national champion and
  the programs as franchises; games against FCS teams are kept (the opponent is a franchise outside the league's membership). CollegeFootballData is a cross-check only (`db/build/231`,
  `meta.verification` and `meta.data_issue`, no value copied, no ESPN id stored). SPX-763 supplies the 1970–1999 backfill from Wikipedia and verifies former program names with Wikidata (CC0). The site shows Wikipedia's data. See `scripts/ncaaf/README.md`.
  On the site (0.164.0) it was its own menu entry after the NFL; since 0.177.0 the header menu groups it with the NFL and the CFL as the one "Football" entry (`/football`) and the footer still lists it (a family of one in `leagueFamilies.ts`, not a PARENT child), never added to the NFL's records. The FCS opponents are teams of no list: `OUTSIDE_CONFERENCE` (`lib/leagues.ts`) names the pseudo conference, `lib/leagueMembers.ts` keeps them out of /teams, the search, `/api/teams`, the sitemap and the lineage, and standings, alignment, leaders and all-time leave that conference out; a link to one lands on a page that says plainly it is outside the league. The postseason is told as games (`NO_SERIES`: no series or bracket pages), each with the name `api.game_round` gives (migration 161, `core.game.round_label`); `lib/postseason.ts` groups them. Every page of the league carries the Wikipedia credit (`components/NcaafCredit.tsx`). No player data: `NO_PLAYERS`.
- **CFL club leaders** (the Passing, Rushing and Receiving tables of about 70 club-season articles, mostly 2002-11 and 1960-86, and the BC Lions' 1958-81 "Offensive leaders" table; John, 2026-10-29) come from English
  Wikipedia (CC BY-SA 4.0), fetched by `scripts/cfl_leaders/fetch.py` (`scan` the cached club articles, `articles`, `titles`: the Wikidata item of every linked player article), read as the articles write them by
  `scripts/cfl_leaders/parse.py` into `legacy_wikipedia_cfl_leaders` (migration 174, DS1 only; raw archived first under `wikipedia-cfl-leaders/`). `db/build/238` writes `core.team_season_leader` (migration 175,
  `api.team_season_leader`; the source key is `enwiki:<title>@<revision id>`). **A name links to a player only where the match is certain**: the article it links to is a Wikidata item that is a person of
  `core.external_id` (a merged item followed), or exactly one player of that club's roster that season has the name and he is not another item than the one linked; never the name alone. Every other name stays
  text, in its place, and each club season with such names is one `meta.data_issue` row (`cfl_leaders`). `bash db/tests/cfl-leaders.sh` tests it on scratch. The site draws the section on a CFL club's season
  page (`components/ClubLeaders.tsx`) and hides it while the view is missing or empty.
- **MLB's rival and predecessor leagues** (the National Association 1871-75, the American Association 1882-91, the Union Association 1884, the Players' League 1890, the Federal League 1914-15;
  `na`, `aa`, `ua`, `pl`, `fl`; John, 2026-10-26, `docs/baseball-family.md`) come from the Retrosheet game logs, which carry each game's league. `db/build/139` adds the leagues (parent `mlb`), `db/build/140`
  puts every game and team season in the season of its own league and gives each franchise one `core.franchise_league` row per league, never counted in MLB's records. The National Association is
  not recognised by MLB as a major league (a note on its pages). A club that played on is one franchise across leagues: `db/seed/baseball_club.csv` folds a second Retrosheet team id into the first
  (the Cardinals' AA years are logged as SL4 beside SLN, then Louisville, Washington, the Cleveland Spiders, the Boston Reds, Baltimore) and gives BR4 from 1890 its own club (the Brooklyn Gladiators,
  not the Dodgers). The pennant of a league of its own is its championship (`mlb_pennant_na` ... `mlb_pennant_fl`, step 167); the World's Championship Series 1884-90 stay in MLB's season.
  A database built before this is split in place by `db/build/pending/baseball_family_repair.sql` (every id stays), then 140 is rerun; `db/checks/102` watches it.
  **Dates (John, 2026-11-02/03, "use the other sites as gospel"):** in the seasons SPX holds (2002-2011) step 140 pairs an SPX game that no date matched with the Retrosheet game of the same two clubs, season, phase and
  score (nearest date, one to one) at any distance, because SPX dates a game that was rained out and played later by the day it was first scheduled and now and then mistypes a month (MIN@CHA 2007-07-06 game 2 sat at 2007-04-06).
  The SPX row keeps its game id and its date is set to Retrosheet's in place, each change logged once in `meta.data_issue` (issue "SPX (spx_database) dates this game X, Retrosheet Y", resolution "Moved to Retrosheet's date ..."; the
  log is not deleted by a rerun, which finds the dates equal). The one exception is a suspended game: when Retrosheet's `completion` field names the day SPX has, SPX's date (the finish) stays, as for the 2008 World Series game 5 on
  2008-10-29. A Retrosheet game with no SPX counterpart is added as before. After a rerun of 140 rerun `199_game_venue`, `209_venue_game_summary`, `235_game_field_mlb` and `179_abbreviations`; `db/checks/108` must read 0.
- **Minor-league hockey** (the AHL, 1936-37 to 2025-26, `ahl`; John, 2026-10-28: every Canadian and American league, one league at a time) comes from English Wikipedia (CC BY-SA 4.0): each
  season article's standings (with the NHL club(s) each club was affiliated with), its Calder Cup bracket or sentences, and the playoffs article's {{NHLPlayoffs}} games, fetched and parsed by
  `scripts/hockey_minor/season.py LEAGUE` into `legacy_wikipedia_hockey_minor` (migration 158; one `league` column, so the next league needs no migration), the raw wikitext archived first
  (`wikipedia-hockey-minor/<league>/<year>/...`). `db/build/229` builds the seasons, franchises (`db/seed/hockey_minor_club.csv`: a renamed or relocated club is one franchise, as the league
  article's list of teams tells it), standings, playoff series (core.series, as a result), the games an article writes out and the Calder Cup champions (the infobox; none in 2019-20 and
  2020-21); divisions and conferences come from step 178, and step 165 leaves the league alone. The AHL is a league of its own, not a child of the NHL (no `PARENT`), and none of its clubs is
  the franchise of its NHL affiliate. No article tabulates a regular season, so no regular-season game exists. `bash db/tests/ahl-from-wikipedia.sh`; parser tests
  `python3 -I -m unittest discover -s scripts/hockey_minor -p 'test_*.py'`. The link to the NHL is `core.team_season_affiliation` (migration 160, `api.team_season_affiliation`), built by
  `db/build/232` from the standings' affiliation column: a code is placed on an NHL franchise only when exactly one NHL franchise's identity carries that abbreviation that season, else it keeps its
  label with no parent and is logged in `meta.data_issue` (`bash db/tests/ahl-affiliation.sh`, `db/checks/104`). The site shows the league on `/more-hockey` ("More hockey": minor and junior leagues by
  level, `MORE_HOCKEY_LEVEL` in `web/src/lib/leagues.ts`; one link under the NHL in the menu; no menu entry and no `PARENT` for the leagues on it), a club's NHL parent on its pages and in the season's
  standings, and an NHL club's farm teams on its page. The IHL (`ihl`, and `ihl2` for 2007-10), the junior leagues, the SPHL and the FPHL are on the list too. A league on it shows nowhere (no list, chip or sitemap line, and its pages are the 404) until `api.season_summary` holds a season of it (`unreleased` in `web/src/lib/moreHockey.ts`).
  **The ECHL** (`echl`, 1988-89 to 2025-26, the East Coast Hockey League until 2002-03; the second league) is the same pipeline: `season.py echl`, `db/build/233` (franchises from the league article's
  timelines and list of defunct teams: the first Cincinnati Cyclones became the Birmingham Bulls and the Atlantic City Boardwalk Bullies, the second began as the Louisville RiverFrogs), `178` and `234`.
  The articles give the champion in an infobox only from 1999-2000 (the league's list of seasons names the others), the bracket as a template, a template page (`{{2013 Kelly Cup Playoffs}}`), game blocks
  or game tables, so the series come from whichever the season has; the column the 1996-97 to 2000-01 tables head T counts overtime losses (the league had no ties) and is read so. The champion is the
  Riley Cup's until 1995-96 (one award, `echl_kelly_cup`). 234 places the NHL parent from the article the standings cell links to (`affiliation_links`, migration 163), the label of a placed club being
  its abbreviation that season; the AHL parent is not loaded (the articles name it only where it changed; the table can hold it after the NHL clubs with `parent_league_code` `ahl`).
  `bash db/tests/echl-from-wikipedia.sh` (it builds an NHL from `db/tests/echl-nhl-fixture.sql`).
  **The IHL** (`ihl`, 1945–46 to 2000–01) and the United Hockey League's IHL era (`ihl2`, 2007–08 to 2009–10) use the same loader and legacy tables.
  `fetch.py ihl` and `fetch.py ihl2` cache the season articles, the league histories and the Turner Cup article. `HOCKEY_MINOR_OFFLINE=1` makes
  `season.py` replay from that cache. Archive the raw sources before loading. Steps `244`, `245`, `246` and `178` build the club histories,
  dated home arenas, NHL affiliations, standings, Turner Cup series and champions. Franchise lineages come from the league histories and club articles.
  Clubs that continued into the AHL or ECHL reuse their franchise ids. The two Toledo Mercurys squads in 1948–49 have separate competition entries
  so both division records can be retained. Ranges split on the published move dates for Denver to Minneapolis and Dayton to Grand Rapids.
  NHL affiliation labels come from the season standings or dated club histories. `245` resolves them to a unique contemporary NHL franchise.
  Club and venue Wikidata items are linked using English Wikipedia article page properties. Undated or ambiguous affiliations and venues are left open.
  The postseason build keeps the game-win totals that the season article gives and logs the two finals whose totals differ from the Turner Cup article.
  Round-robin groups and undated games remain in the raw archive. Individual awards and season leaders are outside this load.
  Replay on scratch with `bash db/tests/ihl-from-wikipedia.sh <raw cache> <archive SQL>`.
  **Ontario major junior hockey** (`ohl`, 1933–34 on) uses the same loader. The OHA Junior A tables through 1973–74 come from the consolidated
  list that the individual season titles redirect to. OMJHL and OHL seasons have their own articles. Build `247` dates the club and league
  names, keeps the franchise through moves, and records the CHL umbrella affiliation from its first full season, 1975–76. Build `248`
  places the home arenas. Club Wikidata items come from the Wikipedia articles' page properties.
  Build `249` loads the standings and J. Ross Robertson Cup series. The 2026–27 standings are a dated snapshot. The 2019–20 playoffs and
  the entire 2020–21 season were cancelled. The early OHA summaries mostly give only the final. Points and aggregate goals stay distinct from
  games won, and the archive retains the printed records where a number is inconsistent or missing. In 1978–79 the Emms semifinal was a
  three-team round robin after the league voided the Windsor–London quarterfinal result.
  The Memorial Cup (`memorial`) reuses the Ontario franchises in a separate national competition. `season.py memorial` reads the annual
  Cup articles, champions list and George Richardson Memorial Trophy table. Build `250` loads the finals, published early national playdowns involving an Ontario club, and tournament-stage
  game-win totals from 1972 onward. A tied round-robin matchup has no series winner. The 1981 tournament article and champions list disagree
  on the final score. Both readings are recorded. Individual awards and season leaders follow the AHL and ECHL scope and are omitted.
  Archive the source cache before applying the generated load. `season.py ... --sql-out FILE` writes the SQL without a database connection.
  Replay with `bash db/tests/ohl-from-wikipedia.sh <raw cache> <archive SQL>`.

  **Western major junior hockey** (`whl`, 1966–67 on) uses the same tables and parser. Build `251` dates the CMJHL, WCJHL, WCHL and WHL
  names and links the clubs to the CHL from 1975–76. Club histories distinguish the three Edmonton Oil Kings franchises and the two New
  Westminster Bruins franchises. Build `252` links dated arenas, reusing venue items where Wikipedia points to an arena in Wikidata.
  Build `253` loads the regular-season tables and the President's Cup and Ed Chynoweth Cup playoffs. In the 1968–69 points series, scores
  and game-win totals are stored separately when available. In some 1970s and 1980s playoff round robins the articles give club totals
  without head-to-head results. The 2026–27 standings are the November 29, 2026 snapshot. The league cancelled the 2019–20 and 2020–21 playoffs.
  Run `season.py memorial --with-whl` with the Ontario, WHL and Memorial Cup caches to include the western playdowns and link WHL entrants.
  Run build `250` after `251` so those entries reuse the league franchise and keep existing tournament IDs. The tournament stages include
  the semifinal separately from the round robin when an article uses bold labels between game boxes. Individual awards and season leaders
  remain outside the hockey minor-league load. Replay with `bash db/tests/whl-from-wikipedia.sh <combined raw cache> <archive SQL> <Ontario baseline load SQL>`.

  **Quebec and Maritimes major junior hockey** (`qmjhl`, 1969–70 on) uses the same English Wikipedia season loader and legacy tables.
  Build `254` dates the league's December 2023 name change and assigns the clubs to the CHL from 1975–76. Cornwall and the Montréal
  Junior Canadiens lineage reuse the Ontario franchise IDs. The two Quebec Remparts histories, the two Sherbrooke Castors histories,
  and the Lewiston Maineiacs and Sherbrooke Phoenix each have distinct franchise mappings where their histories diverge.
  Build `255` links the dated home arenas. Shawinigan opened its new arena on December 27, 2008. The 1979–80 Verdun/Sorel club shared
  its home schedule between two arenas.
  Build `256` loads standings and the President's Cup and Gilles-Courteau Trophy series. Both division and league ranks are kept where
  printed. The 2026–27 standings are the November 28, 2026 snapshot. The 2019–20 playoffs were cancelled.
  Some playoff round robins publish totals only. The 1991–92 season and trophy articles give different final scores.
  Run `season.py memorial --with-whl --with-qmjhl` with the three junior-league caches and the Ontario Memorial Cup cache.
  Build `250` then links the QMJHL entrants and loads two 1970 national playdowns while preserving existing tournament IDs.
  Individual awards and season leaders follow the AHL and ECHL scope. Replay with
  `bash db/tests/qmjhl-from-wikipedia.sh <combined raw cache> <QMJHL archive SQL> <Ontario load SQL> <WHL load SQL> <WHL Memorial Cup load SQL>`.

  **United States Hockey League** (`ushl`, 1961–62 through 2025–26) uses the same loader and tables.
  The first season article dates the start of the USHL competition to 1961. Its pre-1961 predecessors and the separate 1945–51 USHL have their
  own histories. Build `280` records the senior era, the 1977–79 mixed senior and junior seasons, and the junior tiers using the 2002–03
  boundary in the brief. Some club histories date the Tier I change to 2001. The original Waterloo Black Hawks became the first Dubuque
  Fighting Saints. The Hennepin Nordiques became the second Waterloo franchise. The Austin Mavericks became the junior Rochester Mustangs,
  whose dormant franchise was reactivated as the current Muskegon Lumberjacks. Des Moines Oak Leafs and Milwaukee Admirals reuse their IHL and
  AHL franchise ids. Build `281` adds dated home arenas. A shared Wikidata item that describes both Waterloo franchises stays unassigned.

  Build `282` keeps the regular-season tables, including the printed divisions and conferences through `178`, and the senior championship,
  Clark Cup and Anderson Cup winners. Migration `200` holds the parsed regular-season winners, including the 2004–05 Anderson Cup tie.
  The postseason comes from series totals, game-by-game brackets, game boxes and historical club tables. The 2007 Final Four scores count as
  single games. Many early playoff rounds are missing from Wikipedia. Published finalists with no game totals retain unknown wins.
  Omaha's 1994 win follows the Cup list and the Des Moines club history. Lincoln's 2002–03 Anderson Cup follows the league's Cup table and
  the standings. The 2019–20 pandemic cancelled the playoffs, and Chicago received the Anderson Cup. The 2026–27 title yielded no article
  in the archived fetch. Individual awards and season leaders follow the AHL and ECHL scope.
  Archive the raw sources first, then generate the load with `season.py ushl --sql-out FILE` from the offline cache.
  Replay with `bash db/tests/ushl-from-wikipedia.sh <raw cache> <archive SQL>`.

  **SPHL** (`sphl`, 2004–05 on) is an independent single-A professional league. It began as the Southern Professional Hockey League with
  surviving SEHL and WHA2 clubs and expansion clubs, and adopted SPHL as its name in 2023. `season.py sphl` uses the same legacy tables.
  Build `300` dates the club names, cities and membership and links each unambiguous Wikidata item. The 2004 SPHL Cottonmouths
  expansion club and the departing ECHL franchise are separate. The linked Wikidata item covers their combined history.
  Build `301` links the published home arenas.
  The Barracudas' club article dates their move to Jacksonville Ice to 2007–08, when the season table still lists their previous arena.
  Build `302` loads the regular-season standings, President's Cup series and winners, and William B. Coffey Trophy winners.
  Early brackets print goals per game, which the parser counts as game wins. The 2005–06 season article calls Knoxville's Cup finalist
  the Florida Seals, their name during that season. Both trophies went unawarded in 2019–20. The 2026–27 article lists clubs and arenas
  and leaves standings and playoffs pending. Individual awards and season leaders follow the AHL and ECHL scope.
  Archive the English Wikipedia source files and revision metadata before the legacy load. Replay with
  `SCRATCH_PORT=7744 bash db/tests/sphl-from-wikipedia.sh <raw cache> <archive SQL>`.

  **North American Tier II junior hockey** (`nahl`, 1975–76 on) uses the same legacy tables. Build `320` dates the GLJHL, NAJHL and NAHL names
  from the season register and gives the AFHL/AWHL merger partner separate membership records. Eight AWHL clubs keep their franchises in
  the 2003–04 NAHL season. Build `321` places dated home arenas from English Wikipedia club histories. An item shared by both junior A
  Wenatchee Wild franchises stays unassigned. Build `322` loads regular-season standings, regular-season champions and Robertson Cup winners
  and matchups. From 1995–96 the playoff evidence includes wins, game scores and round-robin score matrices. Earlier season articles name
  the winner with no series results. The 2019–20 Robertson Cup was cancelled. The 2026–27 article has no published standings at the archived revision,
  so the league article supplies its 36 active clubs and divisions. Individual awards and season leaders remain outside the load.
  Migration `201` stores the season article's revision in the DS1 legacy table; the published regular-season champion goes in migration `200`'s column. Replay with
  `bash db/tests/nahl-from-wikipedia.sh <raw cache> <archive SQL>`.

  **Federal Prospects Hockey League** (`fphl`, 2010–11 onward) uses the same loader and the existing minor-league legacy tables.
  This independent Single-A professional league completed its change from Federal Hockey League to Federal Prospects Hockey League
  for 2019–20. Builds `340` and `341` load the club identities, public Wikidata links and dated home arenas. The league's timeline
  treats Baton Rouge's 2026 ownership change as a franchise continuation. The club articles identify Southwest Pennsylvania Magic
  and Steel City Warriors as separate entries with separate records, and the Berkshire Battalion as the franchise that became Dayton Demolition. The Athens Rock Lobsters and the Pee Dee IceCats
  joined the SPHL for 2026–27: where the SPHL build already holds their Wikidata items, build `340` continues those SPHL franchises
  (keyed `fphl:ATHENS` and `fphl:RIVERSHARKS` through `core.external_id`) instead of creating second ones, so run it after `300`.

  Migration `210` keeps the extra standings columns and the source of each regular-season champion on DS1 (the champion goes in migration `200`'s column). Build `342` uses the season tables,
  brackets and prose. English Wikipedia covers 2020–21 through 2022–23 in its league history rather than dedicated season articles.
  The club records supply the published standings for those years. Columbus and Elmira have placements only for 2020–21, and some
  2021–22 and 2022–23 clubs lack a numerical record. The 2026–27 article gives team alignments and has no published standings or playoffs.
  The two split franchise records in 2012–13 retain their separate published lines in legacy and share one team season per franchise in core.
  The 2019–20 playoffs were cancelled. Columbus swept Elmira in the separate 2020–21 Ignite Cup. Individual awards and season leaders are outside this load.
  Archive the source cache before loading. Replay with `SCRATCH_PORT=7748 bash db/tests/fphl-from-wikipedia.sh <raw cache> <archive SQL>`.

  **British Columbia junior A hockey** (`bchl`, 1961–62 onward) uses the same Wikipedia loader and legacy tables. Build `360` records the
  OMJHL, OJHL, BCJHL and BCHL eras, including the league's change to independent junior hockey in 2023. The Victoria Cougars reuse
  their WHL franchise. Dated arenas come from club, arena and league articles in build `361`. Club Wikidata IDs come from Wikipedia
  page properties. Items shared by separate club histories are left open.

  Build `362` reads the season tables or the club articles' season-by-season results where the season article is missing. Conference ranks
  stay separate from division membership. A partial set of club rows stays partial, and a playoff final can have a known winner with unknown
  games won. The 2020 playoffs ended after the first round, and the 2021 pod season had no playoffs. The 2026–27 article has no standings
  table. The 1978 league history and title table disagree. The build uses Nanaimo for the playoff championship and Merritt for the regular
  season, as described in the league history. In 2008–09 the Ron Boileau Trophy and standings support Victoria's regular-season title.
  The league renamed the Fred Page Cup to the Rogers BCHL Cup in 2025–26.

  Build `363` places BCHL entrants in the editions of the Centennial Cup they entered, based on the actual tournament field and early
  national brackets. The published finals supply the winners. The 1968 and 1969 Memorial Cup playdowns use the existing build `250`
  with `season.py memorial --with-whl --with-bchl`; existing matchups and team-season IDs survive a replay. Individual awards and leaders
  follow the AHL and ECHL scope.

  Replay `season.py bchl --sql-out FILE` with `HOCKEY_MINOR_OFFLINE=1`, `HOCKEY_MINOR_RUN_DATE` set to the fetch day and `HOCKEY_MINOR_CACHE`
  pointing at the archived raw directory. The raw directory includes the league articles and MediaWiki responses with revision IDs and
  wikitext for club histories, league seasons and the national editions. Replay the full scratch gate with
  `bash db/tests/bchl-from-wikipedia.sh <raw cache> <archive SQL> <Memorial cache> <WHL load SQL>`.

  **Alberta Junior Hockey League** (`ajhl`, 1963–64 on) uses the same load tables. The first season consisted of playoffs. The AJHL continued as Junior A
  when major junior split off in 1970 and remained in the CJHL after five clubs joined the independent BCHL in February 2024. Build `380` places
  the clubs and dated eras, reusing those five BCHL franchise IDs through verified Wikidata items where available. Build `381` places the dated arenas.
  Build `382` reads the regular-season records and divisional finishes that the season articles and club histories give. It retains the opening-round
  series from 2019–20 and records that the pandemic ended that postseason without a champion. The 2020–21 Inter Pipeline Cup was also unawarded.
  The league's championship table fills historical winner and runner-up gaps. Unpublished game-win totals stay empty. The Dave Duchak Trophy uses
  the published overall first-place finishes. The club histories leave holes in the older standings, series scores and division assignments.
  Check 052 requires alignment where the source names a group.
  Run build `363` after `380` to link the existing national finalists to their AJHL franchises while keeping the tournament team-season IDs.
  Build `383` adds AJHL entrants and title winners to the separate national Junior A competition (`centennial`) from the Centennial Cup article
  and its annual tournament fields. Regional qualifiers remain outside that competition. Individual awards and season leaders follow the AHL and ECHL
  scope and are omitted. Archive the cached revisions before loading the SQL generated by `season.py ajhl --sql-out FILE` and
  `season.py centennial-ajhl --sql-out FILE`. Replay with `bash db/tests/ajhl-from-wikipedia.sh ARCHIVE AJHL_LOAD CENTENNIAL_LOAD`.

  **Saskatchewan junior hockey** (`sjhl`, 1968–69 on) uses the same legacy tables. The modern SJHL was Junior A in its first two years and
  Tier II Junior A after the 1970 realignment. Build `400` dates its SAJHL and SJHL names and reuses shared club lineages, including Regina and
  Prince Albert. Build `401` assigns published home arenas. `season.py sjhl --sql-out FILE` reads an archived cache with revision manifests for
  the league, its season articles and club histories. Build `402` uses the season tables and brackets where available and club histories for the
  earlier seasons. The league championship table supplies the trophy names, finalists and winners. Conflicting or missing win totals stay open.
  Build `403` links published Memorial Cup and Centennial Cup entrants to their SJHL franchises. It labels regional playdowns separately and
  runs after the other national cup builds. The 2019–20 playoffs and 2020–21 season ended early. Wikipedia has no 2026–27 standings in the
  archived revision. Individual awards and leaders follow the existing minor-hockey scope. Replay with `bash db/tests/sjhl-from-wikipedia.sh
  <archive SQL> <load SQL>` on scratch port 7744.
  **Manitoba junior hockey** (`mjhl`) uses the same legacy tables. The league's championship list includes a 1918 final before the
  season index begins, so build `420` keeps it as a Winnipeg and District League season. The league becomes Junior A in 1970.
  Build `421` links dated arenas. The 1968 and 1980–85 provincial Turnbull Cup opponents have a team-season for the series
  without gaining MJHL membership. The early and revived Portage Terriers are separate clubs. The Wheat Kings reuse their
  WHL franchise and the later Flin Flon team stays separate from the major junior franchise.
  Build `422` loads the published standings, league playoffs and champions, including regular-season champions. The season
  article takes precedence for scores, club histories fill gaps, and aggregate goals, points and unfinished series remain
  distinct from game wins. The national Junior A field and champions come from the Centennial Cup articles and finals
  tables, with the Royal Bank Cup and 2019 names kept. Build `423` links those entrants to their MJHL franchises. The
  pre-1970 Memorial Cup was the national junior championship of the earlier tier. Individual awards and season leaders
  remain outside this load. Use `season.py mjhl --sql-out FILE` and `season.py centennial-mjhl --sql-out FILE` on the archived
  revisions. Replay with `bash db/tests/mjhl-from-wikipedia.sh ARCHIVE MJHL_LOAD CENTENNIAL_LOAD`.
  **Ontario junior hockey** (`ojhl`, 1954–55 through 2025–26) uses the minor-hockey source tables. The league history dates
  the Central Junior B, Central Junior A pilot, OPJHL and OJHL names. In 2009–10 the OJAHL season and the one-season Central
  Canadian Hockey League (`ojhlcchl`) have their own standings and champions. The OHA Buckland Cup final between their champions
  appears once. The separate 1972–87 OPJHL and Ottawa's Central Canada Hockey League have their own histories.
  The legacy rows use the columns of migrations `200` and `201`. Archive the source revisions first,
  then replay `season.py ojhl --sql-out FILE` and `season.py ojhlcchl --sql-out FILE` with the cached manifests.
  Builds `440` and `441` date the clubs and arenas, reusing franchise and venue IDs where Wikipedia links the same Wikidata
  item. Build `442` loads published standings, league playoffs and both kinds of champion. In 1998–99, Bramalea and Milton
  played two distinct series. Some early seasons and the seasons without a dedicated article have partial standings and playoff
  results. Game-win totals missing or disputed in the allowed sources stay unset. A provincial Junior B or regional Junior A
  tournament stays outside the league playoffs.
  Build `443` attaches the OJHL clubs to their published Centennial Cup fields and keeps existing tournament team IDs.
  Run it after the shared Centennial Cup builds. A league or regional championship alone does not establish a national
  appearance. Individual awards and season leaders follow the AHL/ECHL scope and are omitted.
  Replay with `SCRATCH_PORT=7744 bash db/tests/ojhl-from-wikipedia.sh RAW ARCHIVE`.
  **Central Canada Hockey League** (`cchl`, 1961–62 on) uses the same minor hockey legacy tables. Build `460` loads the
  league and club eras, including its years of Memorial Cup eligibility and the switch to Tier II Junior A in 1970. Cornwall and
  Hull reuse the franchises identified by their verified Wikidata items. Build `461` places home arenas from dated club and venue
  histories. A venue without a documented start stays unassigned in earlier seasons.
  Run `season.py cchl --sql-out FILE` with the archived league, season and club revisions. Build `462` keeps the published
  standings, division labels, game-win totals and both kinds of league champion. The league's list gives many early champions
  without a series score. Club articles fill published gaps. Where results differ, a season bracket takes precedence.
  The 2019–20 playoffs stopped after one game, and the league cancelled the 2020–21 season. The 2026–27 article supplies a
  schedule format and no standings.
  Run `season.py cchl-national --sql-out FILE` against the same cache. Build `463` links the Memorial Cup playdowns and
  Centennial Cup, Royal Bank Cup and 2019 National Junior A Championship entries to their existing club franchises.
  A regional result alone does not establish a national tournament appearance. Rockland's original franchise won in 1976, and
  Pembroke won in 2011. Individual awards and season leaders remain outside the minor hockey load.
  Replay with `bash db/tests/cchl-from-wikipedia.sh <raw cache> <archive SQL>`.

  **Maritime junior hockey** (`mhl`, 1967–68 onward) uses the same load tables. The league's timeline and club histories
  supply its Metro Valley, Maritime Junior A and Maritime Junior Hockey League names. Build `480` gives the league's first
  decade its Junior B level and dates the 1977 promotion to Tier II Junior A. The league's finals table already labels
  1976–77 Junior A. The clubs that reused the Truro Bearcats, East Hants Penguins and Valley Wildcats names have separate lineages. The 1968–71
  Maritime Junior A Hockey League was another league. Woodstock and Grand Falls, and St. Stephen, Fredericton and Chaleur,
  are continuations. Build `481` links the published home venues.

  Build `482` loads the season standings, club records, regular-season first-place finishers and published playoff
  matchups. The league finalists table supplies the Callaghan, Kent, Canadian Tire and Metalfab MHL Cup eras.
  Earlier articles often give a champion without an opponent or a series score. The 2020 playoffs did not start.
  The 2021 North Division awarded its title, and the league championship was unawarded. The 2025–26 season article
  prints North and South in reverse order relative to the league's team table. The stored standings retain their
  published headings. The 2026–27 listing gives clubs and divisions; the dedicated season article is unavailable.

  Build `483` reuses the national Junior A competition's seasons and awards. It counts published national fields
  and national-stage playdowns, including the 1983 semifinal, and omits regional-only rounds. The 1980 tournament
  article lists the national field in North York; the league history gives a conflicting account of Cole Harbour
  hosting. The 1989 Summerside appearance belongs to its Island Junior Hockey League era. Individual awards
  and leaders follow the AHL and ECHL scope. Archive the recorded Wikipedia revisions, then replay `season.py mhl --sql-out FILE`
  and `season.py centennial-mhl --sql-out FILE` with the archive as `HOCKEY_MINOR_CACHE`. Replay with
  `SCRATCH_PORT=7744 bash db/tests/mhl-from-wikipedia.sh ARCHIVE LEAGUE_LOAD NATIONAL_LOAD`.

- **Wikidata athletes for meigen-sports** (the 2,000-person list of the meigen-sports package, and the bios of its first list). Seeds in `db/seed/wikidata_meigen_*.csv` (CC0, English Wikipedia lead text CC BY-SA 4.0 for `wiki_page`), loaded by `scripts/wikidata_meigen/load.py` (the athletes) and `load_bio.py` (bios, clubs, honours, Wikipedia pages) into `legacy_wikidata_meigen` (migrations 121 and 190; 191 adds the `core` tables), then mapped onto `core` by Wikidata id only (never by name) by `db/build/215`, `217` and `239` (`core.person_sport`, `core.person_career`, `core.person_honour`, `core.person_image`, empty `core.person` fields). No sex or gender, ethnicity, religion, health (no para label), family or politics. `bash scripts/wikidata_meigen/test_scratch.sh` and `bash scripts/wikidata_meigen/test_bio.sh` run them on a scratch Postgres.
- **Olympic results** (the men's and women's 100 metres at every Summer Games from 1896, every round; swimming and the other races follow in the same shape; John, 2026-11-03: "get real data first, then be able to show", feeds kyogijo's race replays) come from English Wikipedia's event articles (CC BY-SA 4.0) and the Wikidata item of each linked athlete (CC0), fetched by `scripts/olympics/fetch.py` (`articles`, then `titles`; about 60 requests through the shared limiter), the raw wikitext kept under `~/Projects/backups/spx-stats/raw/wikipedia_olympics/<date>/` and archived first. `scripts/olympics/parse.py` reads every table under Results (heat or race, lane, rank, athlete and the article he links, nation as the IOC code, reaction, time, hand time, wind, marks, DNS/DNF/DQ) into `legacy_wikipedia_olympics` (migration 193, DS1 only); `db/build/241` builds `core.olympic_games`, `olympic_event`, `olympic_race` and `olympic_result` (migration 194; `api.olympic_result`, `api.olympic_event`), ids kept on a rerun. An athlete is tied to `core.person` only through a Wikidata id (`core.external_id`), else the name stays text with its qid. **DS1 only, no production release until the Olympic pages ticket is under way (John, 2026-11-03).** Olympedia, World Athletics, World Aquatics and Omega results are not fetched: their terms need John's decision. Tests: `python3 -I scripts/olympics/test_parse.py`, `bash db/tests/olympics.sh` (add `RAW=<raw dir>` for the real files). **Swimming** (freestyle: the 50, 100, 200, 400, 800 and 1500 m, men and women, every Summer Games whose article exists, 202 articles; not the 1904 yard races or the 1896/1900 odd distances) is in the same tables: `event_key` `100free-m`, `100free-w`, `50free-m` and so on (`events.py`, `db/seed/olympic_event.csv`: sport `swimming`, stroke `freestyle`). The parser also reads a swim-off (race number 91, 92), lettered finals (Final A is race 1, Final B race 2; `heat_label` says which), a rowspan in the last columns, and the "Statistics" table of the 2024 articles into `splits` (migration 195 adds the column to the legacy table; `core.olympic_result.splits` is `[{"m": 50, "s": 22.28}, {"m": 65, "from": 50, "s": 6.57, "interval": true}]`). Splits are printed only for the 2024 finals (about 8 swimmers each); no article prints reaction times. A few 1956-64 articles name the country, not the IOC code, so `nation_ioc` is null there and the name is in the raw cells. Raw folder `~/Projects/backups/spx-stats/raw/wikipedia_olympics_swimming/<date>/`, archive prefix `wikipedia-olympics-swimming`.
Backstroke, breaststroke, butterfly and individual medley use the same tables. The 1904 men's 100-yard backstroke and 440-yard breaststroke have distinct event keys and leave `distance_m` empty. Positions printed as a range stay in `place_text`. In a table under a numbered semifinal heading, a Heat column can describe the preceding round, so the heading identifies the race. The 2024 men's 200 m butterfly final gives Léon Marchand 1:51.21 and a 53.46-second split at 100 m.

Swimming relays use one result row per team, with `relay_legs` holding the athletes in source order (migration 199). Individual results leave it null. Relay entries have a leg number when the order is given, a name, any English Wikipedia link, and times when printed. A leg time is its duration. A cumulative time is measured from the start of the race. Names listed for other rounds or with ambiguous leg order have a null leg number. Build 241 attaches a person only through a Wikidata id. A team row with no named athletes has an empty array. The 2008 men's 4 × 100 m freestyle final has the USA in 3:08.24, with Jason Lezak's last leg in 46.06.

Athletics also includes the 200 m, 400 m, 100/110 m and 400 m hurdles, 800 m, 1500 m, 3000 m steeplechase, 5000 m, 10,000 m, and 4 × 100 m and 4 × 400 m relays. An intermediate table names the athlete whose split it prints. An athlete's split is attached to their result in that race. For example, David Rudisha's 2012 men's 800 m final gives 49.28 at 400 m and 1:40.91 at the finish. The 2024 men's 4 × 100 m results name Andre De Grasse on Canada's 37.50 winning team.

Four Seoul 1988 distance articles give the results of eliminated runners together. Those rows carry the indicated qualifying round and retain the printed overall rank in `place_text`. Heat assignments, times for advancing runners in those rounds, and within-heat places are absent from those tables.

To add an event: a line in `scripts/olympics/events.py` and `db/seed/olympic_event.csv`, then fetch, parse, load, build.

- **Betting lines** (`core.betting_line`, a Turso table, never production; John, 2026-11-03: "get all betting odds onto Turso", "all the lines we can", holes stay holes). Lines only, as a source published them: no wagers, no member data, nothing estimated, nothing copied from a source that is not allowed. Three sources are in:
  - **SPX** (`spx_database`, 2002-2011; MLB, NBA, NHL, NFL, CFL) from the SPX moderators' table, built by `db/build/100`.
  - **nflverse** (NFL, 1999 on; green, CC BY 4.0, credit "NFL data from nflverse (github.com/nflverse), CC BY 4.0."). The licence is the nflverse-data repository's `LICENSE.md` ("Attribution 4.0 International"; section 2(a)(1): "reproduce and Share the Licensed Material, in whole or in part; and produce, reproduce, and Share Adapted Material"), read 2026-11-03; it covers the `schedules` release whole, and nflreadr's data dictionary lists the line columns as part of it (`spread_line`: "A positive number means the home team was favored by that many points, a negative number means the away team was favored by that many points"; `total_line`; `home_moneyline`, `away_moneyline`; the spread and total prices). The dictionary names no upstream source for the lines. No new download: the columns are already in the `row` of every `legacy_nflverse.game` line (`scripts/nflverse_load.py` keeps every column), and `scripts/nflverse/games_load.py` refreshes that table from the games.csv files already in Dropbox `raw/nflverse/` (the first file and the daily job's season files; later file wins). `db/build/242` writes one line a game through `core.external_id` (the nflverse game id), `source_key` `nflverse:line:<game_id>`, only what the source states: the favourite and its money line where the spread names a favourite (a pick'em has none), the spread, the total. The underdog's money line, the prices on the spread and the total and the moment (nflverse does not say) are not stored.
  - **CollegeFootballData** (college football, 2013 on; cfbd, green, terms in `docs/cfbd-data.md` section 5: section 4 allows "private storage and normalising of responses" and "displaying reasonable portions of factual data", section 5 bars a standalone dataset or bulk download, so lines are shown, never offered as a file). `legacy_cfbd.betting_line` (38,325 lines of 13,515 games, one per game and provider: Bovada, Caesars, DraftKings, William Hill, consensus, ESPN Bet and others, as CFBD names the sportsbook or aggregator; ESPN Bet is a sportsbook, no ESPN data) is built by `db/build/243`: a CFBD game is matched to our Wikipedia game of the same season, the same two programs and a date a day apart at most (the name mapping of `db/build/231`; CFBD's ids are ESPN's and are never stored in `core`), the line's `source_key` is `cfbd:<our game's key>:<provider>`, `set_by` the provider. CFBD's `spread` is the home side's view (negative: home favoured; checked against `formattedSpread` on all 38,173 lines with a spread: 100 percent agree); a game CFBD lists with the sides the other way round (neutral sites) flips the favourite. Where CFBD gives `spreadOpen` or `overUnderOpen` the provider gets a second row `...:open`, `line_moment` 'open'; the unqualified values carry no moment (CFBD does not say when they were taken). One row has a negative total (-1): a hole. A CFBD game with no Wikipedia game in `core` (FCS against FCS, an unloaded season) has no line.
  - Both steps update a line in place, delete only their own source's lines whose game or provider is gone, and give a line deleted with its game (150, 230 and 155 delete games) the id `ingest.row_id_map` remembers (migration 196 adds `core.betting_line` to `ingest.row_id_current`, so check 093 watches it; run 221 after the first load). The id is the primary key of the Turso table. `bash db/tests/betting-lines.sh` tests all three scripts on a scratch Postgres (port 7745). Order on DS1: 196, the `games_load.py` file, 242, 230 (when not current), 243, 221; a release of `core.betting_line` (and `api.totals`) to Turso.
  - **Production holds no lines** (checked 2026-11-03: no `core.betting_line`, no view or function reads it; `api.totals` is a one-row table). The site does not draw lines anywhere yet: the home page shows only their count (`api.totals.lines`, from Turso). A page that draws them would read `core.betting_line` from Turso (`web/src/lib/turso`) and credit nflverse and CollegeFootballData ("Data provided by CollegeFootballData.com").
  - **Coverage** (games with a line / games played, `db/review/betting_line_coverage.sql`, a read-only query with no baseline: it is meant to grow; run it on DS1 for the live figures). The table is that query on a scratch copy of 2026-11-03: the pro leagues from an older working copy of DS1 (2026-10-11) with the SPX lines, the NFL with nflverse's games.csv of 2026-10-10 and the daily file of 2026-11-02, college football with the Wikipedia seasons 2013-2025 and CFBD's lines. Holes: 2012 on for MLB, NBA, NHL and the CFL (no allowed source yet); the 2011 NBA and NHL seasons (SPX's table stops in mid-season); the NHL 2004-05 lockout; MLB 2002 (SPX has 301 lines) and the CFL's early years; college football before 2013 (CFBD has none in 2010 and 2012) and FCS-only games.

| Season | MLB | NBA | NHL | NFL | CFL | College football |
|---|---|---|---|---|---|---|
| 1999 | 0 / 2,459 (0%) | 0 / 813 (0%) | 0 / 1,231 (0%) | 259 / 259 (100%) | 0 / 72 (0%) | – |
| 2000 | 0 / 2,460 (0%) | 0 / 711 (0%) | 0 / 1,316 (0%) | 259 / 259 (100%) | 0 / 73 (0%) | – |
| 2001 | 0 / 2,464 (0%) | 0 / 530 (0%) | 0 / 1,320 (0%) | 259 / 259 (100%) | 0 / 77 (0%) | – |
| 2002 | 301 / 2,465 (12%) | 1,331 / 1,377 (97%) | 1,429 / 1,440 (99%) | 267 / 267 (100%) | 24 / 86 (28%) | – |
| 2003 | 2,560 / 2,640 (97%) | 1,306 / 1,388 (94%) | 1,423 / 1,428 (100%) | 332 / 333 (100%) | 71 / 86 (83%) | – |
| 2004 | 2,568 / 2,753 (93%) | 1,245 / 1,321 (94%) | – | 331 / 332 (100%) | 86 / 96 (90%) | – |
| 2005 | 2,453 / 2,471 (99%) | 1,313 / 1,326 (99%) | 1,422 / 1,425 (100%) | 334 / 334 (100%) | 86 / 86 (100%) | – |
| 2006 | 2,434 / 2,480 (98%) | 1,308 / 1,319 (99%) | 1,311 / 1,311 (100%) | 267 / 267 (100%) | 77 / 77 (100%) | – |
| 2007 | 2,414 / 2,481 (97%) | 1,304 / 1,319 (99%) | 1,315 / 1,416 (93%) | 267 / 267 (100%) | 75 / 77 (97%) | – |
| 2008 | 2,248 / 2,487 (90%) | 1,309 / 1,316 (99%) | 1,418 / 1,421 (100%) | 333 / 333 (100%) | 76 / 85 (89%) | – |
| 2009 | 2,448 / 2,466 (99%) | 1,299 / 1,318 (99%) | 1,312 / 1,320 (99%) | 332 / 332 (100%) | 77 / 85 (91%) | – |
| 2010 | 2,435 / 2,467 (99%) | 1,303 / 1,311 (99%) | 1,412 / 1,414 (100%) | 331 / 332 (100%) | 77 / 85 (91%) | – |
| 2011 | 2,423 / 2,472 (98%) | 198 / 1,074 (18%) | 679 / 1,316 (52%) | 267 / 267 (100%) | 83 / 85 (98%) | – |
| 2012 | 0 / 2,467 (0%) | 0 / 1,315 (0%) | 0 / 806 (0%) | 267 / 267 (100%) | 0 / 77 (0%) | – |
| 2013 | 0 / 2,469 (0%) | 0 / 1,319 (0%) | 0 / 1,323 (0%) | 267 / 267 (100%) | 0 / 77 (0%) | 848 / 848 (100%) |
| 2014 | 0 / 2,462 (0%) | 0 / 1,311 (0%) | 0 / 1,319 (0%) | 267 / 267 (100%) | 0 / 86 (0%) | 865 / 868 (100%) |
| 2015 | 0 / 2,465 (0%) | 0 / 1,316 (0%) | 0 / 1,321 (0%) | 267 / 267 (100%) | 0 / 86 (0%) | 832 / 870 (96%) |
| 2016 | 0 / 2,463 (0%) | 0 / 1,309 (0%) | 0 / 1,317 (0%) | 267 / 267 (100%) | 0 / 86 (0%) | 866 / 873 (99%) |
| 2017 | 0 / 2,468 (0%) | 0 / 1,312 (0%) | 0 / 1,355 (0%) | 267 / 267 (100%) | 0 / 86 (0%) | 874 / 874 (100%) |
| 2018 | 0 / 2,464 (0%) | 0 / 1,312 (0%) | 0 / 1,358 (0%) | 267 / 267 (100%) | 0 / 86 (0%) | 869 / 884 (98%) |
| 2019 | 0 / 2,466 (0%) | 0 / 1,143 (0%) | 0 / 1,212 (0%) | 267 / 267 (100%) | 0 / 86 (0%) | 881 / 888 (99%) |
| 2020 | 0 / 951 (0%) | 0 / 1,172 (0%) | 0 / 952 (0%) | 269 / 269 (100%) | – | 567 / 570 (99%) |
| 2021 | 0 / 2,466 (0%) | 0 / 1,323 (0%) | 0 / 1,401 (0%) | 285 / 285 (100%) | 0 / 68 (0%) | 887 / 887 (100%) |
| 2022 | 0 / 2,470 (0%) | 0 / 1,321 (0%) | 0 / 1,400 (0%) | 284 / 284 (100%) | 0 / 86 (0%) | 892 / 896 (100%) |
| 2023 | 0 / 2,471 (0%) | 0 / 1,325 (0%) | 0 / 1,400 (0%) | 285 / 285 (100%) | 0 / 85 (0%) | 907 / 910 (100%) |
| 2024 | 0 / 2,472 (0%) | 0 / 1,327 (0%) | 0 / 1,398 (0%) | 285 / 285 (100%) | 0 / 85 (0%) | 904 / 919 (98%) |
| 2025 | 0 / 2,477 (0%) | 0 / 1,324 (0%) | 0 / 1,394 (0%) | 285 / 285 (100%) | 0 / 86 (0%) | 934 / 934 (100%) |
| 2026 | – | – | 0 / 69 (0%) | 65 / 65 (100%) | – | – |

  **Candidates for the NHL, NBA, MLB and the CFL from 2012 (research only, nothing fetched; the ticket asks John for the tier):**
  - **The Odds API** (the-odds-api.com): already seeded green in `scripts/daily/sources.py` (John, 2026-10-19) with no clause recorded. Terms read 2026-11-03 (last updated 31 August 2026): "Permitted uses include ... Storing our data and retaining it indefinitely; Displaying our data in a UI, website, or mobile app, including for commercial use; Calculating and displaying values you derive from our data"; "Do not resell, repackage, or redistribute our data as a standalone data product"; "Attribution to The Odds API is not required, but is always appreciated." The historical odds endpoint ("Historical data is only available on paid usage plans"; NHL from 2020-06-29, NBA 2020-06-27, MLB 2020-06-30, NFL and NCAAF 2020-06-06, CFL 2022-07-02) is a paid plan, which AGENTS.md section 1 bars without John's yes; the free plan gives only today's and upcoming odds, so it could collect a closing-ish line going forward, not 2012-2019. Suggested tier: green for storing and showing (the clause is clear), with the clause and date recorded; no historical purchase unless John agrees.
  - **Sportsbook Review** (sportsbookreviewsonline.com/scoresoddsarchives): Excel archives of scores and opening and closing lines (MLB 2010-2021, "will not be updated"; NHL and NBA files reported removed). Its Terms page (read 2026-11-03): "You may not use or reproduce any content or materials on our website without our express written consent." Suggested tier: red (no use).
  - **Kaggle datasets** (for example NHL "Full Game & Betting Statistics (2004-today)" listed CC0, NBA "Betting Data October 2007 to June 2026" listed CC0, an NBA odds set listed "Other" whose odds came from Sportsbook Reviews Online): the Kaggle pages are not readable without a browser, so licences are from search results, not first-hand, and several say they were scraped from ESPN's public API or from Sportsbook Review pages, so a CC0 label cannot clear what those sources forbid. Suggested tier: red unless a set names an allowed upstream; then grey with notes.
  - Not read: sportsoddshistory.com (answered 503 on 2026-11-03), Sports Insights and Odds Warehouse (paid, commercial). Sportsbooks, ESPN, Covers and Action Network are out.
