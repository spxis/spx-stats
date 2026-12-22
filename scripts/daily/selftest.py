#!/usr/bin/env python3
"""`run.py --self-test`: the parsers and the pairing on small saved excerpts (fixtures/). No network, no database.

Fixtures are excerpts of English Wikipedia articles (CC BY-SA 4.0; revision and authors named in the first line of each).
"""
import datetime, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import games as G, parsers as P, teams as T

D = datetime.date
FAILS = []


def check(cond, what):
    if not cond: FAILS.append(what)


def roster(league, names):
    clubs = []
    for i, (full, loc, nick, abbr) in enumerate(names):
        clubs.append(dict(fid=i + 1, name=full, location=loc, nickname=nick, abbr=abbr, fkey="spx_database:%d" % (i + 1)))
    return T.Roster(league, clubs)


NHL = roster("nhl", [("Toronto Maple Leafs", "Toronto", "Maple Leafs", "TOR"), ("Montréal Canadiens", "Montréal", "Canadiens", "MTL"),
                     ("New York Islanders", "New York", "Islanders", "NYI"), ("Ottawa Senators", "Ottawa", "Senators", "OTT"),
                     ("Nashville Predators", "Nashville", "Predators", "NSH"), ("Vegas Golden Knights", "Vegas", "Golden Knights", "VGK"),
                     ("Colorado Avalanche", "Colorado", "Avalanche", "COL"), ("Utah Mammoth", "Utah", "Mammoth", "UTA"),
                     ("Buffalo Sabres", "Buffalo", "Sabres", "BUF"), ("San Jose Sharks", "San Jose", "Sharks", "SJS"),
                     ("Columbus Blue Jackets", "Columbus", "Blue Jackets", "CBJ"), ("New York Rangers", "New York", "Rangers", "NYR"),
                     ("Carolina Hurricanes", "Carolina", "Hurricanes", "CAR"), ("Florida Panthers", "Florida", "Panthers", "FLA"),
                     ("Philadelphia Flyers", "Philadelphia", "Flyers", "PHI"), ("Washington Capitals", "Washington", "Capitals", "WSH"),
                     ("Boston Bruins", "Boston", "Bruins", "BOS"), ("Tampa Bay Lightning", "Tampa Bay", "Lightning", "TBL"),
                     ("New Jersey Devils", "New Jersey", "Devils", "NJD"), ("Pittsburgh Penguins", "Pittsburgh", "Penguins", "PIT"),
                     ("Detroit Red Wings", "Detroit", "Red Wings", "DET"), ("Seattle Kraken", "Seattle", "Kraken", "SEA")])
MLB = roster("mlb", [("New York Yankees", "New York", "Yankees", "NYY"), ("San Francisco Giants", "San Francisco", "Giants", "SF"),
                     ("Seattle Mariners", "Seattle", "Mariners", "SEA"), ("Miami Marlins", "Miami", "Marlins", "MIA"),
                     ("Baltimore Orioles", "Baltimore", "Orioles", "BAL"), ("Tampa Bay Rays", "Tampa Bay", "Rays", "TB"),
                     ("Boston Red Sox", "Boston", "Red Sox", "BOS"), ("Los Angeles Dodgers", "Los Angeles", "Dodgers", "LAD"),
                     ("Arizona Diamondbacks", "Arizona", "Diamondbacks", "ARI"), ("Cleveland Guardians", "Cleveland", "Guardians", "CLE"),
                     ("Chicago White Sox", "Chicago", "White Sox", "CWS"), ("Houston Astros", "Houston", "Astros", "HOU"),
                     ("Kansas City Royals", "Kansas City", "Royals", "KC"), ("Milwaukee Brewers", "Milwaukee", "Brewers", "MIL")])
NFL = roster("nfl", [("Buffalo Bills", "Buffalo", "Bills", "BUF"), ("Houston Texans", "Houston", "Texans", "HOU"), ("Detroit Lions", "Detroit", "Lions", "DET"),
                     ("Los Angeles Chargers", "Los Angeles Chargers", "Chargers", "LAC"), ("New England Patriots", "New England", "Patriots", "NE"),
                     ("Los Angeles Rams", "Los Angeles Rams", "Rams", "LA"), ("Carolina Panthers", "Carolina", "Panthers", "CAR"),
                     ("Cleveland Browns", "Cleveland", "Browns", "CLE"), ("Pittsburgh Steelers", "Pittsburgh", "Steelers", "PIT")])
CFL = roster("cfl", [("Toronto Argonauts", "Toronto", "Argonauts", "TOR"), ("Montreal Alouettes", "Montreal", "Alouettes", "MTL"),
                     ("Ottawa Redblacks", "Ottawa", "Redblacks", "OTT")])
NBA = roster("nba", [("Boston Celtics", "Boston", "Celtics", "BOS")])


def fx(name):
    with open(os.path.join(HERE, "fixtures", name), encoding="utf-8") as f: return f.read()


def one(cs, date, pred=lambda c: True):
    hit = [c for c in cs if c["date"] == date and pred(c)]
    check(len(hit) == 1, "expected one claim on %s, found %d" % (date, len(hit)))
    return hit[0] if hit else None


def test_parsers():
    # NHL layout A (Visitor | Score | Home): the score is visitor first
    cs, bad = P.parse_nhl(fx("nhl_layout_a.wikitext"), 2026, "Toronto Maple Leafs", NHL, "2026–27 Toronto Maple Leafs season")
    check(not bad, "nhl A unreadable rows: %r" % bad)
    c = one(cs, D(2026, 9, 29))
    if c: check(c["home"] == "Toronto Maple Leafs" and c["score"] == {"Montréal Canadiens": 3, "Toronto Maple Leafs": 2} and c["status"] == "final" and not c["ot"], "nhl A 9/29 %r" % c)
    c = one(cs, D(2026, 10, 6))
    if c: check(c["ot"] and c["ot_n"] == 1 and not c["so"] and c["score"]["Toronto Maple Leafs"] == 5, "nhl A overtime win")
    c = one(cs, D(2026, 10, 8))
    if c: check(c["so"] and c["home"] == "Vegas Golden Knights" and c["score"]["Toronto Maple Leafs"] == 3, "nhl A shootout loss")
    c = one(cs, D(2026, 10, 3))
    if c: check(c.get("inconsistent"), "nhl A: row colour says lost but the score says won must be flagged")
    c = one(cs, D(2026, 10, 13))
    if c: check(c["status"] == "scheduled" and c["score"] is None and c["home"] == "Utah Mammoth", "nhl A scheduled row")
    # NHL layout B (Opponent | Score own-first): '@' = away
    cs, bad = P.parse_nhl(fx("nhl_layout_b.wikitext"), 2026, "Carolina Hurricanes", NHL, "2026–27 Carolina Hurricanes season")
    check(not bad, "nhl B unreadable rows: %r" % bad)
    c = one(cs, D(2026, 9, 29))
    if c: check(c["home"] == "Carolina Hurricanes" and c["score"] == {"Carolina Hurricanes": 0, "Florida Panthers": 1} and c["ot"], "nhl B 9/29 %r" % c)
    c = one(cs, D(2026, 10, 3))
    if c: check(c["home"] == "Philadelphia Flyers" and c["score"] == {"Carolina Hurricanes": 3, "Philadelphia Flyers": 2} and c["ot"], "nhl B 10/3 %r" % c)
    # MLB club article: '@' away, colour or bold pitcher decides who won, '(2)' doubleheader, rain-out, postseason sections
    cs, bad = P.parse_mlb(fx("mlb_yankees.wikitext"), 2026, "New York Yankees", MLB, "2026 New York Yankees season")
    check(not bad, "mlb unreadable rows: %r" % bad)
    c = one(cs, D(2026, 3, 30))
    if c: check(c["home"] == "Seattle Mariners" and c["score"] == {"New York Yankees": 1, "Seattle Mariners": 2}, "mlb loss written 1-2 %r" % c)
    c = one(cs, D(2026, 9, 25), lambda c: c["dh"] == 1)
    if c: check(c["home"] == "New York Yankees" and c["score"]["New York Yankees"] == 2, "mlb doubleheader game 1")
    c = one(cs, D(2026, 9, 25), lambda c: c["dh"] == 2)
    if c: check(c["score"] == {"New York Yankees": 6, "Baltimore Orioles": 3}, "mlb doubleheader game 2")
    c = one(cs, D(2026, 9, 27))
    if c: check(c["status"] == "cancelled", "mlb rain-out")
    c = one(cs, D(2026, 10, 3))
    if c: check(c["phase"] == "playoffs" and c["round"] == "American League Division Series" and c["home"] == "Tampa Bay Rays" and c["score"]["New York Yankees"] == 0, "mlb postseason row %r" % c)
    # MLB club article where the result sits in the score cell: 'W 8-2'
    cs, bad = P.parse_mlb(fx("mlb_dodgers.wikitext"), 2026, "Los Angeles Dodgers", MLB, "2026 Los Angeles Dodgers season")
    c = one(cs, D(2026, 3, 26))
    if c: check(c["score"] == {"Los Angeles Dodgers": 8, "Arizona Diamondbacks": 2}, "mlb W 8-2 cell %r" % c)
    # MLB postseason page: 'Away - 0, Home - 1' final and 'Away at Home' scheduled
    cs, bad = P.parse_mlb_postseason(fx("mlb_postseason.wikitext"), 2026, MLB, "2026 Major League Baseball postseason")
    check(not bad, "mlb postseason unreadable: %r" % bad)
    c = one(cs, D(2026, 10, 3), lambda c: c["status"] == "final")
    if c: check(c["home"] == "Tampa Bay Rays" and c["score"] == {"New York Yankees": 0, "Tampa Bay Rays": 1} and c["round"] == "American League Division Series", "mlb postseason page %r" % c)
    c = one(cs, D(2026, 10, 7))
    if c: check(c["home"] == "New York Yankees" and c["score"]["Tampa Bay Rays"] == 4, "mlb postseason page game 3")
    check(any(c["status"] == "scheduled" for c in cs), "mlb postseason page: a scheduled game")
    # SPX-761: a row whose opponent is not decided yet ('Guardians/Rays') is no game. The 2026-10-18 revision of the Brewers' article had seven World
    # Series rows like that; the job made seven games against the Guardians, who did not reach the World Series.
    cs, bad = P.parse_mlb(fx("mlb_undecided.wikitext"), 2026, "Milwaukee Brewers", MLB, "2026 Milwaukee Brewers season")
    check(not bad, "mlb undecided fixture unreadable: %r" % bad)
    check(len(cs) == 4 and all(set(c["teams"]) == {"Milwaukee Brewers", "Los Angeles Dodgers"} for c in cs),
          "mlb: the seven World Series rows against 'Guardians/Rays' make no claim, the four NLCS games do (%d claims)" % len(cs))
    top = fx("mlb_undecided.wikitext").split("{{Game log section start|hide=n")[0]
    ws = top + ("{{Game log section start|hide=n|style=x|title=World Series: 1-0|#|Date|Opponent|Score|Win|Loss|Save|Attendance|Record}}\n"
                "|- style=\"background:#bfb;\"\n| 1 || October 23 || [[2026 Tampa Bay Rays season|Rays]] || 3-2 || a || b || c || 43,250 || 1-0\n"
                "|- style=\"background:#;\"\n| 2 || October 24 || Guardians/Rays || - || (-) || (-) || - || - || -\n"
                "|- style=\"background:#;\"\n| 3 || October 26 || @ Guardians or Rays || - || (-) || (-) || - || - || -\n"
                "|- style=\"background:#;\"\n| 4 || October 27 || @ [[2026 Tampa Bay Rays season|Rays]] || - || (-) || (-) || - || - || -\n"
                "{{Game log section end}}\n")
    cs, bad = P.parse_mlb(ws, 2026, "Milwaukee Brewers", MLB, "2026 Milwaukee Brewers season")
    world = [c for c in cs if c["date"] >= D(2026, 10, 23)]
    check(sorted(c["date"] for c in world) == [D(2026, 10, 23), D(2026, 10, 27)] and all(set(c["teams"]) == {"Milwaukee Brewers", "Tampa Bay Rays"} for c in world),
          "mlb: once the opponent is a single club the row is a game; two clubs in a cell, linked or plain, are not (%r)" % [(c["date"], c["teams"]) for c in world])
    check(P.undecided("[[2026 Buffalo Bills season|Bills]]/[[2026 Houston Texans season|Texans]]", NFL) and P.undecided("Bills/Texans", NFL)
          and not P.undecided("[[2026 Buffalo Bills season|Bills]]", NFL) and not P.undecided("at Houston Texans", NFL) and not P.undecided("TBD", NFL),
          "undecided(): two clubs in one cell, whatever the markup; one club or none is not")
    # SPX-761 follow-up: '6†' / '7†' is Wikipedia's "if necessary": a row with no result makes no game until a result is listed
    ifn = top + ("{{Game log section start|hide=n|style=x|title=World Series|#|Date|Opponent|Score|Win|Loss|Save|Attendance|Record}}\n"
                 "|- style=\"background:#;\"\n| 5 || October 28 || @ [[2026 Tampa Bay Rays season|Rays]] || - || (-) || (-) || - || - || -\n"
                 "|- style=\"background:#;\"\n| 6\u2020 || October 30 || [[2026 Tampa Bay Rays season|Rays]] || - || (-) || (-) || - || - || -\n"
                 "|- style=\"background:#;\"\n| 7\u2020 || October 31 || [[2026 Tampa Bay Rays season|Rays]] || - || (-) || (-) || - || - || -\n"
                 "|- style=\"background:#bfb;\"\n| 8\u2020 || November 1 || [[2026 Tampa Bay Rays season|Rays]] || 4-1 || a || b || c || 1 || 4-4\n"
                 "{{Game log section end}}\n")
    cs, bad = P.parse_mlb(ifn, 2026, "Milwaukee Brewers", MLB, "2026 Milwaukee Brewers season")
    world = sorted((c["date"], c["status"]) for c in cs if c["date"] >= D(2026, 10, 28))
    check(world == [(D(2026, 10, 28), "scheduled"), (D(2026, 11, 1), "final")], "mlb: '6†' and '7†' rows with no result make no game, game 5 does, a played '8†' row is a final (%r)" % world)
    # a series won is over: the unplayed games of a decided series are not games (the 2026 World Series, Brewers 4-1 over the Rays)
    def cl(day, pair, winner=None, rnd=None, source="wp:x"):
        a, b = pair
        sc = None if winner is None else {winner: 5, (b if winner == a else a): 2}
        return P.claim(source, pair, sc, a, D(2026, 10, day), "scheduled" if winner is None else "final", "playoffs", rnd)
    ws = ("Tampa Bay Rays", "Milwaukee Brewers")
    wsc = [cl(23, ws, ws[1], "World Series"), cl(24, ws, ws[1], "World Series"), cl(26, ws, ws[1], "World Series"), cl(27, ws, ws[0]), cl(28, ws, ws[1], "World Series"),
           cl(30, ws, source="balldontlie"), cl(31, ws, source="balldontlie")]
    gs = G.build_games(wsc, "mlb", 2026)
    check(len(gs) == 5 and all(g["status"] == "final" for g in gs) and len(G.LAST_DROPPED) == 2 and sorted(d[1] for d in G.LAST_DROPPED) == [D(2026, 10, 30), D(2026, 10, 31)],
          "games: World Series games 6 and 7 are left out once the Brewers have 4 wins (%d games, dropped %r)" % (len(gs), G.LAST_DROPPED))
    gs = G.build_games(wsc[:4] + wsc[5:], "mlb", 2026)     # 3 wins to 1: not decided, the scheduled games stay
    check(len(gs) == 6 and not G.LAST_DROPPED, "games: a series at 3-1 keeps its scheduled games (%d)" % len(gs))
    ds = ("New York Yankees", "Tampa Bay Rays")
    dsc = [cl(3, ds, ds[0], "American League Division Series"), cl(4, ds, ds[0], "American League Division Series"), cl(6, ds, ds[0], "American League Division Series"), cl(7, ds), cl(8, ds)]
    gs = G.build_games(dsc, "mlb", 2026)
    check(len(gs) == 3 and len(G.LAST_DROPPED) == 2, "games: a best-of-5 round is decided at 3 wins (the round name says so) (%d)" % len(gs))
    gs = G.build_games([dict(c, round=None) for c in dsc], "mlb", 2026)
    check(len(gs) == 5 and not G.LAST_DROPPED, "games: with no round name the format is not known and nothing is dropped below 4 wins (%d)" % len(gs))
    nfl = [P.claim("wp:x", ("Buffalo Bills", "Houston Texans"), {"Buffalo Bills": 20, "Houston Texans": 10}, "Buffalo Bills", D(2027, 1, d), "final", "playoffs") for d in (10, 17, 24, 31)]
    nfl.append(P.claim("wp:x", ("Buffalo Bills", "Houston Texans"), None, "Buffalo Bills", D(2027, 2, 7), "scheduled", "playoffs"))
    check(len(G.build_games(nfl, "nfl", 2026)) == 5 and not G.LAST_DROPPED, "games: single-game leagues have no series to decide")
    # the postseason page writes the first club's dash only sometimes ('Tampa Bay Rays 2, Milwaukee Brewers - 3'; 'Cleveland Guardians - 1 Tampa Bay Rays - 3')
    pp = ("==2026 World Series==\n===(AL1) Tampa Bay Rays vs. (NL1) Milwaukee Brewers===\n{{MLB Playoff Summary\n| winner = Milwaukee\n| score = 2-1\n"
          "| date1 = October 23\n| score1 = Tampa Bay Rays 2, \'\'\'Milwaukee Brewers\'\'\' \u2013 3\n"
          "| date2 = October 24\n| score2 = Cleveland Guardians \u2013 1 \'\'\'Tampa Bay Rays\'\'\' \u2013 3\n"
          "| date3 = October 26\n| score3 = Tampa Bay Rays at Milwaukee Brewers\n}}\n")
    cs, bad = P.parse_mlb_postseason(pp, 2026, MLB, "2026 Major League Baseball postseason")
    check(not bad and len(cs) == 3, "mlb postseason page: all three score layouts are read (%r)" % bad)
    c = one(cs, D(2026, 10, 23))
    if c: check(c["home"] == "Milwaukee Brewers" and c["score"] == {"Tampa Bay Rays": 2, "Milwaukee Brewers": 3}, "mlb postseason page: first club without a dash %r" % c)
    c = one(cs, D(2026, 10, 24))
    if c: check(c["home"] == "Tampa Bay Rays" and c["score"] == {"Cleveland Guardians": 1, "Tampa Bay Rays": 3}, "mlb postseason page: no comma between the clubs %r" % c)
    # NFL
    cs, bad = P.parse_nfl(fx("nfl_bills.wikitext"), 2026, "Buffalo Bills", NFL, "2026 Buffalo Bills season")
    check(not bad, "nfl unreadable rows: %r" % bad)
    c = one(cs, D(2026, 9, 13))
    if c: check(c["phase"] == "regular" and c["home"] == "Houston Texans" and c["score"] == {"Buffalo Bills": 36, "Houston Texans": 31}, "nfl week 1 %r" % c)
    c = one(cs, D(2026, 10, 4))
    if c: check(c["home"] == "Buffalo Bills" and c["score"] == {"Buffalo Bills": 26, "New England Patriots": 29}, "nfl week 4 loss %r" % c)
    check(one(cs, D(2026, 8, 15)) is None or one(cs, D(2026, 8, 15))["phase"] == "preseason", "nfl preseason table")
    check(any(c["status"] == "scheduled" for c in cs), "nfl scheduled row")
    # CFL (scripts/wikipedia/parse.py) and NBA (scripts/nba/parse.py): the old readers, wrapped
    cs, bad = P.parse_cfl(fx("cfl_argonauts.wikitext"), 2026, "Toronto Argonauts", CFL, "2026 Toronto Argonauts season")
    c = one(cs, D(2026, 6, 12))
    if c: check(c["home"] == "Montreal Alouettes" and c["score"] == {"Toronto Argonauts": 30, "Montreal Alouettes": 37}, "cfl loss at Montreal %r" % c)
    c = one(cs, D(2026, 6, 20))
    if c: check(c["home"] == "Ottawa Redblacks" and c["score"]["Toronto Argonauts"] == 44, "cfl win at Ottawa")
    check(any(c["status"] == "scheduled" for c in cs), "cfl scheduled row")
    cs, bad = P.parse_nba(fx("nba_celtics.wikitext"), 2026, "Boston Celtics", NBA, "2026–27 Boston Celtics season")
    check(not [c for c in cs if c["phase"] != "preseason"], "nba: preseason games must not appear as regular season")
    log = "{{NBA game log start|Boston Celtics|end_year=2027}}\n|- {{Game-won}}\n| 2\n| November 6\n| @ %s\n| {{NBA game|id=1|pf=119|pa=80}}\n{{NBA game log end}}\n"
    cs, bad = P.parse_nba("== Game log ==\n=== Regular season ===\n" + log % "[[2026–27 Charlotte Hornets season|Charlotte]]" + "== NBA Cup ==\n=== Game log ===\n" + log % "Charlotte", 2026, "Boston Celtics",
                          roster("nba", [("Boston Celtics", "Boston", "Celtics", "BOS"), ("Charlotte Hornets", "Charlotte", "Hornets", "CHA")]), "2026–27 Boston Celtics season")
    check(len(cs) == 1, "nba: a game repeated in the NBA Cup log is one claim, found %d" % len(cs))


def mk(page, home, away, hs, as_, date, **kw):
    return P.claim(page, (home, away), {home: hs, away: as_}, home, date, "final", "regular", **kw)


def test_pairing():
    d = D(2026, 10, 10)
    a, b = mk("A page", "X", "Y", 3, 2, d), mk("B page", "X", "Y", 3, 2, d)
    g = G.build_games([a, b], "nhl", 2026)
    check(len(g) == 1 and g[0]["confidence"] == "confirmed" and g[0]["score"] == {"X": 3, "Y": 2}, "two sources agree -> confirmed")
    g = G.build_games([a], "nhl", 2026)
    check(g[0]["confidence"] == "single", "one source -> single")
    c = mk("C page", "X", "Y", 2, 3, d)                      # disagrees; the home club's own article wins the tie-break
    g = G.build_games([a, c], "nhl", 2026)
    check(g[0]["confidence"] == "disputed" and g[0]["alternatives"], "different scores -> disputed")
    nv = dict(mk("nflverse", "X", "Y", 3, 2, d), source="nflverse")      # a third source agrees with one page: resolved, not disputed
    g = G.build_games([a, c, nv], "nfl", 2026)
    check(g[0]["confidence"] == "resolved" and g[0]["score"] == {"X": 3, "Y": 2} and g[0]["alternatives"], "nflverse + one page outvote the other page")
    nv2 = dict(mk("nflverse", "X", "Y", 1, 0, d), source="nflverse")      # nflverse agrees with neither page: still disputed
    g = G.build_games([a, c, nv2], "nfl", 2026)
    check(g[0]["confidence"] == "disputed", "nflverse agreeing with no page leaves it disputed")
    bad = dict(mk("X page", "X", "Y", 2, 3, d), inconsistent="colour")   # a row that contradicts itself ranks last
    g = G.build_games([bad, mk("Y page", "X", "Y", 3, 2, d)], "nhl", 2026)
    check(g[0]["score"] == {"X": 3, "Y": 2}, "inconsistent row loses the dispute")
    dh = [mk("A page", "X", "Y", 1, 0, d, dh=1), mk("A page", "X", "Y", 5, 4, d, dh=2), mk("B page", "X", "Y", 5, 4, d, dh=2), mk("B page", "X", "Y", 1, 0, d, dh=1)]
    g = G.build_games(dh, "mlb", 2026)
    check(len(g) == 2 and all(x["confidence"] == "confirmed" for x in g), "doubleheader pairs game 1 with game 1")
    # a rain-out on the 26th and its make-up on the 27th are two games, whichever source is read first (a source named 'a...' sorts before 'A page')
    d26, d27 = D(2026, 9, 26), D(2026, 9, 27)
    rain = P.claim("B page", ("X", "Y"), None, "X", d26, "postponed", "regular")
    fin_b, fin_c = mk("B page", "X", "Y", 2, 6, d27), dict(mk("a source", "X", "Y", 2, 6, d27), source="a source")
    g = G.build_games([rain, fin_b, fin_c], "mlb", 2026)
    check(len(g) == 2 and [x["status"] for x in g] == ["postponed", "final"] and g[1]["confidence"] == "confirmed", "a postponed row of one source does not take another source's make-up game")
    # two games on one day with no doubleheader numbers: the score decides who pairs with whom, not the order the sources are read
    two = [dict(mk("a source", "X", "Y", 5, 4, d), source="a source"), mk("B page", "X", "Y", 1, 0, d), mk("B page", "X", "Y", 5, 4, d),
           dict(mk("a source", "X", "Y", 1, 0, d), source="a source")]
    g = G.build_games(two, "mlb", 2026)
    check(len(g) == 2 and all(x["confidence"] == "confirmed" for x in g), "two unnumbered games of one day pair by score")
    # one game dated a day apart by two sources is one game; a different score still makes it a disputed one
    g = G.build_games([mk("A page", "X", "Y", 3, 2, d), mk("B page", "X", "Y", 3, 2, D(2026, 10, 11))], "nhl", 2026)
    check(len(g) == 1 and g[0]["confidence"] == "confirmed" and any("date differs" in n for n in g[0]["notes"]), "a game dated a day apart is still one game")
    g = G.build_games([mk("A page", "X", "Y", 3, 2, d), mk("B page", "X", "Y", 2, 3, D(2026, 10, 11))], "nhl", 2026)
    check(len(g) == 1 and g[0]["confidence"] == "disputed", "a game dated a day apart with another score is a disputed game")
    sched = P.claim("A page", ("X", "Y"), None, "X", d, "scheduled", "regular")
    g = G.build_games([sched, b], "nhl", 2026)
    check(len(g) == 1 and g[0]["status"] == "final" and g[0]["notes"], "a stale scheduled row does not undo a final")
    check(g[0]["source_key"].startswith("wpdaily:nhl:2026:regular:2026-10-10:X:Y:"), "source_key")


def test_doubleheader():
    import compare as C
    cs, bad = P.parse_mlb(fx("mlb_doubleheader.wikitext"), 2026, "Kansas City Royals", MLB, "2026 Kansas City Royals season")
    d1, d2 = [c for c in cs if c["date"] == D(2026, 4, 4)]
    check(not bad and d1["dh"] == 1 and d2["dh"] == 2, "doubleheader fixture: two games on April 4, numbered 1 and 2")
    check(d1["score"] == {"Kansas City Royals": 2, "Milwaukee Brewers": 5} and d2["score"] == {"Kansas City Royals": 8, "Milwaukee Brewers": 2}, "doubleheader fixture: game 1 lost 2-5, game 2 won 8-2")
    other = [dict(c, page="2026 Milwaukee Brewers season", source="wp:2026 Milwaukee Brewers season") for c in (d1, d2)]
    gs = G.build_games(cs + other, "mlb", 2026)
    g4 = [g for g in gs if g["date"] == D(2026, 4, 4)]
    check(len(g4) == 2 and [g["source_key"][-1] for g in g4] == ["0", "1"] and all(g["confidence"] == "confirmed" for g in g4), "doubleheader: two games, keys end :0 and :1")
    names = {c["name"]: c["fid"] for c in MLB.clubs}
    kc, mil = names["Kansas City Royals"], names["Milwaukee Brewers"]
    mk_ds1 = lambda gid, key, hs, as_: dict(id=gid, phase="regular", date=D(2026, 4, 4), status="final", hf=kc, af=mil, hs=hs, as_=as_, ot=False, so=False, key=key, src="wikipedia_daily", used=False)
    # DS1 lists the second game first, as a database may
    ds1 = [mk_ds1(2, g4[1]["source_key"], 8, 2), mk_ds1(1, g4[0]["source_key"], 2, 5)]
    pairs, left = C.match(g4, ds1, MLB)
    kinds = [C.classify(g, d, MLB)[0] for g, d in pairs]
    check(kinds == ["same", "same"] and not left, "doubleheader: each game matches its own DS1 row, no swapped scores (%r)" % kinds)
    check([d["id"] for g, d in pairs] == [1, 2], "doubleheader: game 1 -> DS1 row 1, game 2 -> DS1 row 2")


def test_stage2():
    import apply as A
    check(NHL.resolve("Colombus") and NHL.resolve("Colombus")["name"] == "Columbus Blue Jackets", "known typo Colombus resolves to Columbus")
    d = D(2026, 10, 10)
    a, c = mk("A page", "X", "Y", 3, 2, d), mk("C page", "X", "Y", 2, 3, d)
    nv = dict(mk("nflverse", "X", "Y", 3, 2, d), source="nflverse")
    g = G.build_games([a, c, nv], "nfl", 2026)[0]
    r = A.staging_row(g)
    check(r["confidence"] == "resolved" and r["home_name"] == "X" and r["away_name"] == "Y" and (r["home_score"], r["away_score"]) == (3, 2), "staging row keeps home, away and the score")
    check(len(r["dissent"]) == 2 and any(x.startswith("A page + nflverse say ") for x in r["dissent"]) and any(x.startswith("C page says ") for x in r["dissent"]), "every source's statement is kept for a resolved game")
    neutral = P.claim("N page", ("X", "Y"), {"X": 1, "Y": 0}, None, d, "final", "playoffs", neutral=True)
    r = A.staging_row(G.build_games([neutral], "nfl", 2026)[0])
    check(r["home_known"] is False and r["neutral"] and r["home_score"] is not None, "no known home: sides kept, neutral")
    check(A.jlit({"a": "$j$"}).startswith("$jx$"), "a dollar-quoted literal never contains its own tag")
    check(A.strip_txn(A.BUILD).count("\nbegin;") == 0 and "commit;" not in "\n".join(l for l in A.strip_txn(A.BUILD).split("\n") if l.strip() == "commit;"), "build step runs inside the caller's transaction")


def test_observation():
    import apply as A
    xy = roster("nfl", [("X", "X", "X", "XX"), ("Y", "Y", "Y", "YY")])
    d = D(2026, 10, 10)
    a, c = mk("A page", "X", "Y", 3, 2, d), mk("C page", "X", "Y", 2, 3, d)
    a["revid"], c["revid"] = 11, 22
    nv = dict(mk("nflverse", "X", "Y", 3, 2, d), source="nflverse", page="nflverse", revid="abc")
    o = A.observation(G.build_games([a, c, nv], "nfl", 2026)[0], xy)
    check(o["home_key"] == "spx_database:1" and o["away_key"] == "spx_database:2" and o["game_no"] == 0, "observation carries franchise keys, not database ids")
    check(o["status"] == "final" and (o["home_score"], o["away_score"]) == (3, 2) and o["verdict"] == "resolved" and o["source"] == "nflverse" and o["ref"] == "nflverse@abc", "resolved final: best source, its reference")
    check(sorted(o["agree"]) == ["A page@11", "nflverse@abc"] and len(o["conflict"]) == 1 and o["conflict"][0]["ref"] == "C page@22"
          and (o["conflict"][0]["home_score"], o["conflict"][0]["away_score"]) == (2, 3) and o["dissent"], "evidence: who agrees, who conflicts, in the game's orientation")
    s = A.observation(G.build_games([P.claim("A page", ("X", "Y"), None, "X", d, "scheduled", "regular")], "nfl", 2026)[0], xy)
    check(s["status"] == "scheduled" and s["verdict"] == "none" and s["home_score"] is None and s["conflict"] == [] and s["starts_at"] is None, "a scheduled game has no verdict, no score and no invented time")
    json_ok = A.jlit([o, s]).startswith("$j$")
    check(json_ok, "observations go to SQL as one dollar-quoted jsonb literal")
    dh = [mk("A page", "X", "Y", 1, 0, d, dh=1), mk("A page", "X", "Y", 5, 4, d, dh=2), mk("B page", "X", "Y", 5, 4, d, dh=2), mk("B page", "X", "Y", 1, 0, d, dh=1)]
    nums = sorted(A.observation(g, xy)["game_no"] for g in G.build_games(dh, "mlb", 2026))
    check(nums == [0, 1], "a doubleheader's second game is game_no 1")


def test_balldontlie():
    import json, tempfile, apply as A, balldontlie as B
    ids = sorted(B.TEAMS)
    check(ids == list(range(1, 31)), "balldontlie table: the 30 NBA team ids, 1 to 30")
    check(len({a for a, _ in B.TEAMS.values()}) == 30 and len({n for _, n in B.TEAMS.values()}) == 30, "balldontlie table: abbreviations and names are all different")
    full = roster("nba", [(n, n.rsplit(" ", 1)[0], n.rsplit(" ", 1)[1], a) for a, n in B.TEAMS.values()])
    check(all(full.by_name.get(T.norm(n)) for _, n in B.TEAMS.values()), "balldontlie table: every name is a club of a roster built from it")
    d = json.loads(fx("balldontlie_games.json"))
    cs, bad = B.claims_from(d["data"], full, 2026)
    check(not bad and len(cs) == 8, "balldontlie fixture: 8 NBA games read, the game against a foreign club skipped (%d, %r)" % (len(cs), bad))
    by = {c["src"]: c for c in cs}
    c = by["21717855"]
    check(c["status"] == "scheduled" and c["score"] is None and c["home"] == "Detroit Pistons" and set(c["teams"]) == {"Detroit Pistons", "Boston Celtics"} and c["date"] == D(2026, 10, 20) and c["start"] == "2026-10-20T19:00:00Z", "balldontlie: a scheduled game keeps its datetime, not the date")
    c = by["900001"]
    check(c["status"] == "final" and c["score"] == {"Miami Heat": 112, "Minnesota Timberwolves": 104} and c["ot"] is False, "balldontlie: a final, scores by team")
    c = by["900002"]
    check(c["ot"] is True and c["ot_n"] == 1 and c["score"]["Los Angeles Lakers"] == 121, "balldontlie: period 5 is one overtime")
    check(by["900003"]["status"] == "scheduled" and by["900003"]["score"] is None, "balldontlie: a game being played has no result yet")
    check(by["900004"]["phase"] == "playoffs" and by["900004"]["status"] == "final", "balldontlie: a postseason game is a playoff game")
    check(by["900005"]["status"] == "postponed", "balldontlie: postponed")
    check(all(c["source"] == "balldontlie" and c["page"] == "balldontlie" for c in cs), "balldontlie: claims carry the source name")
    # cross-check: balldontlie + one Wikipedia page agreeing = confirmed; alone = single; disagreeing = disputed (a page outranks nothing, balldontlie ranks first)
    fin = by["900001"]
    wp = mk("2026–27 Miami Heat season", "Miami Heat", "Minnesota Timberwolves", 112, 104, D(2026, 10, 22))
    g = G.build_games([fin, wp], "nba", 2026)
    check(len(g) == 1 and g[0]["confidence"] == "confirmed", "balldontlie + a Wikipedia page agreeing -> confirmed")
    g = G.build_games([fin], "nba", 2026)
    check(g[0]["confidence"] == "single" and g[0]["status"] == "final", "balldontlie alone -> single final")
    # an observation names balldontlie as the source and carries its reference
    bd = dict(fin, revid="abc")
    o = A.observation(G.build_games([bd], "nba", 2026)[0], full)
    check(o["source"] == "balldontlie" and o["ref"] == "balldontlie@abc" and o["verdict"] == "single", "observation: source balldontlie, reference balldontlie@<sha>")
    sch = A.observation(G.build_games([by["21717855"]], "nba", 2026)[0], full)
    check(sch["source"] == "balldontlie" and sch["status"] == "scheduled" and sch["verdict"] == "none" and sch["starts_at"] == "2026-10-20T19:00:00Z", "observation: a scheduled game keeps the start balldontlie recorded")
    # fetching: throttled, whole season first, then the window; games merge by id; the archived bytes are stable
    pages = [dict(data=d["data"][:5], meta=dict(next_cursor=5, per_page=5)), dict(data=d["data"][5:], meta=dict(next_cursor=None, per_page=5))]
    calls, slept = [], []
    def fake_get(path, params, key):
        calls.append((path, dict(params))); return pages[1 if "cursor" in params else 0]
    with tempfile.TemporaryDirectory() as raw:
        st = {}
        n = B.fetch(2026, D(2026, 10, 15), raw, st, "k", today=D(2026, 10, 12), sleep=slept.append, get=fake_get)
        check(n == 2 and slept == [] and "start_date" not in calls[0][1] and calls[1][1].get("cursor") == 5, "fetch: whole season, two pages (the 13 s pause is the shared limiter's, tested in limiter_test.py)")
        check(len(B.load_cache(raw, 2026)["games"]) == len(d["data"]) and st["balldontlie"]["full_at"] == "2026-10-12", "fetch: games cached by id, whole read recorded")
        sub1 = B.subset(raw, 2026)
        calls.clear(); slept.clear()
        n = B.fetch(2026, D(2026, 10, 15), raw, st, "k", today=D(2026, 10, 14), sleep=slept.append, get=fake_get)
        check(calls[0][1].get("start_date") == "2026-10-15" and calls[0][1].get("end_date") == "2026-10-15", "fetch: two days later only the window up to tomorrow is read")
        sub2 = B.subset(raw, 2026)
        check(sub1[1] == sub2[1] and sub1[0].endswith(b"\n"), "the archived bytes are identical when no game changed")
        calls.clear()
        B.fetch(2026, D(2026, 10, 15), raw, st, "k", today=D(2026, 10, 19), sleep=slept.append, get=fake_get)
        check("start_date" not in calls[0][1], "fetch: a week after the last whole read, the whole season again")
        cs2, bad2, n2 = B.claims(2026, full, D(2026, 10, 15), True, raw, {})
        check(n2 == 0 and len(cs2) == 8 and all(c["revid"] == sub1[1] for c in cs2), "offline: claims from the cache, no request, revision = the file's sha256")
        files = [dict(source="balldontlie", league="nba", season=2026, title=B.TITLE, ext="json", data=sub1[0], sha256=sub1[1], day="2026-10-12", fetched_at="2026-10-12T14:00:00Z", claims=cs2)]
        arch, pg, cl = A.plan_load([], set(), {}, raw, None, files)
        check(len(arch) == 1 and arch[0]["name"] == "balldontlie/2026-10-12/games-2026.%s.json" % sub1[1][:12] and pg[0]["source"] == "balldontlie" and pg[0]["kind"] == "file", "plan_load: the file is archived as balldontlie/<day>/games-<season>.<sha12>.json")
        arch, pg, cl = A.plan_load([], {("balldontlie", B.TITLE, sub1[1])}, {}, raw, None, files)
        check(not arch and not pg, "plan_load: content DS1 already holds is not archived again")
    # no key: nothing is requested
    k = os.environ.pop("BALLDONTLIE_API_KEY", None)
    try:
        if sys.platform != "darwin": check(B.claims(2026, full, D(2026, 10, 15), False, "/nonexistent", {}) == (None, [], 0), "no key -> skipped, no request")
    finally:
        if k: os.environ["BALLDONTLIE_API_KEY"] = k


def test_bdlsports():
    import json, tempfile, apply as A, balldontlie as B, bdlsports as S
    # the fixed tables against the saved /teams responses
    for lg, table, name_of in (("mlb", S.MLB_TEAMS, lambda t: t["display_name"]), ("nfl", S.NFL_TEAMS, lambda t: t["full_name"])):
        teams = json.loads(fx("balldontlie_%s_teams.json" % lg))["data"]
        check(len(teams) == len(table) == (30 if lg == "mlb" else 32), "%s table: %d clubs" % (lg, len(table)))
        want = {t["id"]: (t["abbreviation"], {20: "Sacramento Athletics"}.get(t["id"], name_of(t)) if lg == "mlb" else name_of(t)) for t in teams}
        check(want == table, "%s table: every id, abbreviation and name equals the saved /teams response (the Athletics are DS1's Sacramento Athletics)" % lg)
        check(len({a for a, _ in table.values()}) == len(table) and len({n for _, n in table.values()}) == len(table), "%s table: abbreviations and names are all different" % lg)
    rosters = {lg: roster(lg, [(n, n, n, a) for a, n in S.SPORTS[lg]["teams"].values()]) for lg in ("mlb", "nfl")}
    # MLB
    d = json.loads(fx("balldontlie_mlb_games.json"))["data"]
    cs, bad = S.claims_from("mlb", d, rosters["mlb"], 2026)
    by = {c["src"]: c for c in cs}
    check(len(cs) == 10 and len(bad) == 2, "mlb fixture: 10 games read; a team outside the table and an abandoned game unreadable; spring training and another season skipped (%d, %r)" % (len(cs), bad))
    real = [c for c in cs if int(c["src"]) >= 1000000]
    check(len(real) == 3 and all(c["status"] == "final" and c["phase"] == "playoffs" for c in real), "mlb: the three real postseason finals are playoff finals")
    c = real[0]
    check(c["date"] == D(2026, 10, 10) and sum(c["score"].values()) > 0 and c["home"] in c["score"], "mlb: the club's local date is the UTC start minus 9 hours (00:00Z on the 11th is the 10th)")
    check(by["900001"]["status"] == "scheduled" and by["900001"]["score"] is None and by["900001"]["date"] == D(2026, 10, 20), "mlb: a scheduled game")
    check(by["900002"]["status"] == "postponed" and by["900002"]["score"] is None, "mlb: postponed")
    check(by["900003"]["ot"] is True and by["900003"]["ot_n"] == 2 and by["900003"]["phase"] == "playoffs", "mlb: 11 innings is two extra innings")
    check(by["900004"]["ot"] is False and by["900004"]["ot_n"] is None and by["900004"]["phase"] == "regular", "mlb: nine innings, regular season")
    check(by["900008"]["status"] == "scheduled" and by["900008"]["score"] is None, "mlb: a game being played has no result yet")
    check(by["900005"]["dh"] == 1 and by["900006"]["dh"] == 2 and by["900004"]["dh"] is None, "mlb: two games of a pair on one day are a doubleheader, the earlier start first")
    check(all(c["source"] == "balldontlie" and c["page"] == "balldontlie" for c in cs), "mlb: claims carry the source name")
    g5, g6 = by["900005"], by["900006"]
    wp = [dict(g5, page="2026 X season", source="wp:2026 X season", dh=1), dict(g6, page="2026 X season", source="wp:2026 X season", dh=2)]
    gs = G.build_games([g5, g6] + wp, "mlb", 2026)
    check(len(gs) == 2 and all(g["confidence"] == "confirmed" for g in gs), "mlb: balldontlie + a club article agreeing -> confirmed, both games of a doubleheader")
    # NFL
    d = json.loads(fx("balldontlie_nfl_games.json"))["data"]
    cs, bad = S.claims_from("nfl", d, rosters["nfl"], 2026)
    by = {c["src"]: c for c in cs}
    check(len(cs) == 7 and len(bad) == 1, "nfl fixture: 7 games read, one with a team outside the table unreadable, other seasons skipped (%d, %r)" % (len(cs), bad))
    ot = by["1392219"]
    check(ot["status"] == "final" and ot["ot"] is True and len(ot["score"]) == 2, "nfl: Final/OT is an overtime final")
    check(by["1392216"]["ot"] is False and by["1392216"]["date"] == D(2026, 9, 9) and by["1392216"]["phase"] == "regular", "nfl: regulation final; the local date of a 00:20Z start is the day before")
    check(by["1392295"]["status"] == "scheduled" and by["1392295"]["score"] is None and by["1392295"]["date"] == D(2026, 10, 15) and by["1392295"]["start"] == "2026-10-16T00:15:00Z", "nfl: a scheduled game keeps its UTC start")
    check(by["900001"]["status"] == "postponed" and by["900002"]["status"] == "scheduled" and by["900002"]["score"] is None, "nfl: postponed; a game being played has no result yet")
    tbd = dict(d[4], id=900005, date="2027-01-10T05:00:00.000Z", status="TBD")
    c = S.claims_from("nfl", [tbd], rosters["nfl"], 2026)[0][0]
    check(c["status"] == "scheduled" and c["date"] == D(2027, 1, 10) and "start" not in c, "nfl: a game with no time yet (05:00Z, TBD) keeps its day and no clock")
    mix = dict(d[4], id=900006, home_team=dict(d[4]["home_team"], id=-1))
    check(S.claims_from("nfl", [mix], rosters["nfl"], 2026) == ([], []), "a game with a club that is not one (id -1: the All-Star Game, an undecided pairing) is skipped without a word")
    cs25, bad25 = S.claims_from("nfl", d, rosters["nfl"], 2025)
    check(len(cs25) == 2 and not bad25 and {c["src"]: c for c in cs25}["1286916"]["phase"] == "playoffs" and {c["src"]: c for c in cs25}["1286916"]["ot"] is True, "nfl: the 2025 playoff overtime game, read for 2025 only")
    # the cross-check, NFL: balldontlie + nflverse + a club article
    fin = by["1392216"]
    h, a = fin["home"], next(t for t in fin["teams"] if t != fin["home"])
    nv = dict(mk("nflverse", h, a, fin["score"][h], fin["score"][a], fin["date"]), source="nflverse", page="nflverse")
    wp1 = mk("2026 %s season" % h, h, a, fin["score"][h], fin["score"][a], fin["date"])
    wp2 = mk("2026 %s season" % a, h, a, fin["score"][a], fin["score"][h], fin["date"])
    check(G.build_games([fin, nv], "nfl", 2026)[0]["confidence"] == "confirmed", "nfl: balldontlie + nflverse agreeing -> confirmed")
    check(G.build_games([fin, wp1], "nfl", 2026)[0]["confidence"] == "confirmed", "nfl: balldontlie + one club article agreeing -> confirmed")
    check(G.build_games([fin, wp2], "nfl", 2026)[0]["confidence"] == "disputed", "nfl: balldontlie against one club article -> disputed, held")
    check(G.build_games([fin, nv, wp2], "nfl", 2026)[0]["confidence"] == "disputed", "nfl: balldontlie + nflverse against the only club article -> disputed, held (no club article agrees)")
    check(G.build_games([fin, nv, wp1, wp2], "nfl", 2026)[0]["confidence"] == "resolved", "nfl: balldontlie + nflverse + one club article against the other -> resolved")
    check(G.build_games([fin], "nfl", 2026)[0]["confidence"] == "single", "nfl: balldontlie alone -> single")
    # fetching: the whole season (MLB: regular season, then postseason), then the days from `since` to tomorrow in one request
    mlb = json.loads(fx("balldontlie_mlb_games.json"))["data"]
    calls = []
    def fake_get(path, params, key, base=None):
        calls.append((base, path, dict(params)))
        pages = {"regular": [mlb[:5], mlb[5:9]], "postseason": [mlb[9:]]}.get(params.get("season_type"), [mlb])
        i = 1 if "cursor" in params else 0
        return dict(data=pages[i] if i < len(pages) else [], meta=dict(per_page=100, **({"next_cursor": 5} if len(pages) > 1 and i == 0 else {})))
    with tempfile.TemporaryDirectory() as raw:
        st = {}
        n = S.fetch("mlb", 2026, D(2026, 10, 6), raw, st, "k", today=D(2026, 10, 13), get=fake_get)
        check(n == 3 and calls[0][0].endswith("/mlb/v1") and calls[0][2].get("season_type") == "regular" and calls[2][2].get("season_type") == "postseason"
              and all("dates[]" not in c[2] for c in calls), "mlb fetch: whole season = regular season (two pages) then postseason")
        check(len(S.load_cache(raw, "mlb", 2026)["games"]) == len([g for g in mlb if g.get("season_type") != "spring_training"]) and st["balldontlie_mlb"]["full_at"] == "2026-10-13", "mlb fetch: games cached by id, spring training not kept, whole read recorded")
        sub1 = S.subset(raw, "mlb", 2026)
        calls.clear()
        n = S.fetch("mlb", 2026, D(2026, 10, 10), raw, st, "k", today=D(2026, 10, 14), get=fake_get)
        check(n == 1 and calls[0][2]["dates[]"] == ["2026-10-10", "2026-10-11", "2026-10-12", "2026-10-13", "2026-10-14", "2026-10-15"] and "season_type" not in calls[0][2],
              "mlb fetch: two days later one request listing the days from since to tomorrow")
        check(S.subset(raw, "mlb", 2026)[1] == sub1[1], "mlb fetch: the archived bytes are identical when no game changed")
        calls.clear()
        S.fetch("mlb", 2026, D(2026, 10, 12), raw, st, "k", today=D(2026, 10, 20), get=fake_get)
        check("dates[]" not in calls[0][2], "mlb fetch: a week after the last whole read, the whole season again")
        calls.clear()
        S.fetch("mlb", 2026, D(2026, 9, 1), raw, st, "k", today=D(2026, 10, 21), get=fake_get)
        check("dates[]" not in calls[0][2], "mlb fetch: a since more than 14 days back reads the whole season")
        cs2, bad2, n2 = S.claims("mlb", 2026, rosters["mlb"], D(2026, 10, 15), True, raw, {})
        check(n2 == 0 and len(cs2) == 10 and all(c["revid"] == sub1[1] for c in cs2), "mlb offline: claims from the cache, no request, revision = the file's sha256")
        files = [dict(source="balldontlie", league="mlb", season=2026, title=S.title("mlb"), stem=S.stem("mlb", 2026), ext="json", data=sub1[0], sha256=sub1[1], day="2026-10-13", fetched_at="2026-10-13T14:00:00Z", claims=cs2)]
        arch, pg, cl = A.plan_load([], set(), {}, raw, None, files)
        check(len(arch) == 1 and arch[0]["name"] == "balldontlie/2026-10-13/games-mlb-2026.%s.json" % sub1[1][:12] and pg[0]["title"] == "games-mlb.json" and pg[0]["league"] == "mlb",
              "plan_load: the file is archived as balldontlie/<day>/games-<league>-<season>.<sha12>.json")
        arch, pg, cl = A.plan_load([], {("balldontlie", "games-mlb.json", sub1[1])}, {}, raw, None, files)
        check(not arch and not pg, "plan_load: content DS1 already holds is not archived again")
    calls.clear()
    with tempfile.TemporaryDirectory() as raw:
        n = S.fetch("nfl", 2026, D(2026, 10, 6), raw, {}, "k", today=D(2026, 10, 13), get=fake_get)
        check(n == 1 and calls[0][0].endswith("/nfl/v1") and "season_type" not in calls[0][2] and calls[0][2]["seasons[]"] == 2026, "nfl fetch: the whole season is one parameter set (regular season and postseason are the default)")
    # no key: nothing is requested
    k = os.environ.pop("BALLDONTLIE_API_KEY", None)
    try:
        if sys.platform != "darwin": check(S.claims("mlb", 2026, rosters["mlb"], D(2026, 10, 15), False, "/nonexistent", {}) == (None, [], 0), "no key -> skipped, no request")
    finally:
        if k: os.environ["BALLDONTLIE_API_KEY"] = k


def test_release_hook():
    import contextlib, io, json, tempfile, release_hook as R
    with tempfile.TemporaryDirectory() as d:
        stub = os.path.join(d, "release.py")
        log = os.path.join(d, "argv.json")
        open(stub, "w").write("import json, os, sys\njson.dump(sys.argv[1:], open(%r, 'w'))\n"
                              "print(os.environ.get('STUB_OUT', 'release 1 (x): y'))\nsys.exit(int(os.environ.get('STUB_RC', '0')))\n" % log)
        base = dict(DAILY_PREPARE_RELEASE="1", SUPABASE_ACCESS_TOKEN="tok-secret", PGHOST="h", PGPASSWORD="pw-secret", PATH=os.environ.get("PATH", ""))

        def go(tables, rc=0, out="release 1 (x): y", **extra):
            env = dict(base, STUB_RC=str(rc), STUB_OUT=out, **extra)
            if os.path.exists(log): os.remove(log)
            with contextlib.redirect_stdout(io.StringIO()):
                r = R.prepare_release({t: dict(ins=1) for t in tables}, "2026-10-12", dict(games_changed=3), env=env, release=stub)
            return r, (json.load(open(log)) if os.path.exists(log) else None)

        auto = ["core.game", "meta.verification", "meta.data_issue"]
        r, a = go(["core.game", "meta.verification"], DAILY_RELEASE_KIND="daily_scores")
        check(r["status"] == "prepared" and r["route"] == "auto", "auto route: scores tables + a kind -> prepared on the auto route")
        check(a and a[:4] == ["--by", "daily-job", "prepare", "--kind"] and a[4] == "daily_scores", "auto route: --by daily-job before prepare, then --kind daily_scores")
        check(a and "--tables" not in a and a[a.index("--title") + 1] == "Daily scores 2026-10-12", "auto route: no --tables, plain title")
        r, a = go(auto, DAILY_RELEASE_KIND="daily_scores")
        check(r["route"] == "auto" and a and "--tables" not in a, "auto route: all three allowed tables")
        r, a = go(["core.game", "core.season", "core.team_season", "core.external_id"], DAILY_RELEASE_KIND="daily_scores")
        check(r["status"] == "prepared" and r["route"] == "review", "review route: a new season touched")
        check(a and "--kind" not in a and a[:3] == ["--by", "daily-job", "prepare"], "review route: no --kind")
        check(a and a[a.index("--tables") + 1] == "core.game,core.season,core.team_season", "review route: --tables lists the touched tables that go to production (Turso tables are left to the drift check)")
        check(a and a[a.index("--title") + 1] == "Daily scores 2026-10-12 (needs review)", "review route: title says needs review")
        r, a = go(["meta.verification", "core.external_id"], DAILY_RELEASE_KIND="daily_scores")
        check(r["status"] == "skipped" and a is None and "Turso" in r["detail"], "only Turso tables touched -> skipped, release.py not run")
        r, a = go(["core.game"])
        check(r["route"] == "review" and a and "--kind" not in a and "--tables" in a, "no DAILY_RELEASE_KIND -> review route even for scores only")
        r, a = go(["core.game"], rc=1, out="release.py: DS1 and production already match for these tables: nothing to release", DAILY_RELEASE_KIND="daily_scores")
        check(r["status"] == "nothing", "exit 1 with 'nothing to release' -> nothing")
        r, a = go(["core.game"], rc=1, out="refused: checks failed", DAILY_RELEASE_KIND="daily_scores")
        check(r["status"] == "refused", "other exit 1 -> refused")
        r, a = go(["core.game"], rc=2, DAILY_RELEASE_KIND="daily_scores")
        check(r["status"] == "failed", "other exit -> failed")
        r, a = go(["core.game"], rc=1, out="boom tok-secret pw-secret", DAILY_RELEASE_KIND="daily_scores")
        check("tok-secret" not in r["detail"] and "pw-secret" not in r["detail"], "secrets are scrubbed from the detail")
        r, a = go(["core.game"], DAILY_PREPARE_RELEASE="0")
        check(r["status"] == "off" and a is None, "hook off -> release.py not run")
        r, a = go(["ingest.x"], DAILY_RELEASE_KIND="daily_scores")
        check(r["status"] == "nothing" and a is None, "only non-release schemas -> nothing, not run")
        r, a = go(["core.game"], SUPABASE_ACCESS_TOKEN="")
        check(r["status"] == "skipped" and a is None, "no token -> skipped")


def test_starts():
    import tempfile
    import run as R
    check(P.utc_instant("2026-10-20") is None, "a date is not a time")
    check(P.utc_instant("2026-10-20T19:00:00.000Z") == "2026-10-20T19:00:00Z", "a UTC instant keeps the clock and drops the fraction")
    check(P.utc_instant("2027-01-10T05:00:00.000Z", placeholder=True) is None and P.utc_instant("2026-11-01T04:00:00Z", placeholder=True) is None, "04:00Z and 05:00Z are not a time")
    check(P.utc_instant("2026-09-10T00:20:00.000Z", placeholder=True) == "2026-09-10T00:20:00Z", "a start just after midnight UTC is kept")
    check(P.eastern_clock("2026-10-18", "13:00") == "2026-10-18T17:00:00Z", "nflverse 1:00 pm Eastern in October is 17:00Z")
    check(P.eastern_clock("2026-11-08", "13:00") == "2026-11-08T18:00:00Z", "nflverse 1:00 pm Eastern in November is 18:00Z")
    check(P.eastern_clock("2026-10-18", "NA") is None and P.eastern_clock("2026-10-18", "") is None and P.eastern_clock("2026-10-18", None) is None, "nflverse NA and blank are not a time")
    a = dict(P.claim("balldontlie", ("X", "Y"), None, "X", D(2026, 10, 18), "scheduled", "regular"), source="balldontlie", start="2026-10-18T17:00:00Z")
    b = dict(P.claim("nflverse", ("X", "Y"), None, "X", D(2026, 10, 18), "scheduled", "regular"), source="nflverse", start="2026-10-18T20:00:00Z")
    g = G.build_games([a, b], "nfl", 2026)[0]
    check(g["start"] == "2026-10-18T17:00:00Z" and any("start time differs" in n for n in g["notes"]), "two recorded starts: the best-ranked source's clock is kept, and the difference is noted")
    ros = roster("nfl", [("New England Patriots", "New England", "Patriots", "NE"), ("Seattle Seahawks", "Seattle", "Seahawks", "SEA")])
    header = "game_id,season,game_type,week,gameday,gametime,away_team,away_score,home_team,home_score,location,overtime\n"
    rows = header + "2026_01_NE_SEA,2026,REG,1,2026-10-18,13:00,NE,NA,SEA,NA,Home,NA\n2026_02_SEA_NE,2026,REG,2,2026-10-25,NA,SEA,NA,NE,NA,Home,NA\n"
    with tempfile.TemporaryDirectory() as raw:
        os.makedirs(os.path.join(raw, "nflverse"))
        open(os.path.join(raw, "nflverse", "games.csv"), "w").write(rows)
        cs, bad, n = R.nflverse_claims(2026, ros, {}, raw, True)
    by = {c["src"]: c for c in cs}
    check(n == 0 and not bad and by["2026_01_NE_SEA"]["start"] == "2026-10-18T17:00:00Z", "nflverse: an Eastern gametime becomes a UTC start")
    check("start" not in by["2026_02_SEA_NE"], "nflverse: NA gametime is not a start")


def test_isolation():
    """A league, a club or a game that fails costs only itself (tickets: one league or club must never block the others)."""
    import contextlib, io, json, tempfile, types
    import apply as A, run as R

    def go(fail=(), raise_in=(), bad_game=None, skipped_clubs=None, errors=None, missing=None, held=None):
        leagues = ["nhl", "nba", "mlb", "nfl", "cfl"]
        calls, staged_seen = [], {}

        class Fake:
            @staticmethod
            def staging_row(g):
                if g["source_key"] == bad_game: raise KeyError("no such club")
                return dict(source_key=g["source_key"], home_name="H", away_name="A")

            @staticmethod
            def observation(g, roster): return dict(game_ref=g["source_key"], home_name="H", away_name="A")

            @staticmethod
            def apply(todo, pages, raw, staged, obs, lseasons, nfl, log_dir, rehearse_only=False, result=None, files=(), league=""):
                calls.append(league); staged_seen[league] = len(staged)
                if league in raise_in: raise RuntimeError("boom")
                if league in fail:
                    result["reason"] = "a check failed: each club article's rows = the club's games in core | 6 of 101 clubs unexplained"
                    return 1
                result.update(committed=True, pages_new=2, clubs_skipped=(skipped_clubs or {}).get(league, []), games_skipped=len((skipped_clubs or {}).get(league, [])) * 3, games_held=(held or {}).get(league, []),
                              load=dict(games_changed=4, tables={"core.game": dict(ins=0, upd=4, **{"del": 0})}))
                return 0

        gm = lambda lg: [dict(source_key="%s:%d" % (lg, i)) for i in range(5)]
        a = types.SimpleNamespace(raw_dir="/nonexistent", log_dir="/nonexistent", rehearse=False, apply=True)
        built = [lg for lg in leagues if lg not in (errors or {})]
        plans = {lg: [] for lg in leagues}
        report = {lg: dict(missing=(missing or {}).get(lg, [])) for lg in leagues}
        result = {}
        with contextlib.redirect_stdout(io.StringIO()):
            rc = R.write_leagues(a, built, errors or {}, {lg: 2026 for lg in leagues}, plans, report, {lg: gm(lg) for lg in leagues}, {lg: [] for lg in leagues},
                                 {lg: None for lg in leagues}, {"pages": {}}, result, A=Fake)
        return rc, result, calls, staged_seen

    rc, res, calls, staged = go()
    out = {lg: x["outcome"] for lg, x in res["league_results"].items()}
    check(rc == 0 and set(out.values()) == {"ok"} and len(out) == 5 and res["committed"], "all five leagues pass: every league ok, exit 0")
    check(res["load"]["games_changed"] == 20 and res["load"]["tables"]["core.game"]["upd"] == 20, "all pass: the release hook gets the sum of the leagues' tables")
    rc, res, calls, staged = go(fail=("mlb",))
    out = {lg: x["outcome"] for lg, x in res["league_results"].items()}
    check(rc == 1 and out == {"nhl": "ok", "nba": "ok", "mlb": "failed", "nfl": "ok", "cfl": "ok"}, "one league fails its checks: only it is failed, the other four are saved, exit 1 (the next run tries it again)")
    check("clubs unexplained" in res["league_results"]["mlb"]["reason"] and sorted(calls) == ["cfl", "mlb", "nba", "nfl", "nhl"] and res["committed"], "the failed league says which check; the others were still applied")
    rc, res, calls, staged = go(raise_in=("nba",))
    check(rc == 1 and res["league_results"]["nba"]["outcome"] == "failed" and res["league_results"]["nhl"]["outcome"] == "ok" and res["league_results"]["cfl"]["outcome"] == "ok", "an exception in one league is that league's failure only")
    rc, res, calls, staged = go(fail=("nhl", "nba", "mlb", "nfl", "cfl"))
    check(rc == 1 and {x["outcome"] for x in res["league_results"].values()} == {"failed"} and not res["committed"] and res["load"]["tables"] == {}, "all five fail: all failed, nothing committed, exit 1")
    rc, res, calls, staged = go(skipped_clubs={"mlb": ["Cleveland Guardians"]})
    x = res["league_results"]["mlb"]
    check(rc == 0 and x["outcome"] == "warning" and x["clubs_skipped"] == ["Cleveland Guardians"] and x["games_skipped"] == 3 and x["committed"], "one club left out: its league still commits, with a warning that names the club and counts the games")
    check(all(res["league_results"][lg]["outcome"] == "ok" for lg in ("nhl", "nba", "nfl", "cfl")), "one club left out: the other leagues are untouched")
    held = dict(game="wpdaily:nba:1", league="nba", date="2026-11-06", home="H", away="A", reason="no duplicate games")
    rc, res, calls, staged = go(held={"nba": [held]})
    x = res["league_results"]["nba"]
    check(rc == 0 and x["outcome"] == "warning" and x["games_skipped"] == 1 and "2026-11-06 A at H" in x["reason"] and res["games_held"] == [held],
          "a held game: the run is done (no retry), the league warns, and the heartbeat lists the game and why")
    rc, res, calls, staged = go(bad_game="nhl:3")
    check(staged["nhl"] == 4 and staged["nba"] == 5 and res["league_results"]["nhl"]["games_skipped"] == 1 and res["league_results"]["nhl"]["outcome"] == "warning" and rc == 0,
          "one game that cannot be staged is left out alone: the other four of its league and every other league are saved")
    check(res["league_results"]["nhl"]["games_unreadable"][0]["game"] == "nhl:3", "the unreadable game is named")
    rc, res, calls, staged = go(errors={"cfl": "RuntimeError: its source is down"})
    check(rc == 1 and res["league_results"]["cfl"]["outcome"] == "failed" and "cfl" not in calls and res["league_results"]["nhl"]["outcome"] == "ok", "a league whose sources fail is failed without stopping the others")
    rc, res, calls, staged = go(missing={"nfl": ["2026 X season"]})
    check(rc == 0 and res["league_results"]["nfl"]["outcome"] == "skipped" and "nfl" not in calls, "a league with pages missing is skipped with the reason, not failed")

    # apply(): the club-count check names an odd club -> a second rehearsal without its games -> commit; a real failure blocks the league
    seen = []

    def runner(modes):
        def fake(script, label, log_path, show=True):
            wd = os.path.dirname(script)
            main = open(script).read() if script.endswith("main.sql") else ""
            seen.append(dict(label=label, load=open(os.path.join(wd, "load.sql")).read() if os.path.exists(os.path.join(wd, "load.sql")) else "", main=main))
            return 0, modes[label if label != "rehearsal" else "rehearsal%d" % sum(1 for s in seen if s["label"] == "rehearsal")]
        return fake
    staged = [dict(source_key="k1", home_name="Cleveland Guardians", away_name="Tampa Bay Rays", league="mlb", season=2026),
              dict(source_key="k2", home_name="Tampa Bay Rays", away_name="Boston Red Sox", league="mlb", season=2026)]
    obs = [dict(game_ref="k1", home_name="Cleveland Guardians", away_name="Tampa Bay Rays"), dict(game_ref="k2", home_name="Tampa Bay Rays", away_name="Boston Red Sox")]
    odd = 'DAILY_CLUB ' + json.dumps(dict(league="mlb", season=2026, club="Cleveland Guardians", page_rows=174, core_games=181, held=0, singles=0))
    saved = (A.run_script, A.run_script_text, A.held_revisions)
    A.held_revisions = lambda: set()
    A.run_script_text = lambda sql, label, log: (0, "")
    try:
        with tempfile.TemporaryDirectory() as logs, contextlib.redirect_stdout(io.StringIO()):
            A.run_script = runner({"rehearsal1": "RESULT: rolled back (rehearsal), every check passed\n" + odd + "\n", "rehearsal2": "RESULT: rolled back (rehearsal), every check passed\n",
                                   "load": 'RESULT: committed\nDAILY_SUMMARY {"games_changed": 1, "tables": {}}\n'})
            res = {}
            rc = A.apply([], {}, "/nonexistent", staged, obs, [("mlb", 2026)], None, logs, result=res, league="mlb")
        rehearsals = [s for s in seen if s["label"] == "rehearsal"]
        check(rc == 0 and res["committed"] and res["clubs_skipped"] == ["Cleveland Guardians"] and res["games_skipped"] == 1, "apply: an odd club is left out, the league still commits")
        check(len(rehearsals) == 2 and '"k1"' in rehearsals[0]["load"] and '"k1"' not in rehearsals[1]["load"] and '"k2"' in rehearsals[1]["load"],
              "apply: the second rehearsal and the load hold every game except the odd club's")
        check("insert into _skip values ('Cleveland Guardians')" in rehearsals[1]["main"] and "insert into _skip" not in rehearsals[0]["main"], "apply: the skipped club reaches the checks")
        seen.clear()
        with tempfile.TemporaryDirectory() as logs, contextlib.redirect_stdout(io.StringIO()):
            A.run_script = runner({"rehearsal1": "DAILY_FAIL the same report a second time adds no observation | corrupt\nRESULT: rolled back, a check failed\n"})
            res = {}
            rc = A.apply([], {}, "/nonexistent", staged, obs, [("mlb", 2026)], None, logs, result=res, league="mlb")
        check(rc == 1 and not res["committed"] and "second time" in res["reason"] and not any(s["label"] == "load" for s in seen), "apply: a check that finds corrupt data blocks the league, nothing is loaded")
    finally:
        A.run_script, A.run_script_text, A.held_revisions = saved
    out = ('DAILY_BAD {"check": "no duplicate games", "games": ["k1"]}\npsql:x.sql:2: ERROR:  observation 1: violates check constraint\n')
    check(A.at_fault(out, obs) == {"k1": "no duplicate games", "k2": "the database refused the report: violates check constraint"}, "apply: the games a failed rehearsal names")
    A_main = A.main_script
    with tempfile.TemporaryDirectory() as wd:
        for n in ("archive.sql", "load.sql", "report.sql"): open(os.path.join(wd, n), "w").write("")
        text = open(A_main(wd, False, True, "nhl", ["It's"])).read()
    check("\\set league 'nhl'" in text and "insert into _skip values ('It''s');" in text and "\\set clubcheck " in text, "main script: the league, the skipped clubs (quoted) and the club check file")


def test_runlog_hook():
    import runlog_hook as H
    calls = []

    class Run:
        def item(self, *a): calls.append(("item",) + a[:2])
        def finish(self, outcome, summary, counts=None, detail=None, links=None): calls.append(("finish", outcome, summary))

    class Log:
        @staticmethod
        def alert_raise(key, job, scope, msg, severity="error", run_uid=None): calls.append(("raise", key, severity))
        @staticmethod
        def alert_resolve(key): calls.append(("resolve", key))

    saved = H.runlog
    H.runlog = Log
    try:
        res = dict(league_results={"nhl": dict(outcome="ok", committed=True, games_changed=2), "mlb": dict(outcome="failed", reason="a check failed"),
                                   "nba": dict(outcome="warning", reason="left out: 1 club(s)", clubs_skipped=["X"], games_skipped=3, committed=True)})
        H.report(Run(), res, 1)
        check(("finish", "failed", "failed: MLB; saved: NHL, NBA") in calls, "run log: one failed league makes the run failed and names who was saved")
        check(("raise", "daily:mlb", "error") in calls and ("resolve", "daily:nhl") in calls and ("raise", "daily-left-out:nba", "warning") in calls, "run log: alerts per league (failed raises, ok resolves, left out warns)")
        calls.clear()
        H.report(Run(), dict(league_results={"nhl": dict(outcome="ok", committed=True, games_changed=0)}), 0)
        check(("finish", "ok", "1 league(s) saved, 0 game(s) changed") in calls and ("resolve", "daily:run") in calls, "run log: all ok resolves the run alert")
        calls.clear()
        H.report(Run(), {}, 1, "RuntimeError: DS1 is down")
        check(("raise", "daily:run", "error") in calls, "run log: a crash raises the run alert")
        H.report(None, {}, 0)
    finally:
        H.runlog = saved


def test_limiter():
    import limiter_test
    for f in limiter_test.run_unit(): FAILS.append("limiter: " + f)


def test_confirm_red():
    import confirm_red_test
    for f in confirm_red_test.run_unit(): FAILS.append("confirm-only: " + f)


def test_confirm_sites():
    import confirm_sites_test
    for f in confirm_sites_test.run_unit(): FAILS.append("confirm-sites: " + f)


def test_live():
    import live_test
    for f in live_test.run_unit(): FAILS.append("live scores: " + f)


def test_live_request():
    import live_request_test
    for f in live_request_test.run_unit(): FAILS.append("live request: " + f)


def run():
    test_limiter()
    test_live()
    test_live_request()
    test_confirm_red()
    test_confirm_sites()
    test_runlog_hook()
    test_observation()
    test_starts()
    test_balldontlie()
    test_bdlsports()
    test_parsers()
    test_pairing()
    test_doubleheader()
    test_stage2()
    test_release_hook()
    test_isolation()
    if FAILS:
        print("SELF-TEST FAILED:")
        for f in FAILS: print("  -", f)
        return 1
    print("self-test ok: parsers (NHL x2 layouts, MLB club + postseason, NFL, CFL, NBA), pairing, the stage 2 staging rows, the ingest observations, balldontlie (table, fixture, fetching, archive; NBA, MLB and NFL), recorded start times, the source registry, terms gate, shared rate limiter and cache, the release hook (auto and review routes) and the isolation of leagues, clubs and games")
    return 0


if __name__ == "__main__":
    sys.exit(run())
