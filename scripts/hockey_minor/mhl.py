"""Maritime junior hockey from archived English Wikipedia revisions."""
import csv
import json
from pathlib import Path

from mjhl import LEGACY, ROOT, clubs_by_year, literal, reset_season

LEAGUE = "Maritime Junior Hockey League"
FIRST_SEASON = 1967
LAST_SEASON = 2026


def archive_pages(directory):
    pages = {}
    for name in ("league", "seasons", "clubs"):
        with (Path(directory) / (name + ".json")).open(encoding="utf-8") as stream:
            pages.update({title: record for title, record in json.load(stream).items() if not record["missing"]})
    return pages


def club_eras():
    with (ROOT / "db/seed/hockey_mhl_club.csv").open(encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))


def load(directory, fetched_on, write, dry=False, years=()):
    pages = archive_pages(directory)
    eras = club_eras()
    for year in years or range(FIRST_SEASON, LAST_SEASON + 1):
        title = f"{year}–{str(year + 1)[-2:]} MHL season"
        record = pages.get(title)
        if not record or record["resolved"] != title:
            record = pages[LEAGUE]
        clubs = clubs_by_year(eras, year)
        print(f"mhl {year}: clubs={len(clubs)}")
        if dry:
            continue
        statements = reset_season("mhl", year)
        statements.append(
            f"insert into {LEGACY}.season (league, season, page_title, teams, fetched_on, revision_id) values "
            f"('mhl', {year}, {literal(record['resolved'])}, {len(clubs)}, {literal(fetched_on)}, {record['revid']});")
        for club, row in clubs.items():
            statements.append(
                f"insert into {LEGACY}.team_season (league, season, team_name, link_title) values "
                f"('mhl', {year}, {literal(club)}, {literal(row['article'])});")
        write("\n".join([*statements, "commit;", ""]))
