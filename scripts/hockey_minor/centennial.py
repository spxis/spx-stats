"""AJHL entrants and national champions in published Centennial Cup fields."""
import csv
import json
import re
from pathlib import Path

import parse as P
from ajhl import ROOT, SCORE, source, tables


def centennial_finalists(text):
    """National finalists by start year. The eastern club is printed first in best-of-seven years."""
    finals = {}
    for line in text.splitlines():
        cells = re.split(r"\s*\|\|\s*", line)
        if len(cells) < 5 or not re.match(r"^\|\s*\[\[(?:19|20)\d{2} ", cells[0]):
            continue
        if not all(re.search(r"\[\[", cell) for cell in cells[1:3]):
            continue
        if not re.search(SCORE, P.clean(cells[3])):
            continue
        a, b = cells[1:3]
        if b.startswith("'''"):
            a, b = b, a
        if a.startswith("'''"):
            finals[P.intof(cells[0]) - 1] = (P.clean(a), P.clean(b))
    return finals


def centennial_entrants(text):
    """Read tournament rosters, never the separate list of league and regional champions."""
    text = re.split(r"(?im)^==\s*(?:Awards|Individual awards|Roll of League Champions|References)\s*==", text, maxsplit=1)[0]
    for body in P.templates(text, r"(?:#invoke:\s*sports table\b|5TeamRR\b)"):
        fields = P.kv_of(body)
        for label, value in fields.items():
            if label.startswith("name_") or re.fullmatch(r"team-\d+", label):
                yield P.clean(value)
    # Several modern editions use a table or a bulleted list to name their field.
    headings = P.headings(text)
    for start, _, table in P.leaf_tables(text):
        if not any(h.lower() in ("teams", "qualifying teams", "round robin", "round-robin")
                   for h in P.heading_path(headings, start)):
            continue
        _, rows = P.rows_of(table)
        if not rows:
            continue
        header = [P.clean(cell).lower() for cell in rows[0][1]]
        if "team" in header:
            column = header.index("team")
            for _, cells in rows[1:]:
                if column < len(cells):
                    yield P.team_of(cells[column])[0]
    roster = re.search(r"(?ims)^==\s*Teams\s*==\s*(.*?)(?=^==[^=]|\Z)", text)
    if roster:
        for team in re.findall(r"^\*\s*'*\[\[([^\]]+)\]\]", roster[1], re.M):
            yield team.rsplit("|", 1)[-1]


def load_centennial(cache, years, dry, write):
    with (Path(cache) / "initial.json").open() as f:
        overview = json.load(f)["Centennial Cup"]
    with (Path(cache) / "centennial-editions.json").open() as f:
        editions = {int(title[:4]) - 1: page for title, page in json.load(f).items()
                    if not page["missing"] and page["resolved"] != "Centennial Cup"}
    with (ROOT / "db/seed/hockey_ajhl_club.csv").open() as f:
        eras = list(csv.DictReader(f))
    finals = centennial_finalists(overview["text"])
    for year in years or range(1970, 2026):
        page = editions.get(year)
        eligible = {row["club"]: row["article_title"] for row in eras
                    if int(row["first_year"]) <= year <= int(row["last_year"])}
        champion, runner = finals.get(year, (None, None))
        matches = {name for name in (champion, runner) if name in eligible}
        # Before the national field became a round robin, the annual brackets
        # also include regional playdowns. The national finalist list is authoritative.
        if page and year >= 1978 and not 1981 <= year <= 1983:
            names = set(centennial_entrants(tables(page["text"])))
            matches.update(name for name in names if name in eligible)
        if not matches:
            continue
        title = (page or overview)["resolved"]
        print(f"centennial {year + 1}: {', '.join(sorted(matches))}" +
              (f" (champion: {champion})" if champion in matches else ""))
        if not dry:
            winner = champion if champion in matches else None
            teams = {team: {"link": eligible[team]} for team in sorted(matches)}
            write("centennial_ajhl", year, (), (), (), (), winner, eligible.get(winner), source(overview),
                  teams=[dict(team=name, **values) for name, values in teams.items()], n_teams=len(teams), page_title=title)
