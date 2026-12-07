"""Manitoba junior hockey in the shared minor-hockey legacy tables.

The league index defines the seasons. Its championship table predates the
index by one edition. Dated club histories supply identities and fill gaps
where an individual season article is absent.
"""
import csv
import json
import re
from pathlib import Path

import parse as P

LEAGUE = "Manitoba Junior Hockey League"
INDEX = "List of MJHL seasons"
ROOT = Path(__file__).resolve().parents[2]
LEGACY = "legacy_wikipedia_hockey_minor"
PROVINCIAL = {
    1967: {"Selkirk Steelers"},
    1979: {"Thompson King Miners"},
    1980: {"Thompson King Miners"},
    1981: {"Flin Flon Bombers"},
    1982: {"The Pas Huskies"},
    1983: {"Flin Flon Bombers"},
    1984: {"Thompson King Miners"},
}


def source(record):
    return f"enwiki:{record['resolved']}@{record['revid']}"


def archive_pages(directory):
    pages = {}
    for name in ("initial", "seasons", "clubs", "supplemental"):
        with (Path(directory) / (name + ".json")).open(encoding="utf-8") as stream:
            pages.update({title: record for title, record in json.load(stream).items() if not record["missing"]})
    return pages


def season_pages(pages):
    known = {int(m[1]): m[0] for m in re.findall(
        r"\[\[((\d{4})[–-]\d{2,4} MJHL season)(?:\||\]\])", pages[INDEX]["text"])}
    known.setdefault(2026, "2026–27 MJHL season")

    return {year: pages.get(title, pages[INDEX]) for year, title in sorted(known.items())}


def league_finals(text):
    section = re.split(r"^==\s*Turnbull Cup Champions\s*==\s*$", text, flags=re.M)[1]
    section = re.split(r"^==[^=]", section, maxsplit=1, flags=re.M)[0]
    finals = {}
    for _, _, table in P.leaf_tables(section):
        _, rows = P.rows_of(table)
        for kind, cells in rows:
            if kind != "d" or len(cells) < 2:
                continue
            year = P.clean(cells[0])
            if not re.fullmatch(r"\d{4}", year):
                continue
            winner = P.clean(re.sub(r"\{\{efn\b.*", "", cells[1])).strip()
            loser = P.clean(re.sub(r"\{\{efn\b.*", "", cells[2])).strip() if len(cells) > 2 else ""
            finals[int(year) - 1] = (winner if "No champion" not in winner else "", re.sub(r"\s+\(.*", "", loser))
    return finals


def club_eras():
    with (ROOT / "db/seed/hockey_mjhl_club.csv").open(encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))


def clubs_by_year(eras, year):
    return {row["club"]: row for row in eras if int(row["first_year"]) <= year <= int(row["last_year"])}


def normalized(name):
    return re.sub(r"[^a-z0-9]", "", name.casefold())


def club_name(clubs, name, link=None):
    """Dated aliases take precedence over an article shared by several old names."""
    name = re.sub(r"^Wpg\.?\s+", "Winnipeg ", name, flags=re.I)
    target = normalized(name)
    if not target:
        return None
    exact = {club for club in clubs if normalized(club) == target}
    if len(exact) == 1:
        return exact.pop()
    aliases = {club for club, row in clubs.items() if target in {normalized(a) for a in row["aliases"].split("|")}}
    if len(aliases) == 1:
        return aliases.pop()
    linked = {club for club, row in clubs.items() if link and normalized(row["article"]) == normalized(link)}
    return linked.pop() if len(linked) == 1 else None


def literal(value):
    return "null" if value is None else "'" + str(value).replace("'", "''") + "'"


def reset_season(league, year):
    return ["begin;", *(f"delete from {LEGACY}.{table} where league = {literal(league)} and season = {year};"
                       for table in ("season", "team_season", "game", "standing", "series", "unparsed"))]


SEASON = re.compile(r"^(\d{4})[–—-]\d{2,4}\b")
RESULT = re.compile(r"^(.+?)\s+(defeated|beat|lost(?: to)?)\s+(.+?)"
                    r"(?:\s+(\d+)[ –-]*(games?|points?|goals?)[ –-]*to[ –-]*(\d+|none)\b.*)?$", re.I)
FINISH = re.compile(r"(\d+)(?:st|nd|rd|th) (?:in )?(overall|(?:[A-Z-]+ )?MJHL(?:[- ](?:N|S|North|South|East|West|Sherwood|Addison))?)\b", re.I)


def table_markup(text):
    """Expand the table opener and caption color used by the league articles."""
    text = re.sub(r"^\{\{alternating rows table[^\n]*\}\}\s*$", "{|", text, flags=re.M | re.I)
    text = re.sub(r"^\{\{end\}\}\s*$", "|}", text, flags=re.M | re.I)
    return re.sub(r"\{\{font color\|[^|{}]+\|([^{}]+)\}\}", r"\1", text, flags=re.I)


def regular_tables(text):
    rows, bad = P.parse_standings(table_markup(text), v2=True, mjhl=True)
    for row in rows:
        row["division"] = row["division"].title()
    return rows, bad


def history_rows(text):
    """Read the club's standings table, with only published ranks and figures."""
    for _, _, table in P.leaf_tables(table_markup(text)):
        _, rows = P.rows_of(table)
        columns = {}
        for _, cells in rows:
            values = [P.clean(re.sub(r"\{\{abbr\|([^|{}]+)\|[^{}]+\}\}", r"\1", cell, flags=re.I)) for cell in cells]
            if not values:
                continue
            if values[0].strip().lower() in ("season", "seasons"):
                columns = {i: P.COLS.get(value.upper()) or value.lower() for i, value in enumerate(values)}
                continue
            year = SEASON.match(values[0])
            if not year or not {"w", "l", "gp"}.issubset(columns.values()):
                continue
            record = {field: values[i] for i, field in columns.items() if i < len(values)}
            if not all(re.fullmatch(r"\d+", record.get(k, "")) for k in ("w", "l", "gp")):
                continue
            finish = record.get("finish", record.get("standing", record.get("regular season", "")))
            if re.search(r"CMJHL|SJHL|TBJHL|NJHL|WCHL|WHL|MMJHL", finish, re.I):
                continue
            rank, division = 0, "Overall"
            if pos := FINISH.search(finish):
                rank = int(pos[1])
                group = re.split(r"MJHL[- ]", pos[2], flags=re.I)
                if len(group) == 2:
                    division = {"n": "North", "s": "South"}.get(group[1].lower(), group[1].title()) + " Division"
            values = {k: int(v) if v.isdecimal() else None for k, v in record.items() if k in P.COLS.values()}
            yield int(year[1]), dict(values, rank=rank, division=division, conference=None), finish, record.get("post-season", "")


TABLE_RESULT = re.compile(
    r"\b(Won|Lost) (quarter[ -]?final|semi[ -]?final|final|preliminary round) against (.+?)(?:\s*\((\d+)\s*[:–-]\s*(\d+)\)|(?=Won |Lost |$))", re.I)


def playoff_prose(text):
    """Read old '4-games-to-none' lines, keeping points and goals separate."""
    text = re.sub(r"<ref\b[^>]*>.*?</ref>|<ref\b[^>]*?/>", "", text, flags=re.I)
    plain = P.clean(text).strip("*: ")
    plain = re.sub(r"\s*\([^)]*\)", "", plain).strip()
    m = RESULT.fullmatch(plain)
    if not m:
        return None
    first, verb, second, score_a, unit, score_b = m.groups()
    a = int(score_a) if score_a else None
    b = (0 if score_b.lower() == "none" else int(score_b)) if score_b else None
    winner, loser = (second, first) if verb.lower().startswith("lost") else (first, second)
    kind = unit.lower().rstrip("s") if unit else None
    return winner.strip(), loser.strip(), a, b, kind


def round_name(label, final):
    name = P.tidy_round(re.sub(r"\b(Semi|Quarter)[ -]Final", r"\1final", label, flags=re.I))
    if re.fullmatch(r"(?:Turnbull Cup )?(?:Finals?|Championship)", name, re.I):
        return final
    if name in ("Round 1", "Round 2", "Round 3"):
        return {"Round 1": "Quarterfinal", "Round 2": "Semifinal", "Round 3": final}[name]
    return name.replace("Semifinals", "Semifinal").replace("Quarterfinals", "Quarterfinal")


def playoff_section(text):
    match = re.search(r"^==\s*Play-?offs?(?: results)?\s*==[^\S\n]*\n(.*?)(?=^==[^=]|\Z)", text, re.M | re.S | re.I)
    if not match:
        return ""
    return re.split(r"^===\s*(?:Post MJHL|Most MJHL|National champion)", match[1], maxsplit=1, flags=re.M | re.I)[0]


def season_playoffs(text, final):
    section = playoff_section(text)
    brackets, _ = P.bracket_series(section, marked_ties=True)
    defaults = {"Round 2": "Quarterfinal", "Round 3": "Semifinal", "Round 4": final} if re.search(r"\{\{10TeamBracket\b", section, re.I) else {}
    for name, left, left_link, a, right, right_link, b in brackets:
        name = defaults.get(name, name)
        if a < b:
            left, right, left_link, right_link, a, b = right, left, right_link, left_link, b, a
        yield round_name(name, final), left, right, a, b, "game", left_link, right_link
    label = "Playoffs"
    for line in section.splitlines():
        if match := re.match(r"^'{3,5}(.+?)'{3,5}\s*$", line):
            label = P.clean(match[1])
            if re.search(r"Memorial|Abbott|Anavet|Centennial", label, re.I):
                break
        if line.startswith(":") and (result := playoff_prose(line)):
            yield round_name(label, final), *result, None, None


def history_playoffs(text):
    match = re.search(r"^={2,3}\s*Playoffs\s*={2,3}[^\S\n]*\n(.*?)(?=^={2,3}[^=]|\Z)", text, re.M | re.S)
    if not match:
        return
    year = None
    group = []
    for line in match[1].splitlines():
        if head := re.match(r"^\*\s*(\d{4})\b", line):
            if group:
                yield year, group
            year, group = int(head[1]) - 1, []
        if year is not None and re.match(r"^\*?:", line) and (result := playoff_prose(line)):
            group.append(result)
    if group:
        yield year, group


def competition(year, record, league, pages, clubs, finals):
    text = P.strip_comments(record["text"]) if record["resolved"].endswith("MJHL season") else ""
    standings, issues = {}, []
    regular = set()
    rows, bad = regular_tables(text)
    for row in rows:
        name = club_name(clubs, row["team"], row["link"])
        if name:
            standings[name] = row, source(record)
        else:
            issues.append(("standings", "Unmatched club: " + row["team"]))
    issues.extend(("standings", name) for name in bad)
    published = P.infobox_value(text, "season_champs")
    if published:
        name = club_name(clubs, published)
        if name:
            regular.add(name)

    champion, runner_up = [club_name(clubs, name) for name in finals.get(year, ("", ""))]
    cup = "Winnipeg & District League Championship" if year < 1919 else "Turnbull Cup Final"
    series = {}
    has_bracket = bool(P.bracket_series(playoff_section(text), marked_ties=True)[0])

    def add(label, winner, loser, a, b, kind, provenance, links=(None, None)):
        winner, loser = (club_name(clubs, name, link) for name, link in zip((winner, loser), links))
        if not winner or not loser or winner == loser:
            return
        if label == cup and champion and (winner != champion or runner_up and loser != runner_up):
            label = "MJHL Final"
        if label == cup and year in PROVINCIAL and loser not in PROVINCIAL[year]:
            label = "MJHL Final"
        if (winner, loser) == (champion, runner_up):
            label = cup
        pair = tuple(sorted((winner, loser)))
        previous = series.get(pair)
        if has_bracket and not previous and provenance != source(record) and label != cup:
            return
        if kind == "point" and not previous:
            conflicting = next((x for x in series.values() if x[2:6] == (loser, a, b, kind)), None)
            if conflicting:
                issues.append(("playoffs", f"{provenance} names {winner}; {conflicting[6]} names {conflicting[1]} in the same points result against {loser}"))
                return
        if previous and (winner, loser) != previous[1:3]:
            issues.append(("playoffs", f"Conflicting winners for {winner} and {loser} at {provenance}"))
            return
        if previous and a is not None and previous[3] is not None and (a, b, kind) != previous[3:6]:
            issues.append(("playoffs", f"{winner} vs {loser}: {previous[3]}–{previous[4]} at {previous[6]}, {a}–{b} at {provenance}"))
            return
        if previous and (a is None or previous[3] is not None):
            if previous[0] == "Playoffs" and label != "Playoffs":
                series[pair] = (label, *previous[1:])
            return
        series[pair] = label, winner, loser, a, b, kind, provenance

    for label, winner, loser, a, b, kind, wl, ll in season_playoffs(text, cup):
        w, l = club_name(clubs, winner, wl), club_name(clubs, loser, ll)
        if not w or not l:
            issues.append(("playoffs", f"Unmatched matchup: {winner} vs {loser}"))
            continue
        if year == 2019 and a is not None and a < 4:
            kind = "unfinished"
        add(label, winner, loser, a, b, kind, source(record), (wl, ll))

    articles = dict.fromkeys(row["article"] for row in clubs.values())
    for title in articles:
        history = pages.get(title)
        if not history or history["resolved"] == LEAGUE or title in (LEAGUE, "List of ice hockey teams in Manitoba", "NorMan Junior Hockey League"):
            continue
        candidates = [name for name, row in clubs.items() if row["article"] == title and name not in PROVINCIAL.get(year, ())]
        candidate = candidates[0] if len(candidates) == 1 else None
        history_text = P.strip_comments(history["text"])
        if candidate and title != "Flin Flon Bombers":
            for row_year, row, finish, post in history_rows(history_text):
                if row_year != year:
                    continue
                if candidate not in standings:
                    standings[candidate] = row, source(history)
                if (not published and year not in (2020, 2026) and row["division"] == "Overall"
                    and row["rank"] == 1 and re.search(r"1st (?:MJHL|overall)", finish, re.I)):
                    regular.add(candidate)
                if not text or year < 1950:
                    for result in TABLE_RESULT.finditer(post):
                        verb, label, opponent, wins, losses = result.groups()
                        winner, loser = (candidate, opponent) if verb.lower() == "won" else (opponent, candidate)
                        add(round_name(label, cup), winner, loser, int(wins) if wins else None,
                            int(losses) if losses else None, "game" if wins else None, source(history))
        for row_year, matches in history_playoffs(history_text):
            if row_year != year:
                continue
            valid = [m for m in matches if all(club_name(clubs, team) for team in m[:2])]
            for match in valid:
                is_final = tuple(match[:2]) == (champion, runner_up)
                label = cup if is_final else "Playoffs"
                add(label, *match, source(history))
    if champion and runner_up:
        add(cup, champion, runner_up, None, None, None, source(league))
    if len(regular) > 1:
        issues.append(("standings", "Club histories disagree on first place: " + ", ".join(sorted(regular))))
        regular.clear()
    return champion, regular, standings, series, issues


def load(directory, fetched_on, write, dry=False, years=()):
    pages = archive_pages(directory)
    seasons = season_pages(pages)
    league = pages[LEAGUE]
    finals = league_finals(league["text"])
    eras = club_eras()
    for year in years or sorted(set(seasons) | set(finals)):
        record = seasons.get(year, league)
        clubs = clubs_by_year(eras, year)
        champion, regular, standings, series, issues = competition(year, record, league, pages, clubs, finals)
        name, runner_up = finals.get(year, ("", ""))
        if name and not champion or runner_up and not club_name(clubs, runner_up):
            raise ValueError(f"{year}: no franchise for league finalists {name} / {runner_up}")
        print(f"mjhl {year}: clubs={len(clubs)} standings={len(standings)} series={len(series)} "
              f"champion={champion} first={', '.join(sorted(regular))} unparsed={len(issues)}")
        for section, issue in issues:
            print(f"  {section}: {issue}")
        if dry:
            continue
        statements = reset_season("mjhl", year)
        regular_sql = "array[" + ",".join(literal(name) for name in sorted(regular)) + "]" if regular else "null"
        statements.append(
            f"insert into {LEGACY}.season (league, season, page_title, teams, fetched_on, champion, champion_basis, regular_champions) values "
            f"('mjhl', {year}, {literal(record['resolved'])}, {len(clubs)}, {literal(fetched_on)}, {literal(champion)}, "
            f"{literal(source(league) if champion else None)}, {regular_sql});")
        for club, row in clubs.items():
            affiliation = "Turnbull Cup opponent" if club in PROVINCIAL.get(year, ()) else None
            statements.append(
                f"insert into {LEGACY}.team_season (league, season, team_name, link_title, affiliation) values "
                f"('mjhl', {year}, {literal(club)}, {literal(row['article'])}, {literal(affiliation)});")
        for club, (row, provenance) in sorted(standings.items()):
            vals = [literal(row.get(field)) for field in ("gp", "w", "l", "t", "otl", "sol", "pts", "gf", "ga")]
            statements.append(
                f"insert into {LEGACY}.standing (league, season, team, division, conference, rank_in_table, gp, w, l, t, otl, sol, pts, gf, ga, link_title, src) values "
                f"('mjhl', {year}, {literal(club)}, {literal(row['division'])}, {literal(row['conference'])}, {row['rank'] or 0}, "
                f"{', '.join(vals)}, {literal(clubs[club]['article'])}, {literal(provenance)});")
        for label, winner, loser, a, b, kind, provenance in series.values():
            stage = 6 if label.endswith(("Cup Final", "League Championship")) else (5 if label == "MJHL Final" else P.round_stage(label) or 1)
            games = kind in ("game", "unfinished")
            statements.append(
                f"insert into {LEGACY}.series (league, season, round_name, round_no, winner, loser, winner_wins, loser_wins, winner_goals, loser_goals, format, src) values "
                f"('mjhl', {year}, {literal(label)}, {stage}, {literal(winner)}, {literal(loser)}, "
                f"{literal(a if games else None)}, {literal(b if games else None)}, "
                f"{literal(None if games else a)}, {literal(None if games else b)}, "
                f"{literal({'game': 'games won', 'point': 'points', 'goal': 'total goals'}.get(kind, kind))}, {literal(provenance)});")
        for section, issue in issues:
            statements.append(f"insert into {LEGACY}.unparsed values ('mjhl', {year}, {literal(section)}, {literal(issue)});")
        write("\n".join([*statements, "commit;", ""]))


def cup_entrants(text, clubs):
    """Use the tournament field and finalist labels, excluding the roll of league winners."""
    text = P.strip_comments(text)
    entrants = set()
    for body in P.templates(text, r"Infobox(?: ice hockey)? tournament(?: season)?"):
        fields = P.kv_of(body)
        for key in ("winners", "second", "host", "host_team"):
            if name := club_name(clubs, P.clean(fields.get(key, ""))):
                entrants.add(name)
    for body in P.templates(text, r"#invoke:\s*sports table"):
        for key, value in P.kv_of(body).items():
            if re.fullmatch(r"name_[\w-]+|team-\d+", key):
                if name := club_name(clubs, P.clean(value)):
                    entrants.add(name)
    path = None
    found_league_entrant = False
    for line in text.splitlines():
        if heading := re.match(r"^={2,}\s*(.+?)\s*={2,}\s*$", line):
            path = heading[1]
            if name := club_name(clubs, P.clean(path)):
                entrants.add(name)
        if path in (LEAGUE, "MJHL") and not found_league_entrant:
            for title, shown in re.findall(r"\[\[([^\]|#]+)(?:\|([^\]]+))?\]\]", line):
                if name := club_name(clubs, shown or title, title):
                    entrants.add(name)
                    found_league_entrant = True
                    break
        if path == "Teams" and (link := re.match(r"^\*\s*'*\[\[([^\]|]+)(?:\|([^\]]+))?\]\]", line)):
            if name := club_name(clubs, link[2] or link[1], link[1]):
                entrants.add(name)
    return entrants


def cup_finalists(text):
    """Champion and finalist from the dated national tables, including old best-of-seven finals."""
    for _, _, table in P.leaf_tables(P.strip_comments(text)):
        _, rows = P.rows_of(table)
        for kind, cells in rows:
            if kind != "d" or len(cells) < 4:
                continue
            edition = re.fullmatch(r"\d{4}", P.clean(cells[0]))
            if not edition or any("Cancelled" in cell for cell in cells):
                continue
            if not any("'''" in cell for cell in cells[1:3]):
                continue
            first, second = cells[1:3]
            winner, runner = (second, first) if "'''" in second else (first, second)
            yield int(edition[0]) - 1, P.clean(winner), P.clean(runner)


def load_centennial(directory, fetched_on, write, dry=False, years=()):
    with (Path(directory) / "centennial.json").open(encoding="utf-8") as stream:
        pages = json.load(stream)
    summary = pages["Centennial Cup"]
    finals = {y: (winner, runner) for y, winner, runner in cup_finalists(summary["text"])}
    eras = club_eras()
    editions = {}
    for title, record in pages.items():
        if edition := re.match(r"^(\d{4}) ", title):
            editions[int(edition[1]) - 1] = record
    for year in years or sorted(editions):
        record = editions[year]
        if year not in finals:
            continue
        clubs = {club: row for club, row in clubs_by_year(eras, year).items()
                 if club not in PROVINCIAL.get(year, ())}
        winner, runner = (club_name(clubs, name) for name in finals[year])
        entrants = cup_entrants(record["text"], clubs) | {club for club in (winner, runner) if club}
        if not entrants:
            continue
        print(f"centennial-mjhl {year + 1}: {', '.join(sorted(entrants))}; champion={winner}")
        if dry:
            continue
        statements = reset_season("centennial_mjhl", year)
        statements.append(
            f"insert into {LEGACY}.season (league, season, page_title, teams, fetched_on, champion, champion_basis) values "
            f"('centennial_mjhl', {year}, {literal(record['resolved'])}, {len(entrants)}, {literal(fetched_on)}, "
            f"{literal(winner)}, {literal(source(summary) if winner else None)});")
        for club in sorted(entrants):
            statements.append(
                f"insert into {LEGACY}.team_season (league, season, team_name, link_title) values "
                f"('centennial_mjhl', {year}, {literal(club)}, {literal(clubs[club]['article'])});")
        write("\n".join([*statements, "commit;", ""]))
