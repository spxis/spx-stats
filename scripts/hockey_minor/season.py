#!/usr/bin/env python3
"""One minor-league hockey season at a time: fetch -> archive the raw wikitext -> parse -> load legacy_wikipedia_hockey_minor (migration 158).

  season.py LEAGUE [--dry] [--no-archive] [--sql-out FILE] [YEAR ...]
  season.py ajhl --sql-out FILE [YEAR ...]
  season.py centennial-ajhl --sql-out FILE [SEASON START YEAR ...]
  season.py memorial [--dry] [--no-archive] [--sql-out FILE] [CUP YEAR ...]
  season.py mjhl|centennial-mjhl --sql-out FILE [START YEAR ...]   replay archived MediaWiki revisions
  season.py --extras [--dry] [--no-archive]                archive the league articles (the league article, the list of seasons)

For each season: fetch.py saves the season article, its standings templates and its playoffs article (raw, never edited); every file is copied byte
for byte into DS1's legacy_files.raw_archive (name 'wikipedia-hockey-minor/<league>/<year>/<kind>/<file>', one folder per season in the Dropbox copy
made by scripts/mac/spx-raw-export.sh) BEFORE anything is parsed; the parsed rows replace that season's rows. --dry fetches and parses, prints the counts
and the checks, and writes nothing. The core tables are built from these rows by db/build/230_ahl_from_wikipedia.sql, a separate, reviewed step.
Source: English Wikipedia (CC BY-SA 4.0), action=raw, one request per 2.5 s. DS1 is reached with scripts/daily/ds1.sh; HOCKEY_MINOR_PSQL (a command that
reads SQL on stdin) points the loader at a scratch database instead.
"""
import argparse, csv, hashlib, json, os, re, subprocess, sys, unicodedata
from pathlib import Path
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import fetch as F, parse as P   # noqa: E402  (this folder's own modules)

DS1 = os.path.join(HERE, "..", "daily", "ds1.sh")
S = "legacy_wikipedia_hockey_minor"
NO_ARCHIVE = "--no-archive" in sys.argv
IHL = {"ihl", "ihl2"}
TIDY_ROUNDS = {"echl", "ohl", "whl", "qmjhl", "ushl", "sphl", "fphl"} | IHL # leagues read with the later parsers (game blocks and tables as series sources, round names cleaned of dates, "(Best of 5)" and old spellings and numbered
                            # by stage); the AHL's rows were loaded as they came and stay as they are


def psql(sql):
    cmd = os.environ["HOCKEY_MINOR_PSQL"].split() if os.environ.get("HOCKEY_MINOR_PSQL") else ["bash", DS1, "-q", "-f", "-"]
    p = subprocess.run(cmd, input=sql, text=True, capture_output=True)
    if p.returncode: raise RuntimeError(p.stderr[-1500:])
    return p.stdout


def q(s):
    return "null" if s is None else "'" + str(s).replace("'", "''") + "'"


def n(v):
    return "null" if v is None else str(v)


def archive(name_prefix, files):
    """Copy each raw file, byte for byte, into legacy_files.raw_archive and check the stored hash."""
    for f in files:
        data = open(os.path.join(F.CACHE, f), "rb").read()
        sha = hashlib.sha256(data).hexdigest()
        name = f"{name_prefix}/{f}"
        psql(f"insert into legacy_files.raw_archive (name, saved_on, sha256, data) values ({q(name)}, {q(F.RUN_DATE)}, {q(sha)}, decode('{data.hex()}', 'hex')) "
             f"on conflict (name) do nothing;")
        got = psql(f"select encode(sha256(data), 'hex') = {q(sha)} from legacy_files.raw_archive where name = {q(name)};").split()
        if "t" not in got: raise RuntimeError("archive checksum mismatch " + name)


def lk(s):
    """A link title for comparing: dashes alike, spaces for underscores."""
    return re.sub(r"[–—]", "-", (s or "").replace("_", " ")).strip().lower()


class Clubs:
    """The clubs of one season, as the standings name them; finds the one a bracket, a sentence or a game box means."""

    def __init__(self, rows, ohl=False, ushl=False):
        self.names = []
        self.by_link = {}
        self.ohl = ohl
        self.ushl = ushl
        for r in rows:
            if r["team"] not in self.names: self.names.append(r["team"])
            if r["link"]: self.by_link.setdefault(lk(r["link"]), r["team"])

    def find(self, name, link=None):
        if link and lk(link) in self.by_link: return self.by_link[lk(link)]
        if name in self.names: return name
        if self.ushl and lk(name) in ("team usa", "usntdp", "us ntdp", "usa ntdp"):
            return self.by_link.get("usa hockey national team development program")
        flat = {re.sub(r"[^a-z0-9]", "", x.lower()): x for x in self.names}
        if name and re.sub(r"[^a-z0-9]", "", name.lower()) in flat: return flat[re.sub(r"[^a-z0-9]", "", name.lower())]
        if name and name.isupper() and 2 <= len(name) <= 4:      # "WBS" for Wilkes-Barre/Scranton
            hit = [x for x in self.names if "".join(w[0] for w in re.split(r"[-/ ]", x.rsplit(" ", 1)[0]) if w) == name]
            if len(hit) == 1: return hit[0]
        if not name: return None
        if self.ohl: name = re.sub(r"\bJr\.?(?=\s|$)", "Junior", name)
        def unaccent(value):
            return "".join(c for c in unicodedata.normalize("NFD", value) if not unicodedata.combining(c))
        full = {unaccent(n): n for n in self.names}
        return full.get(P.P.match_name(unaccent(name), full))


_LISTED = {}


def listed_champions(league):
    """The champion column of the league's list of seasons (an infobox is missing in the early articles)."""
    if league not in _LISTED:
        _LISTED[league] = {}
        if league == "sphl":
            text = F.F.page("league", F.LEAGUES[league][3])
            _LISTED[league] = P.sphl_award_winners(P.strip_comments(text or ""), "President's Cup")
        for t in F.LEAGUES[league][4]:
            f = os.path.join(F.CACHE, "league", F.F.fname(t))
            if t.startswith("List of") and os.path.exists(f):
                txt = open(f, encoding="utf-8").read()
                if not txt.startswith("#MISSING"): _LISTED[league] = P.listed_champions(P.strip_comments(txt))
    return _LISTED[league]


def ushl_early_series(season, clubs, standings, text, unparsed, dry):
    """Recover early game-win totals from club histories, or just the published finalists."""
    results = {}
    conflicts = set()
    for team, title in {r["team"]: r["link"] for r in standings if r["link"]}.items():
        files = []
        article = F.F.page("club", title, files)
        if not dry and not NO_ARCHIVE:
            archive(f"wikipedia-hockey-minor/ushl/{season}", files)
        if not article:
            continue
        playoff_cell = P.ushl_club_playoffs(article, season)
        rows = P.ushl_club_series(playoff_cell)
        if team == "Thunder Bay Flyers" and season in (1987, 1988):
            rows += P.ushl_flyers_series(article, season)
        matchups = [(*row, "games won") for row in rows]
        matchups.extend(("Round Robin", *row, "single game") for row in P.ushl_club_round_robin(playoff_cell))
        for rd, name, link, a, b, kind in matchups:
            other = clubs.find(name, link) or clubs.find(re.sub(r"\bJr\.?(?=\s|$)", "Junior", name))
            if not other or other == team:
                unparsed.append(("playoffs", f"{title}: {rd} opponent {name} is unmatched"))
                continue
            winner, loser, high, low = (team, other, a, b) if a > b else (other, team, b, a)
            key = (rd, frozenset((winner, loser)))
            previous = results.get(key)
            score = ("gw", "gl") if kind == "single game" else ("ww", "lw")
            if previous and (previous["winner"], previous[score[0]], previous[score[1]]) != (winner, high, low):
                conflicts.add(key)
                unparsed.append(("playoffs", f"{rd}: {previous['src']} gives {previous['winner']} "
                                 f"{previous[score[0]]}–{previous[score[1]]}; {title} gives {winner} {high}–{low}"))
            elif kind == "single game":
                results[key] = dict(round=rd, winner=winner, loser=loser, ww=1, lw=0, gw=high, gl=low,
                                    kind=kind, src=title)
            else:
                results[key] = dict(round=rd, winner=winner, loser=loser, ww=high, lw=low, kind=kind, src=title)
    for key in conflicts:
        del results[key]
    name, link = P.champion_of(text)
    cn = clubs.find(name, link)
    runner = clubs.find(P.infobox_value(text, "finals_runner-up"))
    if cn and runner and cn != runner:
        key = ("Clark Cup Final", frozenset((cn, runner)))
        if key not in results:
            results[key] = dict(round=key[0], winner=cn, loser=runner, ww=None, lw=None,
                                kind="result only", src="season infobox")
    return list(results.values())


def ushl_titles(text, season, clubs, final, unparsed):
    """The three USHL trophy lists and the season article's two title fields."""
    league = F.F.page("league", "United States Hockey League")
    regular = P.ushl_champion_rows(league, "Anderson Cup Champions").get(season, [])
    listed = P.ushl_champion_rows(league, "Semi-Pro Champions" if season < 1979 else "Clark Cup Champions").get(season, [])
    cup = F.F.page("league", "List of USHL Champions")
    cup_listed = P.ushl_champion_rows(cup, "Semi-Pro Era (1961–79)" if season < 1979 else "Junior Era (1979–present)").get(season, [])
    infobox, link = P.champion_of(text)
    champion = final or clubs.find(infobox, link)
    basis = "the playoff results" if final else "the season article's infobox"
    for label, (name, title) in [("season infobox", (infobox, link))] + [
            (label, row) for label, rows in (("league article", listed), ("List of USHL Champions", cup_listed)) for row in rows]:
        club = clubs.find(name, title)
        if club and not champion:
            champion, basis = club, label
        elif club and club != champion:
            unparsed.append(("champion", f"{label} names {club}; {basis} names {champion}"))
    regular_clubs = sorted({c for name, title in regular if (c := clubs.find(name, title))})
    if season >= 1979 and not regular_clubs:
        club = clubs.find(P.infobox_value(text, "season_champs"))
        regular_clubs = [club] if club else []
    if season >= 1979:
        seasons = F.F.page("league", "List of USHL seasons")
        listed_regular = clubs.find(*P.ushl_listed_regular(seasons, season))
        if listed_regular and regular_clubs and listed_regular not in regular_clubs:
            unparsed.append(("regular champion", f"The Anderson Cup table names {', '.join(regular_clubs)}; "
                             f"the list of seasons names {listed_regular}"))
    return champion, basis, regular_clubs


def fphl_seed(name):
    with open(os.path.join(HERE, "..", "..", "db", "seed", f"hockey_fphl_{name}.csv"), encoding="utf-8") as source:
        return list(csv.DictReader(source))


def wiki_key(title, revision=None):
    return f"enwiki:{title}@{revision}" if revision else f"enwiki:{title}"


def fphl_club_rows(y):
    """Named club records where Wikipedia has no published league standings table."""
    rows = []
    for row in fphl_seed("club_standing"):
        if int(row["season"]) != y:
            continue
        values = {k: int(row[k]) if row[k] else None for k in ("gp", "w", "l", "otl", "sol", "pts", "gf", "ga", "rw", "otw", "league_rank")}
        rank = row["league_rank"] if row["division"] == "Overall" else row["division_rank"]
        rows.append(dict(team=row["team"], link=None, affiliation=None, conference=None,
                         division=row["division"], rank=int(rank) if rank else None, pct=row["pct"] or None,
                         source_key=wiki_key(row["article_title"], row["revision_id"]), **values))
    return rows


def run(league, y, dry=False):
    files, text = F.fetch_season(league, y)
    if text is None:
        print(league, y, "no season article"); return
    text = P.strip_comments(text)
    if league == "nahl":
        if not dry and not NO_ARCHIVE: archive(f"wikipedia-hockey-minor/{league}/{y}", files)
        run_nahl(y, text, dry)
        return
    ohl = league == "ohl"
    whl = league == "whl"
    qmjhl = league == "qmjhl"
    if qmjhl:
        # The 2008–09 article includes a WHL bracket and game boxes before its own playoffs.
        text = re.sub(r"^==\s*WHL Playoffs\s*==.*?(?=^==\s*QMJHL Playoffs\s*==)", "", text, flags=re.M | re.S)
    ushl = league == "ushl"
    sphl = league == "sphl"
    fphl = league == "fphl"
    page_title = F.season_title(league, y)
    if fphl and y in (2020, 2021, 2022):
        page_title, text = F.LEAGUES[league][3], ""
    if ohl and y < 1974:
        text = P.oha_season(text, y)
    if not dry and not NO_ARCHIVE: archive(f"wikipedia-hockey-minor/{league}/{y}", files)
    cache = {}
    for f in files:
        sub, fn = f.split("/", 1)
        if sub in ("playoffs", "season"):
            t = open(os.path.join(F.CACHE, f), encoding="utf-8").read()
            if not t.startswith("#MISSING"): cache[f] = P.strip_comments(t)
    pt = F.playoffs_title(league, y)
    pfile = f"playoffs/{F.F.fname(pt)}"
    ptext = cache.get(pfile) or ""
    # a redirect page holds only "#REDIRECT": F.page followed it and listed the target too
    pages = {}
    for f, t in cache.items():
        if f.startswith("playoffs/") and not t.lstrip().upper().startswith("#REDIRECT"):
            pages[t and re.sub(r"_", " ", re.sub(r"\.wikitext$", "", f.split("/", 1)[1]))] = t
    tpls = {}
    for t in sorted(set(F.bracket_templates(text)) | set(F.bracket_templates(ptext))):
        tt = F.fetch_template(t, [])
        if tt: tpls[t] = P.strip_comments(tt)
    text_x = P.expand_named(text, tpls)
    if qmjhl:
        # Several articles place each playoff round at the same heading level.
        # Keep those rounds together but stop before the national tournament and awards.
        for pos, level, title in P.headings(text_x):
            if level == 2 and P.ROOT_HEAD.fullmatch(title):
                text_x = re.split(r"^==\s*(?:Playoff (?:scoring|leading)|Memorial Cup|All.star teams|Trophies|See also|References)",
                                  text_x[pos:], maxsplit=1, flags=re.M | re.I)[0]
                break
    ptext_x = P.expand_named(ptext, tpls)
    full = P.expand_sections(text_x, pages)

    if qmjhl:
        std, bad = P.qmjhl_standings(text)
    else:
        std, bad = P.parse_standings(text, v2=league in TIDY_ROUNDS, ohl=ohl, whl=whl, ushl=ushl, sphl=sphl, fphl=fphl)
    if whl:
        published = P.sports_table_standings(text)
        # The 1976–77 article repeats the previous season in its first standings section.
        if published and (y != 1976 or not std):
            std, bad = published, []
        # Keep the conference table as separate evidence where both ranks are printed.
        std = list({(r["team"], r["division"]): r for r in std}.values())
        conference_by_team = {r["team"]: r["conference"] for r in std if r["conference"]}
        conferences_by_division = {}
        for r in std:
            if r["conference"] and r["division"] != "Overall":
                conferences_by_division.setdefault(r["division"], set()).add(r["conference"])
        division_ranks = {}
        for r in std:
            r["conference"] = r["conference"] or conference_by_team.get(r["team"])
            parents = conferences_by_division.get(r["division"], set())
            if not r["conference"] and len(parents) == 1:
                r["conference"] = next(iter(parents))
            if r["rank"] is not None and r["division"] != "Overall" and not r.get("conference_order"):
                division = r["division"]
                division_ranks[division] = division_ranks.get(division, 0) + 1
                r["rank"] = division_ranks[division]
    teams = list(std)
    if sphl:
        published = Clubs(std)
        teams.extend(dict(team=name, link=link, affiliation=None)
                     for name, link, _, _ in P.sphl_teams(text) if not published.find(name, link))
    if fphl and not std:
        std = fphl_club_rows(y) or list(P.fphl_alignment(text))
        names = {r["team"] for r in std}
        teams = std + [dict(team=r["name"], link=r["article_title"], affiliation=None)
                       for r in fphl_seed("club") if int(r["first_season"]) <= y <= int(r["last_season"])
                       and r["name"] not in names]
    clubs = Clubs(teams, ohl=ohl, ushl=ushl)
    unparsed = [("standings", b) for b in bad]

    # playoff series: the season article's bracket (a section of the playoffs article in recent years), else its sentences, else the playoffs article's bracket
    series, how = [], None
    br, odd = P.bracket_series(full, marked_ties=league in IHL or ohl or whl or qmjhl or ushl or fphl, game_scores=ushl, sphl=sphl)
    unparsed += [("bracket", o) for o in odd]
    if br:
        how = "bracket"
        for i, rd in enumerate(dict.fromkeys(b[0] for b in br), 1):
            for (name, ta, la, sa, tb, lb, sb) in [b for b in br if b[0] == rd]:
                if league == "ihl" and y == 1945:  # the Detroit Hettche article says its Windsor team did not qualify
                    ta = "Windsor Gotfredsons" if ta == "Windsor" else ta
                    tb = "Windsor Gotfredsons" if tb == "Windsor" else tb
                if league == "ihl" and y == 1949:
                    ta, tb = (re.sub(r"^DT ", "Detroit ", t) for t in (ta, tb))
                if qmjhl and y == 1996:
                    ta, tb = ("Victoriaville" if t == "Victroiaville" else t for t in (ta, tb))
                a, b2 = clubs.find(ta, la), clubs.find(tb, lb)
                if not a or not b2:
                    unparsed.append(("bracket", f"{rd}: {ta} {sa} - {sb} {tb}")); continue
                w, l, ww, lw = (a, b2, sa, sb) if sa >= sb else (b2, a, sb, sa)
                if sa == sb and league not in IHL and not (whl or qmjhl): unparsed.append(("bracket", f"{rd}: {ta} {sa} - {sb} {tb} (a tie)")); continue
                s = dict(round=rd, no=i, winner=w, loser=l, ww=ww, lw=lw, src="bracket template")
                if ushl and y == 2006: # The Final Four was a single-elimination tournament.
                    s.update(ww=1, lw=0, gw=ww, gl=lw, kind="single game")
                series.append(s)
    if ushl and y == 2006:
        for s in P.ushl_2007_games(text):
            w, l = clubs.find(s["winner"]), clubs.find(s["loser"])
            if w and l and w != l:
                series.append(dict(s, winner=w, loser=l))
    if ushl and 1979 <= y <= 1988 and not series:
        series = ushl_early_series(y, clubs, std, text, unparsed, dry)
    if ushl and y == 1993:
        # The trophy lists and both club histories give Omaha the title. The Des Moines
        # season-by-season table gives the individual series result as a 2–3 loss.
        files = []
        article = F.F.page("club", "Des Moines Buccaneers", files)
        if not dry and not NO_ARCHIVE:
            archive(f"wikipedia-hockey-minor/ushl/{y}", files)
        for rd, other, link, a, b in P.ushl_club_series(P.ushl_club_playoffs(article, y)):
            if rd == "Clark Cup Final" and (winner := clubs.find(other, link)) and b > a:
                loser = clubs.find("Des Moines Buccaneers")
                previous = next((s for s in series if P.ushl_round(s["round"]) == rd), None)
                if loser and previous:
                    unparsed.append(("final", f"The season bracket gives {previous['winner']} "
                                     f"{previous['ww']}–{previous['lw']}; the Des Moines club article gives {winner} {b}–{a}"))
                    previous.update(winner=winner, loser=loser, ww=b, lw=a, src="Des Moines Buccaneers")
    if ohl or whl or qmjhl or fphl:
        for x in P.ohl_prose_series(text, semicolon_rounds=qmjhl, fphl=fphl):
            w, l = clubs.find(x["winner"], x["wl"]), clubs.find(x["loser"], x["ll"])
            if not w or not l:
                unparsed.append(("playoffs", x["src"])); continue
            if w == l: continue
            how = how or "sentences"
            if whl and x.get("kind") == "points" and x["ww"] is None and x["gl"] == 0 and x["gw"] % 2 == 0:
                # A shutout in a two-points-per-win series cannot include a tie.
                x.update(ww=x["gw"] // 2, lw=0)
            series = [s for s in series if {s["winner"], s["loser"]} != {w, l}
                      or whl and P.tidy_round(s["round"]).lower() != P.tidy_round(x["round"]).lower()]
            series.append(dict(x, winner=w, loser=l, no=0))
    elif not series:
        pr, pu = P.prose_series(text, ihl=league in IHL)
        unparsed += [("playoffs", u) for u in pu]
        if pr:
            how = "sentences"
            order = list(dict.fromkeys(b[0] for b in pr))
            for (rd, w, wl, l, ll, a, b, raw) in pr:
                cw, cl = clubs.find(w, wl), clubs.find(l, ll)
                if not cw or not cl:
                    unparsed.append(("playoffs", raw)); continue
                if a < b:
                    unparsed.append(("playoffs", raw + " (winner has fewer)")); continue
                series.append(dict(round=rd, no=order.index(rd) + 1, winner=cw, loser=cl, ww=a, lw=b, src="sentence: " + raw))
    if not series and ptext:
        br, odd = P.bracket_series(P.expand_sections(ptext_x, pages))
        unparsed += [("bracket", o) for o in odd]
        if br:
            how = "bracket (playoffs article)"
            for i, rd in enumerate(dict.fromkeys(b[0] for b in br), 1):
                for (name, ta, la, sa, tb, lb, sb) in [b for b in br if b[0] == rd]:
                    a, b2 = clubs.find(ta, la), clubs.find(tb, lb)
                    if not a or not b2 or sa == sb:
                        unparsed.append(("bracket", f"{rd}: {ta} {sa} - {sb} {tb}")); continue
                    w, l, ww, lw = (a, b2, sa, sb) if sa > sb else (b2, a, sb, sa)
                    series.append(dict(round=rd, no=i, winner=w, loser=l, ww=ww, lw=lw, src="bracket template (playoffs article)"))

    # series told by game blocks ({{NHLPlayoffs}}) or by game tables, when no bracket gives them
    tg_series, tg_games = [], []
    for src_text in (ptext_x, text_x) if league in TIDY_ROUNDS else ():
        if not src_text: continue
        sx = P.expand_sections(src_text, pages)
        bs, bb = P.block_series(sx, ohl=ohl, whl=whl)
        ts, tgm, tb = P.table_games(sx, y)
        unparsed += [("playoffs", b) for b in bb + tb]
        tg_series += bs + ts; tg_games += tgm
    if tg_series and (not series or league in TIDY_ROUNDS):
        how = how or "game blocks and tables"
        order = list(dict.fromkeys(x["group"] for x in tg_series))
        for x in tg_series:
            a, b2 = clubs.find(x["team1"]), clubs.find(x["team2"])
            if not a or not b2:
                unparsed.append(("playoffs", f"{x['round']}: {x['team1']} {x['wins1']} - {x['wins2']} {x['team2']}")); continue
            w, l, ww, lw = (a, b2, x["wins1"], x["wins2"]) if x["wins1"] > x["wins2"] else (b2, a, x["wins2"], x["wins1"])
            if qmjhl:
                rd = re.sub(r"\b(Semi|Quarter)[ -]Final", r"\1final", P.tidy_round(x["round"]), flags=re.I)
                siblings = {s["round"] for s in series if P.round_stage(P.tidy_round(s["round"])) == P.round_stage(rd)}
                if P.round_stage(rd) is not None and len(siblings) == 1:
                    x["round"] = next(iter(siblings))
            if whl and re.search(r"tie.?breaker", x["round"], re.I):
                series.append(dict(round=x["round"], no=0, winner=w, loser=l, ww=ww, lw=lw, src=x["src"]))
                continue
            if ohl:
                if re.search(r"super\s*series", x["round"], re.I):
                    series.append(dict(round="Memorial Cup Host Super Series", no=0, winner=w, loser=l, ww=ww, lw=lw, src=x["src"]))
                    continue
                candidates = [s0 for s0 in series if {s0["winner"], s0["loser"]} == {w, l}
                              and s0["src"] == "bracket template"]
                match = next((s0 for s0 in candidates if P.tidy_round(s0["round"]).lower() == P.tidy_round(x["round"]).lower()), None)
                if match is None and len(candidates) == 1:
                    match = candidates[0]
                if match:
                    published = x.get("listed_wins")
                    if published and ({match["ww"], match["lw"]} == set(published)
                                      and max(published) <= 4 and (match["ww"], match["lw"]) != (ww, lw)):
                        unparsed.append(("playoffs", f"{match['round']}: {w} v {l}: game boxes count {ww}–{lw}; "
                                         f"bracket and series summary give {match['ww']}–{match['lw']}"))
                        continue
                    match.update(winner=w, loser=l, ww=ww, lw=lw, src=x["src"])
                    continue
                if any({s0["winner"], s0["loser"]} == {w, l} and P.tidy_round(s0["round"]) == P.tidy_round(x["round"]) for s0 in series):
                    continue
            elif any({s0["winner"], s0["loser"]} == {w, l} for s0 in series) if league in TIDY_ROUNDS else any(s0["winner"] == w and s0["loser"] == l and s0["round"] == x["round"] for s0 in series): continue
            series.append(dict(round=x["round"], no=order.index(x["group"]) + 1, winner=w, loser=l, ww=ww, lw=lw, src=x["src"]))

    cup_final = None
    if league in IHL:
        cup = os.path.join(F.CACHE, "league", F.F.fname("Turner Cup"))
        if os.path.isfile(cup):
            with open(cup, encoding="utf-8") as f:
                result = P.turner_finals(f.read()).get(y)
            if result:
                w, wl, l, ll, ww, lw = result
                cup_final = clubs.find(w, wl)
                finalist = clubs.find(l, ll)
                if cup_final and finalist:
                    bracket_final = next((x for x in series if P.round_stage(P.tidy_round(x["round"])) == 6), None)
                    if bracket_final is None:
                        series.append(dict(round="Turner Cup Final", no=None, winner=cup_final, loser=finalist, ww=ww, lw=lw, src="Turner Cup article"))
                        how = how or "Turner Cup article"
                    elif (bracket_final["ww"], bracket_final["lw"]) != (ww, lw):
                        unparsed.append(("final", f"Season article gives {bracket_final['ww']}–{bracket_final['lw']}; the Turner Cup article gives {ww}–{lw}"))

    if ohl or whl or qmjhl:
        if ohl and y == 1978:
            # The published bracket puts a three-team round robin into a two-slot template.
            series = [s for s in series if not (s["round"] == "Semifinals" and s["winner"] == "Niagara Falls Flyers")]
            for x in series:
                if {x["winner"], x["loser"]} == {"London Knights", "Windsor Spitfires"}:
                    x["round"] = "Quarterfinals (voided)"
        cup_title = "Gilles-Courteau Trophy" if qmjhl else "Ed Chynoweth Cup" if whl else "J. Ross Robertson Cup"
        round_title = ("President's Cup Final" if whl and y < 2007 or qmjhl and y < 2022
                       else cup_title + " Final")
        cup = os.path.join(F.CACHE, "league", F.F.fname(cup_title))
        with open(cup, encoding="utf-8") as f:
            result = (P.whl_finals(f.read()) if whl else P.trophy_finals(f.read(), "Games won" if qmjhl else "Series")).get(y)
        if result:
            w, wl, l, ll, ww, lw = result
            cup_final, finalist = clubs.find(w, wl), clubs.find(l, ll)
            if cup_final and finalist:
                matches = [s for s in series if {s["winner"], s["loser"]} == {cup_final, finalist}]
                final = next((s for s in reversed(matches) if P.round_stage(P.tidy_round(s["round"])) == 6), None)
                if final is None and len(matches) == 1 and not re.search(r"super\s*series|round.robin", matches[0]["round"], re.I):
                    final = matches[0]
                if final:
                    final["round"] = round_title
                    if (final["winner"], final["ww"], final["lw"]) != (cup_final, ww, lw):
                        if final["ww"] is not None:
                            unparsed.append(("final", f"Season result {final['winner']} {final['ww']}–{final['lw']}; trophy article {w} {ww}–{lw}"))
                        final.update(winner=cup_final, loser=finalist, ww=ww, lw=lw, src=cup_title)
                else:
                    series.append(dict(round=round_title, no=0, winner=cup_final, loser=finalist,
                                       ww=ww, lw=lw, src=cup_title,
                                       kind="default" if ww is None else "games won"))
            if not cup_final or not finalist:
                unparsed.append(("final", f"Club unmatched in trophy article: {w} / {l}"))

    if fphl:
        for row in fphl_seed("cup_series"):
            if int(row["season"]) == y:
                series.append(dict(round=row["round"], no=0, winner=row["winner"], loser=row["loser"],
                                   ww=int(row["wins"]), lw=int(row["losses"]),
                                   src=wiki_key(row["article_title"], row["revision_id"])))
        cup_title = F.LEAGUES[league][3]
        result = P.fphl_finals(F.F.save("league", cup_title)).get(y)
        if result:
            winner, wl, loser, ll, ww, lw = result
            cup_final, finalist = clubs.find(winner, wl), clubs.find(loser, ll)
            if cup_final and finalist:
                label = "Ignite Cup Final" if y == 2020 else "Commissioner's Cup Final"
                final = next((s for s in series if P.round_stage(P.tidy_round(s["round"])) == 6), None)
                if final is None:
                    series.append(dict(round=label, no=0, winner=cup_final, loser=finalist, ww=ww, lw=lw, src=cup_title))
                elif (final["winner"], final["loser"], final["ww"], final["lw"]) == (cup_final, finalist, ww, lw):
                    final["round"] = label
                else:
                    unparsed.append(("final", f"Season article gives {final['winner']} {final['ww']}–{final['lw']}; "
                                              f"league table gives {winner} {ww}–{lw}"))
            else:
                unparsed.append(("final", f"Club unmatched in league championship table: {winner} / {loser}"))

    if league in TIDY_ROUNDS:
        if ushl:
            for x in series:
                x["round"] = P.ushl_round(x["round"])
        if ohl or whl or qmjhl or sphl:
            for x in series:
                x["round"] = re.sub(r"\b(Semi|Quarter)[ -]Final", r"\1final", x["round"], flags=re.I)
        if whl:
            for x in series:
                x["round"] = re.sub(r"\b(semi|quarter)[ -]final", r"\1final", x["round"], flags=re.I)
        for x in series: x["round"] = P.tidy_round(x["round"])
        for x in series: x["round"] = " ".join(w[:1].upper() + w[1:] for w in x["round"].split())
        stages = {x["round"]: 0 if ushl and x["round"] == "Round Robin" else P.round_stage(x["round"]) for x in series}
        if ushl and y == 2006:
            stage_order = ("Opening Round", "Division Round Robin", "Semifinals", "Clark Cup Final")
            for x in series:
                x["no"] = stage_order.index(x["round"]) + 1
        elif whl and not br:
            names = list(dict.fromkeys(x["round"] for x in series if stages[x["round"]] != 6))
            for x in series:
                x["no"] = len(names) + 1 if stages[x["round"]] == 6 else names.index(x["round"]) + 1
        elif series and all(v is not None for v in stages.values()):
            rank = {v: i for i, v in enumerate(sorted(set(stages.values())), 1)}
            for x in series: x["no"] = rank[stages[x["round"]]]
        elif ohl or whl or qmjhl:
            names = list(dict.fromkeys(x["round"] for x in series))
            for x in series:
                if x["round"] == "Memorial Cup Host Super Series":
                    x["no"] = 0
                elif stages[x["round"]] == 6:
                    x["no"] = len(names)
                else:
                    x["no"] = names.index(x["round"]) + 1
        else:
            names = list(dict.fromkeys(x["round"].lower() for x in series))
            for x in series: x["no"] = names.index(x["round"].lower()) + 1

    # games the articles tabulate
    games = []
    for src_text in (ptext_x, text_x):
        g, gb = P.playoff_games(P.expand_sections(src_text, pages) if src_text else "", y)
        unparsed += [("games", b) for b in gb]
        for x in g:
            h, a = clubs.find(x["home"]), clubs.find(x["away"])
            if not h or not a:
                unparsed.append(("games", x["src"])); continue
            games.append(dict(x, home=h, away=a))
        if games: break
    if not games:
        for x in tg_games:
            h, a = clubs.find(x["home"]), clubs.find(x["away"])
            if not h or not a:
                unparsed.append(("games", x["src"])); continue
            games.append(dict(x, home=h, away=a))
    seen, uniq = set(), []
    for g in games:
        k = (g["date"], g["home"], g["away"], g["home_pts"], g["away_pts"])
        if k in seen: continue
        seen.add(k); uniq.append(g)
    games = uniq
    # a round the article calls a total-goals series, or one whose winner has more than 4 "wins", gives goals, not games won
    goal_lines = " ".join(ln.lower() for ln in text.splitlines() if re.search(r"total[- ]goals?", ln))
    for s in series:
        if "kind" in s:
            s["goals"] = s["kind"] != "games won"
            continue
        if ohl and s["ww"] > 4 and s["src"] == "bracket template":
            sweep = s["ww"] // 2 if s["lw"] == 0 and s["ww"] % 2 == 0 else None
            s.update(goals=True, kind="points", gw=s["ww"], gl=s["lw"], ww=sweep, lw=0 if sweep is not None else None)
            continue
        stated = s["round"].lower() in goal_lines and not (ohl or whl or qmjhl)
        s["goals"] = stated or s["ww"] > 4 and not (ohl or whl or qmjhl)
        s["kind"] = "total goals" if stated else "single game" if s["goals"] else "games won"
        if s["goals"]: s["gw"], s["gl"], s["ww"], s["lw"] = s["ww"], s["lw"], None, None
    # a series' games are kept only when they do not contradict its result (an article may list some of a series' games, never more wins than the series had)
    by_pair = {}
    for g in games:
        wnr = g["home"] if g["home_pts"] > g["away_pts"] else g["away"]
        d = by_pair.setdefault(frozenset((g["home"], g["away"])), {})
        d[wnr] = d.get(wnr, 0) + 1
    drop = set()
    for s in series:
        d = by_pair.get(frozenset((s["winner"], s["loser"])))
        if d and not s["goals"] and (d.get(s["winner"], 0) > s["ww"] or d.get(s["loser"], 0) > s["lw"]):
            drop.add(frozenset((s["winner"], s["loser"])))
            unparsed.append(("games", f"{s['winner']} v {s['loser']}: games add up to {d.get(s['winner'], 0)}-{d.get(s['loser'], 0)}, the series result is {s['ww']}-{s['lw']}: games left out"))
    games = [g for g in games if frozenset((g["home"], g["away"])) not in drop]
    for g in games:
        s = next((s for s in series if {s["winner"], s["loser"]} == {g["home"], g["away"]}), None)
        g["round"] = s["round"] if s else None


    cn, cl_ = P.champion_of(text)
    champ = clubs.find(cn, cl_) if cn else None
    basis = "the season article's infobox"
    last = max(series, key=lambda s: s["no"]) if series else None
    final = None
    if last:
        label = last["round"]
        if league in IHL:
            if P.round_stage(label) == 6: final = last["winner"]
        elif re.search(r"(calder|kelly|riley|president's) cup" + (r"|\bfinals?\b" if league in TIDY_ROUNDS else ""), label, re.I) and not re.search(r"division|conference|semi", label, re.I):
            final = last["winner"]
    if cup_final and (not champ or ohl or whl or qmjhl or fphl):
        champ, basis = cup_final, cup_title if ohl or whl or qmjhl or fphl else "the Turner Cup article"
    if not champ:
        ln, ll = listed_champions(league).get(y, (None, None))
        champ = clubs.find(ln, ll) if ln else None
        if champ: cl_, basis = ll, "SPHL article's President's Cup table" if sphl else "the league's list of seasons"
    if not champ and final:
        champ, basis = final, "the winner of the last playoff series"
    elif champ and final and final != champ and not ushl:
        print(f"   champion differs: {basis} {champ}, final series {final}")
        unparsed.append(("champion", f"{basis} names {champ}; the last playoff series was won by {final}"))
    if ushl:
        clark = next((s["winner"] for s in series if s["round"] == "Clark Cup Final"), None)
        champ, basis, regular_champions = ushl_titles(text, y, clubs, clark, unparsed)

    # checks: a league plays only itself, so wins = losses (+ nothing) and goals for = goals against
    sw, sl = sum(r.get("w") or 0 for r in std), sum(r.get("l") or 0 for r in std)
    gf, ga = sum(r.get("gf") or 0 for r in std), sum(r.get("ga") or 0 for r in std)
    flags = []
    sl += sum((r.get("otl") or 0) + (r.get("sol") or 0) for r in std)
    st = sum(r.get("t") or 0 for r in std)
    complete = std and not (fphl and any(r.get("gp") is None for r in teams))
    if complete and sw != sl and sw != sl + st: flags.append(f"wins {sw} != losses {sl}")
    if complete and gf != ga: flags.append(f"GF {gf} != GA {ga}")
    gw = {}
    for g in games:
        wnr = g["home"] if g["home_pts"] > g["away_pts"] else g["away"]
        key = frozenset((g["home"], g["away"]))
        gw.setdefault(key, {}); gw[key][wnr] = gw[key].get(wnr, 0) + 1
    for s in series:
        d = gw.get(frozenset((s["winner"], s["loser"])))
        if d and not s["goals"] and (d.get(s["winner"], 0), d.get(s["loser"], 0)) != (s["ww"], s["lw"]):
            flags.append(f"series {s['winner']} v {s['loser']}: bracket {s['ww']}-{s['lw']}, games {d.get(s['winner'], 0)}-{d.get(s['loser'], 0)}")
    dv = sorted({(r["conference"], r["division"]) for r in std}, key=str)
    print(f"{league} {y}: clubs={len(clubs.names)} standings={len(std)} divisions={len(dv)} series={len(series)} ({how}) games={len(games)} unparsed={len(unparsed)} champion={champ}"
          + (" FLAGS: " + "; ".join(flags) if flags else ""))
    for u in unparsed[:5]: print("   unparsed:", u)
    if dry: return

    source_key, season_extra = None, ()
    if fphl:
        metadata_path = os.path.join(F.CACHE, "fetched.json")
        revisions = {}
        if os.path.isfile(metadata_path):
            with open(metadata_path, encoding="utf-8") as source:
                revisions = json.load(source)
        source_key = wiki_key(page_title, revisions.get(page_title, {}).get("revid"))
        regular_name, regular_link = P.champion_of(text, "season_champs")
        regular = clubs.find(regular_name, regular_link)
        regular_key = source_key if regular else None
        if regular is None:
            printed = next((r for r in fphl_seed("regular_champion") if int(r["season"]) == y), None)
            if printed:
                regular = clubs.find(printed["champion"])
                regular_key = wiki_key(printed["article_title"], printed["revision_id"])
        regular_champions = [regular] if regular else None
        season_extra = (("article_source_key", q(source_key)), ("regular_champion_key", q(regular_key)))
    write_season(league, y, std, series, games, unparsed, champ, cl_, basis,
                 pt if ptext else None, basis_standing_date(text, sphl) if ohl or whl or qmjhl or sphl else None,
                 teams=teams, n_teams=len(clubs.names), regular_champions=regular_champions if ushl or fphl else None,
                 page_title=page_title, source_key=source_key, season_extra=season_extra)


def basis_standing_date(text, sphl=False):
    if sphl:
        snapshot = re.search(r"^===\s*(?:Final )?Standings\s*===\s*<small>As of ("
                             + P.MONTH_WORDS + r"\s+\d{1,2}),?\s+(\d{4})", text, re.I | re.M)
    else:
        snapshot = re.search(r"Standings as of (?:games through )?(" + P.MONTH_WORDS + r"\s+\d{1,2}),?\s+(\d{4})", text, re.I)
    if snapshot:
        date = P.DATE_RE.match(snapshot[1] + ", " + snapshot[2])
        month = next(v for k, v in P.MONTHS.items() if k.startswith(date[1].lower()[:3]))
        return f"{int(date[3]):04}-{month:02}-{int(date[2]):02}"
    return None


def run_nahl(y, text, dry):
    std, bad = P.parse_standings(text, nahl=True)
    # Some articles reproduce an overall and a divisional table. Keep both if published.
    std = list({(r["team"], r["division"]): r for r in std}.values())
    if not std:
        # The 2026–27 season table includes inactive clubs. The league article lists the current alignment.
        league_text = F.F.page("league", F.LEAGUES["nahl"][3])
        lineup = P.nahl_clubs(P.strip_comments(league_text), league_article=True) if y == 2026 else P.nahl_clubs(text)
        std = [dict(team=team, link=link, division=division, rank=None, conference=None, affiliation=None)
               for team, link, division, _arena, _city in lineup]
    clubs = Clubs(std, ohl=True)
    unparsed = [("standings", row) for row in bad]
    printed_count = P.intof(P.infobox_value(text, "no_of_teams") or "")
    if printed_count and printed_count != len(clubs.names):
        unparsed.append(("standings", f"The infobox gives {printed_count} teams; the tables list {len(clubs.names)}"))
    bracket, bad = P.nahl_bracket_series(text)
    unparsed.extend(("playoffs", row) for row in bad)
    series = {}
    rounds = {}
    aliases = {"USNTDP": "Team USA", "Team USA": "USNTDP"}
    if y == 1995: aliases["Gaylord Grizzlies"] = "Saginaw Gears"
    if y == 2009: aliases["Motor City Machine"] = "Motor City Metal Jackets"

    def add(label, number, team_a, team_b, wa, wb, source):
        rounds.setdefault(label, number)
        a = clubs.find(*team_a) or clubs.find(aliases.get(team_a[0]))
        b = clubs.find(*team_b) or clubs.find(aliases.get(team_b[0]))
        if not a or not b or a == b:
            unparsed.append(("playoffs", f"{label}: unmatched clubs {team_a[0]} / {team_b[0]}"))
            return
        key = label, tuple(sorted((a, b)))
        w, l, ww, lw = (a, b, wa, wb) if wa >= wb else (b, a, wb, wa)
        old = series.get(key)
        if old and (old["winner"], old["ww"], old["lw"]) != (w, ww, lw):
            unparsed.append(("playoffs", f"{label}: {w} v {l}: {source} gives {ww}–{lw}; {old['src']} gives {old['winner']} {old['ww']}–{old['lw']}"))
        series[key] = dict(round=label, no=rounds[label], winner=w, loser=l, ww=ww, lw=lw,
                           src=source, kind="games won")

    boxes, bad = P.block_series(text)
    unparsed.extend(("playoffs", row) for row in bad)
    for label, number, a, b, wa, wb in bracket:
        add(label, number, a, b, wa, wb, "bracket")
    for box in boxes:
        label = P.nahl_round(box["group"])
        if P.DATE_RE.match(box["round"]):
            label += " (Round Robin)"
        add(label, len(rounds) + 1, (box["team1"], None), (box["team2"], None),
            box["wins1"], box["wins2"], "game boxes")
    cn, cl = P.champion_of(text)
    champion = clubs.find(cn, cl)
    regular = clubs.find(P.infobox_value(text, "season_champs"))
    season_list = F.F.page("league", "List of NAHL seasons")
    listed = dict(P.nahl_regular_champions(season_list)).get(y)
    if listed and (listed_name := clubs.find(*listed)):
        if regular and listed_name != regular:
            unparsed.append(("regular champion", f"The infobox names {regular}; the season list names {listed_name}"))
        regular = listed_name
    if cn and cn.lower() not in ("none", "not awarded") and champion is None:
        unparsed.append(("champion", f"Unmatched Robertson Cup champion: {cn}"))
    if champion and not series:
        unparsed.append(("coverage", "The season article names the champion and supplies no playoff results"))
    print(f"nahl {y}: clubs={len(clubs.names)} standings={sum(r['rank'] is not None for r in std)} "
          f"series={len(series)} regular={regular} champion={champion} unparsed={len(unparsed)}")
    for row in unparsed: print("   unparsed:", row)
    if dry: return

    manifest = os.path.join(F.CACHE, "fetched-sources.json")
    revision = None
    if os.path.isfile(manifest):
        with open(manifest, encoding="utf-8") as f:
            revision = json.load(f).get(F.season_title("nahl", y), {}).get("revision_id")
    if revision is None:
        print(f"   no archived revision ID for {F.season_title('nahl', y)}")
    write_season("nahl", y, std, series.values(), [], unparsed, champion, cl, "season infobox",
                 revision=revision, regular_champions=[regular] if regular else None)


def write_season(league, y, std, series, games, unparsed, champ, cl_, basis,
                 playoffs_title=None, snapshot=None, teams=None, n_teams=None, regular_champions=None, revision=None,
                 page_title=None, source_key=None, season_extra=()):
    fphl = league == "fphl"
    out = ["begin;"] + [f"delete from {S}.{t} where league = {q(league)} and season = {y};" for t in ("season", "team_season", "game", "standing", "series", "unparsed")]
    out.append(f"insert into {S}.season (league, season, page_title, playoffs_title, teams, fetched_on, champion, champion_link, champion_basis{''.join(', ' + c for c, _ in season_extra)}) values "
               f"({q(league)}, {y}, {q(page_title or F.season_title(league, y))}, {q(playoffs_title)}, {len({r['team'] for r in std}) if n_teams is None else n_teams}, {q(F.RUN_DATE)}, {q(champ)}, {q(cl_)}, {q(basis if champ else None)}{''.join(', ' + v for _, v in season_extra)});")
    if league == "nahl" or regular_champions:
        winners = f"array[{', '.join(q(name) for name in regular_champions)}]" if regular_champions else "null"
        revision_sql = f"revision_id = {n(revision)}, " if league == "nahl" else ""
        out.append(f"update {S}.season set {revision_sql}regular_champions = {winners} where league = {q(league)} and season = {y};")
    seen_ts = set()
    for r in std if teams is None else teams:
        if r["team"] in seen_ts: continue
        seen_ts.add(r["team"])
        out.append(f"insert into {S}.team_season (league, season, team_name, link_title, affiliation, affiliation_links) values ({q(league)}, {y}, {q(r['team'])}, {q(r['link'])}, {q(r.get('affiliation'))}, {q(r.get('affiliation_links'))});")
    basis_standing = "standings table"
    if snapshot:
        basis_standing += f": as of {snapshot}"
    for r in std:
        basis = r.get("src", basis_standing) if r["rank"] is not None or fphl and r.get("gp") is not None else "group membership"
        if r.get("conference_order"):
            basis = "conference " + basis
        if not fphl:
            out.append("insert into %s.standing values (%s,%d,%s,%s,%s,%d,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s);" % (
                S, q(league), y, q(r["team"]), q(r["division"] or ("Overall" if league in IHL else "League")), q(r["conference"]), r["rank"] or 0, n(r.get("gp")), n(r.get("w")), n(r.get("l")), n(r.get("t")),
                n(r.get("otl")), n(r.get("sol")), n(r.get("pts")), n(r.get("gf")), n(r.get("ga")), q(r["link"]), q(r.get("affiliation")), q(basis)))
            continue
        columns = "league, season, team, division, conference, rank_in_table, gp, w, l, t, otl, sol, pts, gf, ga, link_title, affiliation, src"
        columns += ", regulation_wins, overtime_wins, shootout_wins, points_pct, printed_league_rank, article_source_key"
        values = [q(league), str(y), q(r["team"]), q(r["division"] or ("Overall" if league in IHL else "League")),
                  q(r["conference"]), str(r["rank"] or 0), *(n(r.get(k)) for k in ("gp", "w", "l", "t", "otl", "sol", "pts", "gf", "ga")),
                  q(r["link"]), q(r["affiliation"]), q(basis)]
        values += [*(n(r.get(k)) for k in ("rw", "otw", "sow", "pct", "league_rank")), q(r.get("source_key", source_key))]
        out.append(f"insert into {S}.standing ({columns}) values ({','.join(values)});")
    for s in series:
        out.append(f"insert into {S}.series values ({q(league)}, {y}, {q(s['round'])}, {n(s['no'])}, {q(s['winner'])}, {q(s['loser'])}, {n(s['ww'])}, {n(s['lw'])}, "
                   f"{n(s.get('gw'))}, {n(s.get('gl'))}, {q(s['kind'])}, {q(s['src'])}) on conflict do nothing;")
    seq = {}
    for g in games:
        k = (g["date"], g["home"], g["away"])
        seq[k] = seq.get(k, 0) + 1
        out.append("insert into %s.game values (%s,%d,'playoffs',%s,%s,%s,%s,%d,%d,%s,%s,%d);" % (
            S, q(league), y, q(str(g["date"])), q(g["round"]), q(g["home"]), q(g["away"]), g["home_pts"], g["away_pts"], "true" if g["overtime"] else "false",
            q(g["src"]), seq[k]))
    for page, txt in unparsed:
        out.append(f"insert into {S}.unparsed values ({q(league)}, {y}, {q(page)}, {q(txt)});")
    out.append("commit;")
    psql("\n".join(out) + "\n")


def memorial(y, finalists, eastern, dry=False, with_whl=False, with_qmjhl=False, with_bchl=False):
    """Load one national tournament in the same minor-hockey legacy tables."""
    files, text = F.fetch_memorial(y) if y not in (2020, 2021) else ([], "")
    if text is None:
        print(f"Memorial Cup {y}: no article")
        return
    if not dry and not NO_ARCHIVE: archive(f"wikipedia-hockey-minor/memorial/{y}", files)
    participants, results, bad = {}, {}, []
    champion = None
    if y not in (2020, 2021):
        entrants, a, b = finalists[y]
        raw_season = F.F.page("season", F.season_title("ohl", y - 1)) or ""
        if y <= 1974: raw_season = P.oha_season(raw_season, y - 1)
        ohl = Clubs(P.parse_standings(P.strip_comments(raw_season), ohl=True)[0], ohl=True)
        western = []
        if with_whl and y >= 1967:
            western_text = P.strip_comments(F.F.page("season", F.season_title("whl", y - 1)) or "")
            western = P.sports_table_standings(western_text) or P.parse_standings(western_text, whl=True)[0]
        whl = Clubs(western)
        whl_links = {r["team"]: r["link"] for r in western}
        quebec = []
        if with_qmjhl and y >= 1970:
            quebec_text = P.strip_comments(F.F.page("season", F.season_title("qmjhl", y - 1)) or "")
            quebec, _ = P.qmjhl_standings(quebec_text)
        qmjhl = Clubs(quebec)

        bchl = []
        if with_bchl and y in (1968, 1969):
            import bchl as B
            with B.SEED.open(encoding="utf-8") as source:
                bchl = [row for row in csv.DictReader(source)
                        if int(row["first_year"]) <= y - 1 <= int(row["last_year"])]

        def bc_club(link):
            matches = [row["display"] for row in bchl if link and lk(link) == lk(row["article_title"])]
            return matches[0] if len(matches) == 1 else None

        def ontario(name, link):
            if not link:
                return ohl.find(name)
            return ohl.by_link.get(lk(link)) or next((n for n in ohl.names if P.loose(n) == P.loose(name)), None)

        def western_club(name, link):
            if link:
                by_link = whl.by_link.get(lk(link))
                if by_link:
                    return by_link
            return next((n for n in whl.names if P.loose(n) == P.loose(name)), None)

        def quebec_club(name, link):
            spelling = P.QMJHL_TEAM_SPELLING.get(name, name)
            return qmjhl.by_link.get(lk(link)) or next((n for n in qmjhl.names if lk(n) == lk(spelling)), None)

        def entrant(name, link):
            # In a Memorial Cup record, the same franchise uses the name it wore in the Ontario table.
            club = ontario(name, link)
            if club:
                participants[club] = (link, "ohl", None)
                return club
            bc = bc_club(link)
            if bc:
                participants[bc] = (link, "bchl", link)
                return bc
            key = lk(link or name)
            existing = next((n for n, (t, _league, _link) in participants.items() if lk(t or n) == key), None)
            if existing:
                return existing
            if name not in participants or not participants[name][0]:
                west = western_club(name, link)
                q_team = quebec_club(name, link)
                if q_team:
                    participants[name] = (link, "qmjhl", q_team)
                else:
                    participants[name] = (link, "whl" if west else None, whl_links.get(west))
            return name

        for name, link in entrants: entrant(name, link)
        champion, runner = [entrant(*e) for e in entrants[:2]]
        if y < 1972:
            results[("Final", champion, runner)] = (a, b, None, None, "List of Memorial Cup champions")
            eastern_pair = set()
            result = eastern.get(y - 1)
            if result:
                w, wl, l, ll, ww, lw = result
                if ontario(w, wl) or ontario(l, ll) or quebec_club(w, wl) or quebec_club(l, ll):
                    ew, el = entrant(w, wl), entrant(l, ll)
                    eastern_pair = {ew, el}
                    wins = (None, None, ww, lw) if y == 1934 else (ww, lw, None, None)
                    results[("Eastern Final", ew, el)] = (*wins, "George Richardson Memorial Trophy")
                    if y == 1957:
                        bad.append("Eastern final: trophy table gives four wins to one with a tie; tournament article lists four wins and a tie")
            for rd, ta, la, wa, tb, lb, wb in P.bracket_series(P.strip_comments(text), marked_ties=True)[0]:
                if not (ontario(ta, la) or ontario(tb, lb) or western_club(ta, la) or western_club(tb, lb)
                        or quebec_club(ta, la) or quebec_club(tb, lb) or bc_club(la) or bc_club(lb)):
                    continue
                a_team, b_team = entrant(ta, la), entrant(tb, lb)
                if {a_team, b_team} in ({champion, runner}, eastern_pair): continue
                tw, tl, ww, lw = (a_team, b_team, wa, wb) if wa >= wb else (b_team, a_team, wb, wa)
                results[(rd, tw, tl)] = (ww, lw, None, None, f"{y} Memorial Cup playoff tree")
        else:
            clubs = Clubs([dict(team=name, link=link) for name, (link, _league, _link) in participants.items()])
            games = P.memorial_games(P.strip_comments(text))
            series = {}
            for i, (rd, (ta, la), (tb, lb), ga, gb) in enumerate(games):
                if i + 1 == len(games):
                    round_name = "Final"
                elif re.search(r"semi", rd, re.I) or i + 2 == len(games) and rd == "Playoff round":
                    round_name = "Semifinal"
                elif re.search(r"tie.break", rd, re.I) or rd == "Playoff round":
                    round_name = "Tiebreaker"
                else:
                    round_name = "Round Robin"
                w = clubs.find(ta, la) or clubs.find(ta.replace(" Junior ", " Jr. "), la)
                l = clubs.find(tb, lb) or clubs.find(tb.replace(" Junior ", " Jr. "), lb)
                if not w or not l or w == l:
                    bad.append(f"{round_name}: {ta} {ga}–{gb} {tb}")
                    continue
                teams = tuple(sorted((w, l)))
                tally = series.setdefault((round_name, teams), [0, 0, 0, 0])
                win, lose = teams.index(w), teams.index(l)
                if ga > gb: tally[win] += 1
                tally[2 + win] += ga
                tally[2 + lose] += gb
            for (rd, (a_team, b_team)), (wa, wb, ga, gb) in series.items():
                w, l, ww, lw, gw, gl = (a_team, b_team, wa, wb, ga, gb) if wa >= wb else (b_team, a_team, wb, wa, gb, ga)
                results[(rd, w, l)] = (ww, lw, gw, gl, f"{y} Memorial Cup game results")
            game_final = results.get(("Final", champion, runner))
            if not game_final or game_final[2:4] != (a, b):
                what = f"the tournament article gives {game_final[2]}–{game_final[3]}" if game_final else "the game boxes do not give the same finalists"
                bad.append(f"Final: champions list gives {champion} {a}–{b} {runner}; {what}")
            if not game_final:
                results = {key: value for key, value in results.items() if key[0] != "Final"}
                results[("Final", champion, runner)] = (1, 0, a, b, "List of Memorial Cup champions")

    print(f"memorial {y}: entrants={len(participants)} series={len(results)} champion={champion} unresolved={len(bad)}")
    for issue in bad: print("   unparsed:", issue)
    if dry: return
    yr = y - 1
    out = ["begin;"] + [f"delete from {S}.{table} where league='memorial' and season={yr};"
                        for table in ("season", "team_season", "series", "unparsed")]
    out.append(f"insert into {S}.season (league, season, page_title, teams, fetched_on, champion, champion_basis) values "
               f"('memorial',{yr},{q(f'{y} Memorial Cup')},{len(participants)},{q(F.RUN_DATE)},{q(champion)},"
               f"{q('List of Memorial Cup champions' if champion else None)});")
    for name, (link, league, club_link) in participants.items():
        out.append(f"insert into {S}.team_season (league,season,team_name,link_title,affiliation,affiliation_links) "
                   f"values ('memorial',{yr},{q(name)},{q(link)},{q(league)},{q(club_link)});")
    stages = {"Round Robin": 1, "Tiebreaker": 2, "Semifinal": 3, "Final": 4}
    if y < 1972:
        rounds = dict.fromkeys(rd for rd, _w, _l in results if rd not in ("Final", "Eastern Final"))
        stages = {rd: i for i, rd in enumerate((*rounds, "Eastern Final", "Final"), 1)}
    for (rd, w, l), (ww, lw, goals_w, goals_l, src) in results.items():
        basis = "total goals" if ww is None else "games won"
        out.append(f"insert into {S}.series values ('memorial',{yr},{q(rd)},{stages.get(rd, 2)},{q(w)},{q(l)},"
                   f"{n(ww)},{n(lw)},{n(goals_w)},{n(goals_l)},{q(basis)},{q(src)});")
    for issue in bad:
        out.append(f"insert into {S}.unparsed values ('memorial',{yr},'results',{q(issue)});")
    psql("\n".join(out + ["commit;"]) + "\n")


def bchl(years, dry):
    import bchl as B

    if not F.F.OFFLINE:
        raise RuntimeError("Replay BCHL from the archived club, season and national cache with HOCKEY_MINOR_OFFLINE=1")
    league_article = F.F.page("league", F.LEAGUES["bchl"][3])
    if not league_article:
        raise RuntimeError("The BCHL league article is missing")
    cup_article = F.F.page("league", "Centennial Cup")
    if not cup_article:
        raise RuntimeError("The Centennial Cup article is missing")
    root = Path(F.CACHE)
    for folder in ("clubs", "history", "revisions", "national"):
        if not any((root / folder).glob("*.json")):
            raise FileNotFoundError(f"The BCHL source cache has no {folder} responses")
    if not dry and not NO_ARCHIVE:
        archive(f"wikipedia-hockey-minor/bchl/{F.RUN_DATE}",
                sorted(p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()))
    selected = [(year, F.season_title("bchl", year)) for year in years]
    regular_seasons = {}
    for year, teams, page, standings, series, champ, regular, issues in B.season_rows(F.CACHE, league_article, Clubs, selected):
        regular_seasons[year] = teams
        revisions = page["revisions"][0] if page else {}
        reg = "array[" + ", ".join(q(name) for name in regular) + "]::text[]" if regular else "null"
        print(f"bchl {year}: clubs={len(teams)} standings={len(standings)} series={len(series)} "
              f"champion={champ} regular={', '.join(regular)} issues={len(issues)}")
        if dry:
            continue
        out = ["begin;"]
        out.extend(f"delete from {S}.{table} where league='bchl' and season={year};"
                   for table in ("season", "team_season", "standing", "series", "unparsed"))
        out.append(f"insert into {S}.season (league, season, page_title, teams, fetched_on, champion, champion_basis, "
                   f"regular_champions, revision_id) values ('bchl', {year}, {q(page['title'] if page else F.LEAGUES['bchl'][3])}, "
                   f"{len(teams)}, {q(F.RUN_DATE)}, {q(champ)}, {q(F.LEAGUES['bchl'][3] if champ else None)}, {reg}, {n(revisions.get('revid'))});")
        for team, (link, _, _) in teams.items():
            out.append(f"insert into {S}.team_season (league, season, team_name, link_title) values ('bchl', {year}, {q(team)}, {q(link)});")
        for team, row in standings.items():
            values = ", ".join(n(row.get(key)) for key in ("gp", "w", "l", "t", "otl", "sol", "pts", "gf", "ga"))
            out.append(f"insert into {S}.standing (league, season, team, division, conference, rank_in_table, gp, w, l, t, otl, sol, pts, gf, ga, link_title, src) "
                       f"values ('bchl', {year}, {q(team)}, {q(row['division'])}, {q(row['conference'])}, {row['rank']}, "
                       f"{values}, {q(row['link'])}, {q(row['src'])});")
        for label, rnd, w, l, ww, lw, source, kind in series.values():
            out.append(f"insert into {S}.series (league, season, round_name, round_no, winner, loser, winner_wins, loser_wins, format, src) "
                       f"values ('bchl', {year}, {q(label)}, {n(rnd)}, {q(w)}, {q(l)}, {n(ww)}, {n(lw)}, {q(kind)}, {q(source)});")
        for kind, issue in issues:
            out.append(f"insert into {S}.unparsed values ('bchl', {year}, {q(kind)}, {q(issue)});")
        psql("\n".join(out + ["commit;", ""]))

    for year, page, teams, entrants, champ, finalist, ww, lw in B.national_rows(F.CACHE, cup_article, Clubs, regular_seasons):
        revision = page["revisions"][0]["revid"]
        print(f"centennial {year}: BCHL entrants={', '.join(sorted(entrants))}; champion={champ}")
        if dry:
            continue
        out = ["begin;"]
        out.extend(f"delete from {S}.{table} where league='centennial' and season={year};"
                   for table in ("season", "team_season", "series"))
        out.append(f"insert into {S}.season (league, season, page_title, teams, fetched_on, champion, champion_basis, revision_id) "
                   f"values ('centennial', {year}, {q(page['title'])}, {len(teams)}, {q(F.RUN_DATE)}, "
                   f"{q(champ)}, 'Centennial Cup', {revision});")
        for team, link in teams.items():
            out.append(f"insert into {S}.team_season (league, season, team_name, link_title, affiliation) "
                       f"values ('centennial', {year}, {q(team)}, {q(link)}, {q('bchl' if team in entrants else None)});")
        out.append(f"insert into {S}.series (league, season, round_name, round_no, winner, loser, winner_wins, loser_wins, src) "
                   f"values ('centennial', {year}, 'Final', 6, {q(champ)}, {q(finalist)}, {ww}, {lw}, 'Centennial Cup');")
        psql("\n".join(out + ["commit;", ""]))


def sjhl_seasons(years, dry):
    """Load one SJHL season at a time from the archived revisions and club eras."""
    import sjhl

    for data in sjhl.seasons(F.CACHE):
        y, page = data['year'], data['page']
        if years and y not in years:
            continue
        print(f"sjhl {y}: clubs={len(data['clubs'])} standings={len(data['standings'])} series={len(data['series'])} "
              f"champion={data['champion']} regular={data['regular_champions']} issues={len(data['issues'])}")
        if dry:
            continue
        out = ["begin;"] + [f"delete from {S}.{t} where league='sjhl' and season={y};"
                            for t in ('season', 'team_season', 'standing', 'series', 'unparsed')]
        regular = ', '.join(q(name) for name in data['regular_champions'])
        out.append(f"insert into {S}.season (league, season, page_title, teams, fetched_on, champion, champion_basis, "
                   f"regular_champions, revision_id) values ('sjhl', {y}, {q(page['title'])}, {len(data['clubs'])}, {q(F.RUN_DATE)}, "
                   f"{q(data['champion'])}, {q(data['champion_source'])}, array[{regular}]::text[], {page['revid']});")
        for club in data['clubs']:
            out.append(f"insert into {S}.team_season (league, season, team_name, link_title) "
                       f"values ('sjhl', {y}, {q(club['name'])}, {q(club['article'])});")
        for team, (stats, places, citation) in sorted(data['standings'].items()):
            for division, rank in sorted((places or {'Overall': 0}).items()):
                values = ', '.join(n(stats.get(key)) for key in ('gp', 'w', 'l', 't', 'otl', 'sol', 'pts', 'gf', 'ga'))
                out.append(f"insert into {S}.standing (league, season, team, division, rank_in_table, gp, w, l, t, otl, sol, pts, gf, ga, src) "
                           f"values ('sjhl', {y}, {q(team)}, {q(division)}, {rank}, {values}, {q(citation)});")
        for name, division in sorted(data['group_membership'].items()):
            out.append(f"insert into {S}.standing (league, season, team, division, rank_in_table, src) "
                       f"values ('sjhl', {y}, {q(name)}, {q(division)}, 0, 'group membership');")
        for label, number, a, b, a_wins, b_wins, kind, citation in data['series']:
            out.append(f"insert into {S}.series (league, season, round_name, round_no, winner, loser, winner_wins, loser_wins, format, src) "
                       f"values ('sjhl', {y}, {q(label)}, {n(number)}, {q(a)}, {q(b)}, {n(a_wins)}, {n(b_wins)}, {q(kind)}, {q(citation)});")
        for category, issue in sorted(set(data['issues'])):
            out.append(f"insert into {S}.unparsed values ('sjhl', {y}, {q(category)}, {q(issue)});")
        psql("\n".join([*out, 'commit;', '']))


def extras(dry):
    d = os.path.join(F.CACHE, "league")
    if not os.path.isdir(d): return
    files = [f"league/{f}" for f in sorted(os.listdir(d)) if not open(os.path.join(d, f), encoding="utf-8").read(40).startswith("#MISSING")]
    print("league", len(files), "files")
    if not dry and not NO_ARCHIVE: archive("wikipedia-hockey-minor", files)


def main(args):
    if args.extras:
        extras(args.dry)
    elif args.league == "bchl":
        bchl(args.years or F.years("bchl"), args.dry)
    elif args.league == "sjhl":
        if not (args.dry or NO_ARCHIVE):
            raise SystemExit("Archive the SJHL source before loading and pass --no-archive or --sql-out")
        sjhl_seasons(args.years, args.dry)
    elif args.league in ("mjhl", "centennial-mjhl"):
        import mjhl
        if not args.dry and not args.sql_out:
            raise SystemExit("MJHL reads an archived MediaWiki cache. Use --sql-out or --dry.")
        load = mjhl.load if args.league == "mjhl" else mjhl.load_centennial
        load(F.CACHE, F.RUN_DATE, psql, args.dry, args.years)
    elif args.league in ("ojhl", "ojhlcchl"):
        import ojhl
        if not args.dry and not args.sql_out:
            raise SystemExit("Ontario junior source replay requires --sql-out FILE or --dry")
        ojhl.seasons(args.league, args.years or F.years(args.league), args.dry, psql, q)
    elif args.league in ("cchl", "cchl-national"):
        import cchl
        if not (args.dry or args.sql_out):
            raise SystemExit("CCHL requires --sql-out or --dry; archive the revision cache separately")
        if args.league == "cchl-national":
            cchl.load_national(Path(F.CACHE), F.RUN_DATE, args.years, args.dry, S, q, psql)
        else:
            cchl.load_league(Path(F.CACHE), F.RUN_DATE, args.years or range(1961, 2027), args.dry, S, q, n, psql)
    elif args.league in ("mhl", "centennial-mhl"):
        import mhl
        if not (args.dry or args.sql_out):
            raise SystemExit("MHL reads an archived MediaWiki cache. Use --sql-out or --dry.")
        load = mhl.load if args.league == "mhl" else mhl.load_centennial
        load(F.CACHE, F.RUN_DATE, psql, args.dry, args.years)
    elif args.league == "memorial":
        text = F.F.page("league", "List of Memorial Cup champions")
        finalists = P.memorial_finalists(P.strip_comments(text))
        text = F.F.page("league", "George Richardson Memorial Trophy")
        eastern = P.trophy_finals(text, "Total") | P.trophy_finals(text)
        for y in args.years or range(1934, 2027):
            memorial(y, finalists, eastern, args.dry, with_whl=args.with_whl, with_qmjhl=args.with_qmjhl, with_bchl=args.with_bchl)
    elif args.league == "ajhl":
        from ajhl import run as run_ajhl
        run_ajhl(F.CACHE, args.years, args.dry, write_season)
    elif args.league == "centennial-ajhl":
        from centennial import load_centennial
        load_centennial(F.CACHE, args.years, args.dry, write_season)
    else:
        F.fetch_league(args.league)
        for y in args.years or F.years(args.league):
            run(args.league, y, args.dry)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--extras", action="store_true")
    cli.add_argument("--dry", action="store_true")
    cli.add_argument("--no-archive", action="store_true")
    cli.add_argument("--with-bchl", action="store_true", help="include BCHL teams in the 1968 and 1969 Memorial Cup playdowns")
    cli.add_argument("--with-whl", action="store_true", help="include WHL sources when parsing the Memorial Cup")
    cli.add_argument("--with-qmjhl", action="store_true", help="include QMJHL sources when parsing the Memorial Cup")
    cli.add_argument("--sql-out", type=argparse.FileType("w"))
    cli.add_argument("league", nargs="?", choices=(*F.LEAGUES, "memorial", "ajhl", "centennial-ajhl", "sjhl", "mjhl", "centennial-mjhl", "cchl", "cchl-national", "mhl", "centennial-mhl"))
    cli.add_argument("years", nargs="*", type=int)
    args = cli.parse_intermixed_args()
    if not args.extras and not args.league: cli.error("choose a league or --extras")
    if args.league in ("ajhl", "centennial-ajhl") and not (args.dry or args.sql_out):
        cli.error("AJHL replay requires --dry or --sql-out")
    if args.sql_out:
        NO_ARCHIVE = True
        psql = args.sql_out.write
    main(args)
