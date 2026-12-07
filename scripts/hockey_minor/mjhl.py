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


def load(directory, fetched_on, write, dry=False, years=()):
    pages = archive_pages(directory)
    seasons = season_pages(pages)
    finals = league_finals(pages[LEAGUE]["text"])
    eras = club_eras()
    for year in years or sorted(set(seasons) | set(finals)):
        record = seasons.get(year, pages[LEAGUE])
        clubs = clubs_by_year(eras, year)
        name, _runner_up = finals.get(year, ("", ""))
        champion = club_name(clubs, name)
        if name and not champion:
            raise ValueError(f"{year}: no franchise for league champion {name}")
        print(f"mjhl {year}: clubs={len(clubs)} champion={champion}")
        if dry:
            continue
        statements = reset_season("mjhl", year)
        statements.append(
            f"insert into {LEGACY}.season (league, season, page_title, teams, fetched_on, champion, champion_basis) values "
            f"('mjhl', {year}, {literal(record['resolved'])}, {len(clubs)}, {literal(fetched_on)}, {literal(champion)}, "
            f"{literal(source(pages[LEAGUE]) if champion else None)});")
        for club, row in clubs.items():
            affiliation = "Turnbull Cup opponent" if club in PROVINCIAL.get(year, ()) else None
            statements.append(
                f"insert into {LEGACY}.team_season (league, season, team_name, link_title, affiliation) values "
                f"('mjhl', {year}, {literal(club)}, {literal(row['article'])}, {literal(affiliation)});")
        write("\n".join([*statements, "commit;", ""]))
