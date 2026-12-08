"""Maritime junior hockey from archived English Wikipedia revisions."""
import csv
import json
import re
from pathlib import Path

import parse as P
from mjhl import LEGACY, ROOT, club_name, clubs_by_year, cup_entrants, cup_finalists, literal, reset_season, source, table_markup

LEAGUE = "Maritime Junior Hockey League"
FIRST_SEASON = 1967
LAST_SEASON = 2026


def archive_pages(directory):
    pages = {}
    for name in ("league", "seasons", "clubs", "centennial"):
        with (Path(directory) / (name + ".json")).open(encoding="utf-8") as stream:
            pages.update({title: record for title, record in json.load(stream).items() if not record["missing"]})
    return pages


def club_eras():
    with (ROOT / "db/seed/hockey_mhl_club.csv").open(encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))


def league_finals(text):
    """The league table marks its winner in bold, regardless of the finalist's column."""
    section = re.split(r"^==\s*League champions\s*==\s*$", text, flags=re.M)[1]
    section = re.split(r"^==[^=]", section, maxsplit=1, flags=re.M)[0]
    finals = {}
    for _, _, table in P.leaf_tables(section):
        trophy = None
        for kind, cells in P.rows_of(table)[1]:
            if len(cells) == 1:
                trophy = P.clean(cells[0]).removesuffix(" Champions")
            if kind != "d" or len(cells) < 2 or not re.fullmatch(r"[0-9]{4}", P.clean(cells[0])):
                continue
            year = int(P.clean(cells[0])) - 1
            if "Cancelled" in cells[1]:
                finals[year] = trophy, "", "", None, None
                continue
            a, b = (cells + ["", ""])[1:3]
            score = re.fullmatch(r"(\d+)\s*[–-]\s*(\d+)", P.clean(cells[3])) if len(cells) > 3 else None
            winner, other = (b, a) if "'''" in b else (a, b)
            wins, losses = (max(map(int, score.groups())), min(map(int, score.groups()))) if score else (None, None)
            finals[year] = trophy, P.clean(winner), P.clean(other), wins, losses
    return finals


def team(clubs, name, link=None):
    clean = re.sub(r"^(?:[xyz]{1,3})\s*[-–]\s*", "", name, flags=re.I)
    return club_name(clubs, clean, link) or P.P.match_name(clean, clubs)


def regular_tables(text):
    """Some tables render the first header as a data cell before explicit statistic headers."""
    section = re.split(r"^==\s*(?:Post-season|.*Playoffs?|.*Playoff bracket)\s*==", text, maxsplit=1, flags=re.M | re.I)[0]
    section = re.sub(r"^\|(?=[^\n]*'''[^'\n]+ Division'''\s*$)", "!", table_markup(section), flags=re.M)
    rows, bad = P.parse_standings(section, v2=True, mjhl=True)
    # The 2024–25 OTW and SOW columns are subsets of W. Legacy/core already have columns for them.
    extras = {}
    for _, _, body in P.leaf_tables(section):
        _, cells = P.rows_of(body)
        headings = next(([P.clean(x).upper().replace(".", "") for x in values]
                         for kind, values in cells if kind == "h"), [])
        if not {"W", "L"}.issubset(headings):
            continue
        i = headings.index("TEAM") if "TEAM" in headings else 0
        for kind, values in cells:
            if kind != "d" or len(values) < len(headings):
                continue
            name, link, _ = P.team_of(values[i])
            entry = {key: P.clean(values[headings.index(col)]) for col, key in (("OTW", "otw"), ("SOW", "sow"), ("PCT", "pct"))
                     if col in headings}
            extras[(name, link)] = entry
    for row in rows:
        extra = extras.get((row["team"], row["link"]), {})
        for key in ("otw", "sow"):
            row[key] = int(extra[key]) if extra.get(key, "").isdecimal() else None
        pct = extra.get("pct", "")
        row["pct"] = pct if re.fullmatch(r"(?:0?\.\d+|1(?:\.0+)?|0)", pct) else None
    return rows, bad


def history_records(text):
    """Read the club's dated record, allowing a two-row statistics header."""
    text = re.split(r"^==\s*(?:Fred Page Cup|National|Centennial Cup)", text, maxsplit=1, flags=re.M | re.I)[0]
    for _, _, body in P.leaf_tables(table_markup(text)):
        _, rows = P.rows_of(body)
        fields = []
        playoff_fields = []
        for _, cells in rows:
            clean = [P.clean(re.sub(r"\{\{abbr\|([^|{}]+)\|[^{}]*\}\}", r"\1", c, flags=re.I)).strip()
                     for c in cells]
            if not clean:
                continue
            year = re.match(r"^(\d{4})[-–]\d{2,4}\b", clean[0])
            if not year:
                headers = [value.upper().strip(".") for value in clean]
                if headers[0] in {"SEASON", "SEASONS"}:
                    fields = headers
                    playoff_fields = [v for v in headers if re.search(r"ROUND|FINAL", v)]
                elif fields and "GP" in headers and not any(fields[1:8]):
                    fields = [fields[0], *headers, *[value for value in fields[1:] if value]]
                continue
            if playoff_fields and not ({"W", "WON"} & set(fields)):
                yield int(year[1]), {}, "", [(" ".join((label, cell)), True) for label, cell in zip(fields[1:], cells[1:])]
                continue
            if len(clean) < 5:
                continue
            stats = {}
            for label, value in zip(fields, clean):
                key = P.COLS.get(label) or {"GAMES": "gp", "WON": "w", "LOST": "l", "TIE": "t", "GOALS FOR": "gf",
                                             "GOALS AGAINST": "ga", "OTL/ SOL": "otl", "OTL/SOL": "otl"}.get(label)
                if key:
                    stats[key] = int(value) if value.isdecimal() else None
            if not all(stats.get(key) is not None for key in ("gp", "w", "l")):
                continue
            finish = " ".join(value for label, value in zip(fields, clean) if label == "DIVISION" or label.startswith(
                ("RESULT", "STANDING", "REGULAR SEASON")))
            if re.search(r"\b(?:IJHL|SNBJHL|ABJHL|APCJBHL|NSJHL|NSJBHL|NBJHL|NBJBHL)\b", finish, re.I):
                continue
            playoffs = [(cell, False) for label, cell in zip(fields, cells) if label in ("PLAYOFFS", "POSTSEASON", "POST-SEASON")]
            yield int(year[1]), stats, finish, playoffs


RANK = re.compile(r"\b(\d+)\s*(?:st|nd|rd|th)(?:\s+of\s+\d+)?\s*(?:in\s+)?(?:the\s+)?"
                  r"(overall|MVJHL|MVJBHL|MJAHL|MHL|(?:Eastlink )?(?:North|South)|Maurice Bent|Roger Meek)", re.I)


def history_place(finish):
    overall = division = None
    for rank, group in RANK.findall(finish):
        if group.lower() in {"overall", "mvjhl", "mvjbhl", "mjahl", "mhl"}:
            overall = int(rank)
        else:
            division = group.title() + " Division", int(rank)
    if division is None and (named := re.match(r"(Roger Meek|Maurice Bent|Eastlink North|Eastlink South)\b", finish, re.I)):
        if ranked := re.search(r"\b(\d+)(?:st|nd|rd|th)\b", finish):
            division = named[1].title() + " Division", int(ranked[1])
    return overall, division


def stage(label):
    if re.search(r"mini.series|prelim|elimination|play.in", label, re.I):
        return 2, "Preliminary round"
    if re.search(r"quarter|div(?:ision)?\.? semi|^Round 1$", label, re.I):
        return 4, "Quarterfinal"
    if re.search(r"semi|div(?:ision)?\.? final|^Round 2$", label, re.I):
        return 5, "Semifinal"
    if re.search(r"final|^Round 3$", label, re.I):
        return 6, "Final"
    return 1, "Playoffs"


def season_series(text, year):
    # The annual articles sometimes embed a second bracket for the regional or national tournament.
    text = re.split(r"^==\s*(?:\[\[)?(?:Fred Page Cup|Centennial Cup|National championship)", text, maxsplit=1, flags=re.M | re.I)[0]
    brackets, _ = P.bracket_series(text, marked_ties=True)
    for label, first, first_link, a, second, second_link, b in brackets:
        yield stage(label), first, second, a, b, first_link, second_link
    for match in re.finditer(r"^===\s*(Quarterfinal|Semifinal|Final):[^\n]+===\s*\n(.*?)(?=^==|\Z)", text, re.M | re.S):
        dated = re.sub(r"(\|date\d+\s*=\s*)(\d{1,2}) ([A-Za-z]+)", r"\1\3 \2", match[2])
        games, _ = P.playoff_games(dated, year)
        if not games:
            continue
        teams = sorted({g["home"] for g in games} | {g["away"] for g in games})
        if len(teams) != 2:
            continue
        counts = dict.fromkeys(teams, 0)
        for g in games:
            if g["home_pts"] != g["away_pts"]:
                counts[g["home"] if g["home_pts"] > g["away_pts"] else g["away"]] += 1
        yield stage(match[1]), *teams, *counts.values(), None, None


# The older club tables print either "Won … 4–2 (Opponent)" or "Won … against Opponent (4:2)".
RESULT = re.compile(r"\b(Won|Lost)\s+(.+?)\s*(?:(\d+)[–:-](\d+)\s*[, (]+([^)}<]+)|"
                    r"against\s+(.+?)\s*\((\d+)\s*[–:-]\s*(\d+))", re.I)


def history_series(cell, table):
    if table:
        label = re.split(r"\d+\s*[-–]", cell, maxsplit=1)[0].strip()
        if match := re.search(r"(\d+)\s*[-–]\s*(\d+)\s+(.+)", P.clean(cell)):
            yield stage(label), int(match[1]), int(match[2]), match[3], None
        return
    for chunk in re.split(r"<br\s*/?>|(?=\b(?:Won|Lost)\s)", cell, flags=re.I):
        plain = P.clean(chunk)
        if match := RESULT.search(plain):
            outcome, label, a, b, opponent, alternative, c, d = match.groups()
            high, low = sorted((int(a or c), int(b or d)), reverse=True)
            own, other = (high, low) if outcome.lower() == "won" else (low, high)
            yield stage(label), own, other, (opponent or alternative).strip(), P.team_of(chunk)[1]


def competition(year, record, league, pages, clubs, final):
    trophy, winner_name, runner_name, wins, losses = final
    champion, runner = (team(clubs, name) if name else None for name in (winner_name, runner_name))
    if (winner_name and not champion) or (runner_name and not runner):
        raise ValueError(f"{year}: no franchise for league finalist {winner_name} / {runner_name}")
    standings, series, issues = {}, {}, set()
    regular = {}
    text = P.strip_comments(record["text"]) if record != league else ""
    rows, bad = regular_tables(text)
    issues.update(("standings", name) for name in bad)
    for row in rows:
        name = team(clubs, row["team"], row["link"])
        if name:
            standings[name] = row, source(record)
        else:
            issues.add(("standings", "Unmatched club: " + row["team"]))
    if re.search(r"\bz\s*[-=]\s*clinched\s+(?:league|first)", text, re.I):
        marked = re.compile(r"(?:^|\|)\s*(?:xy)?z\s*[-–]\s*([^\]|\n]+)", re.I)
        standings_text = re.split(r"^==.*(?:playoff|post-season)", text, maxsplit=1, flags=re.M | re.I)[0]
        for line in standings_text.splitlines():
            if not line.startswith("|") or not marked.search(line):
                continue
            matches = re.findall(r"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]", line)
            if len(matches) == 1:
                link, label = matches[0]
                if name := team(clubs, label or link, link):
                    regular[name] = source(record)


    def add(round_, first, second, a, b, citation, fallback=False):
        if not first or not second or first == second:
            return
        if a is not None and b is not None and a < b:
            first, second, a, b = second, first, b, a
        if (first, second) == (champion, runner):
            round_ = (6, "Final")
        if round_[0] == 6 and champion and first != champion:
            issues.add(("playoffs", f"Conflicting final winner for {first} vs {second}; {citation}"))
            return
        pair = tuple(sorted((first, second)))
        old = series.get(pair)
        if old and old[3] is not None:
            if a is not None and (first, second, a, b) != old[1:5]:
                issues.add(("playoffs", f"{first} vs {second}: {a}–{b} at {citation}; {old[3]}–{old[4]} at {old[5]}"))
            return
        if not old or a is not None or not fallback:
            series[pair] = round_, first, second, a, b, citation

    for round_, a, b, x, y, la, lb in season_series(text, year):
        first, second = team(clubs, a, la), team(clubs, b, lb)
        if not first or not second:
            issues.add(("playoffs", f"Unmatched matchup: {a} vs {b}"))
            continue
        add(round_, first, second, x, y, source(record))
    if champion and runner:
        add((6, "Final"), champion, runner, wins, losses, source(league))

    have_season_series = any(citation != source(league) for *_, citation in series.values())
    for name, era in clubs.items():
        article = pages.get(era["article"])
        if not article or article == league:
            continue
        for yr, stats, finish, playoffs in history_records(P.strip_comments(article["text"])):
            if yr != year:
                continue
            overall, div = history_place(finish)
            if stats and name not in standings:
                division, rank = div or ("Overall", overall or 0)
                standings[name] = dict(stats, division=division, rank=rank, league_rank=overall), source(article)
            elif stats and overall:
                fields = standings[name][0]
                if "league_rank" not in fields:
                    fields.update(league_rank=overall, rank_source=source(article))
            if overall == 1:
                regular.setdefault(name, source(article))
            if have_season_series:
                continue
            for cell, table in playoffs:
                for round_, x, y, opponent, link in history_series(cell, table):
                    if other := team(clubs, opponent, link):
                        if year == 2020 and round_[0] == 5:
                            round_ = (5, "North Division Final")
                        add(round_, name, other, x, y, source(article), fallback=True)
    if year == 2008:
        # With no annual MHL article, the club history supplies the two sweeps
        # and the national tournament article supplies the explicit best-record claim.
        capitals = pages["Summerside Western Capitals"]
        prose = re.search(r"In the 2008–09 season[^\n]+?defeat the (.+?) in (\d+) game sweeps", capitals["text"])
        if prose:
            opponents = re.findall(r"\[\[([^\]|]+)\]\]", prose[1])
            if len(opponents) == 2:
                for label, opponent in zip(("Quarterfinal", "Semifinal"), opponents):
                    add(stage(label), "Summerside Western Capitals", team(clubs, opponent), int(prose[2]), 0, source(capitals))
        national = pages.get("2009 Royal Bank Cup")
        if national and re.search(r"Capitals finished the 2008-09 regular season with the best record", national["text"]):
            regular["Summerside Western Capitals"] = source(national)
    if year == LAST_SEASON and not standings:
        league_headings = P.headings(league["text"])
        for start, _, body in P.leaf_tables(league["text"]):
            if P.heading_path(league_headings, start) != ["Teams"]:
                continue
            division = None
            for _, cells in P.rows_of(body)[1]:
                label = P.clean(cells[0])
                if len(cells) == 1 and re.fullmatch(r".+ Division", label, re.I):
                    division = label
                elif division and len(cells) == 4 and (name := club_name(clubs, label, P.team_of(cells[0])[1])):
                    standings[name] = dict(division=division, rank=0), source(league)
    if len(regular) > 1:
        issues.add(("standings", "Conflicting first-overall claims: " + ", ".join(sorted(regular))))
        regular.clear()
    return trophy, champion, regular, standings, series, issues


def load(directory, fetched_on, write, dry=False, years=()):
    pages = archive_pages(directory)
    eras = club_eras()
    league = pages[LEAGUE]
    finals = league_finals(P.strip_comments(league["text"]))
    for year in years or range(FIRST_SEASON, LAST_SEASON + 1):
        title = f"{year}–{str(year + 1)[-2:]} MHL season"
        record = pages.get(title)
        if not record or record["resolved"] != title:
            record = league
        clubs = clubs_by_year(eras, year)
        trophy, champion, regular, standings, series, issues = competition(
            year, record, league, pages, clubs, finals.get(year, (None, "", "", None, None)))
        print(f"mhl {year}: clubs={len(clubs)} standings={len(standings)} series={len(series)} "
              f"champion={champion} first={', '.join(sorted(regular))} unparsed={len(issues)}")
        for section, issue in sorted(issues):
            print(f"  {section}: {issue}")
        if dry:
            continue
        statements = reset_season("mhl", year)
        regular_sql = "array[" + ",".join(literal(n) for n in sorted(regular)) + "]" if regular else "null"
        statements.append(
            f"insert into {LEGACY}.season (league, season, page_title, teams, fetched_on, revision_id, article_source_key, "
            f"champion, champion_basis, regular_champions, regular_champion_key) values ('mhl', {year}, {literal(record['resolved'])}, {len(clubs)}, "
            f"{literal(fetched_on)}, {record['revid']}, {literal(source(record))}, {literal(champion)}, "
            f"{literal(source(league) if champion else None)}, {regular_sql}, {literal(next(iter(regular.values()), None))});")
        for club, row in clubs.items():
            statements.append(
                f"insert into {LEGACY}.team_season (league, season, team_name, link_title) values "
                f"('mhl', {year}, {literal(club)}, {literal(row['article'])});")
        for club, (row, citation) in sorted(standings.items()):
            stats = ", ".join(literal(row.get(k)) for k in ("gp", "w", "l", "t", "otl", "sol", "pts", "gf", "ga", "otw", "sow", "pct", "league_rank"))
            statements.append(
                f"insert into {LEGACY}.standing (league, season, team, division, conference, rank_in_table, gp, w, l, t, otl, sol, "
                f"pts, gf, ga, overtime_wins, shootout_wins, points_pct, printed_league_rank, link_title, src, article_source_key) values "
                f"('mhl', {year}, {literal(club)}, {literal(row['division'])}, {literal(row.get('conference'))}, {row['rank'] or 0}, "
                f"{stats}, {literal(clubs[club]['article'])}, {literal(citation)}, {literal(row.get('rank_source'))});")
        for (number, label), winner, loser, a, b, citation in series.values():
            name = f"{trophy} {label}" if trophy else label
            statements.append(
                f"insert into {LEGACY}.series (league, season, round_name, round_no, winner, loser, winner_wins, loser_wins, format, src) values "
                f"('mhl', {year}, {literal(name)}, {number}, {literal(winner)}, {literal(loser)}, {literal(a)}, {literal(b)}, "
                f"{literal('games won' if a is not None else None)}, {literal(citation)});")
        for section, issue in sorted(issues):
            statements.append(f"insert into {LEGACY}.unparsed values ('mhl', {year}, {literal(section)}, {literal(issue)});")
        write("\n".join([*statements, "commit;", ""]))


def national_entrants(text, clubs):
    """Include clubs in a national field or semifinal, excluding regional-only playdowns."""
    text = P.strip_comments(text)
    entrants = cup_entrants(text, clubs)
    before_roll = re.split(r"^==\s*Roll of League Champions", text, maxsplit=1, flags=re.M | re.I)[0]
    for body in P.templates(before_roll, r"\d+TeamRR|Infobox(?: ice hockey)? tournament(?: season)?"):
        for field, value in P.kv_of(body).items():
            if re.fullmatch(r"team-\d+|third|fourth", field):
                if name := club_name(clubs, P.clean(value), P.team_of(value)[1]):
                    entrants.add(name)
    for label, first, fl, _, second, sl, _ in P.bracket_series(before_roll, marked_ties=True)[0]:
        if re.search(r"regional|callaghan|fred page", label, re.I) or not re.search(r"semi|final", label, re.I):
            continue
        for name, link in ((first, fl), (second, sl)):
            if club := club_name(clubs, name, link):
                entrants.add(club)
    return entrants


def load_centennial(directory, fetched_on, write, dry=False, years=()):
    """Replay the published national field using the minor-hockey staging schema."""
    with (Path(directory) / "centennial.json").open(encoding="utf-8") as stream:
        pages = json.load(stream)
    summary = pages["Centennial Cup"]
    finals = {year: (winner, runner) for year, winner, runner in cup_finalists(summary["text"])}
    eras = club_eras()
    for title, record in pages.items():
        if not (edition := re.match(r"^(\d{4}) ", title)):
            continue
        year = int(edition[1]) - 1
        if year not in finals or (years and year not in years):
            continue
        clubs = clubs_by_year(eras, year)
        winner, runner = (club_name(clubs, name) for name in finals[year])
        entrants = national_entrants(record.get("text") or "", clubs)
        entrants.update(club for club in (winner, runner) if club)
        if not entrants:
            continue
        print(f"centennial-mhl {year + 1}: {', '.join(sorted(entrants))}; champion={winner}")
        if dry:
            continue
        statements = reset_season("centennial_mhl", year)
        statements.append(
            f"insert into {LEGACY}.season (league, season, page_title, teams, fetched_on, revision_id, article_source_key, "
            f"champion, champion_basis) values ('centennial_mhl', {year}, {literal(record['resolved'])}, {len(entrants)}, "
            f"{literal(fetched_on)}, {literal(record.get('revid'))}, {literal(source(record) if record.get('revid') else None)}, "
            f"{literal(winner)}, {literal(source(summary) if winner else None)});")
        for club in sorted(entrants):
            statements.append(
                f"insert into {LEGACY}.team_season (league, season, team_name, link_title) values "
                f"('centennial_mhl', {year}, {literal(club)}, {literal(clubs[club]['article'])});")
        write("\n".join([*statements, "commit;", ""]))
