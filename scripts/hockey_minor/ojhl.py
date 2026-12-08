"""Ontario junior standings and playoff results in the minor-hockey source tables."""
import json
import re
from pathlib import Path

import fetch as F
import parse as P

LEAGUES = {"ojhl", "ojhlcchl"}
TITLE = "Ontario Junior Hockey League"
SPLIT = 2009


def cached(group, title):
    """Read the archived revision, resolving the article title through its manifest."""
    root = Path(F.CACHE)
    manifest = json.loads((root / f"{group}-revisions.json").read_text())
    metadata = manifest.get(title) or next((row for row in manifest.values() if row["resolved"] == title), {})
    if not metadata:
        return "", title, None
    if metadata.get("missing"):
        return "", title, None
    resolved = metadata["resolved"]
    return P.strip_comments((root / group / F.F.fname(resolved)).read_text()), resolved, metadata["revision_id"]


def section(text, pattern):
    hs = [(pos, name) for pos, level, name in P.headings(text) if level == 2]
    return next((text[pos:end] for (pos, name), (end, _) in zip(hs, hs[1:] + [(len(text), "")])
                 if re.fullmatch(pattern, name, re.I)), "")


def club(cell):
    """Preserve what the team cell shows, including the club's name in that era."""
    cell = re.sub(r"^\s*'*\s*(?:[wxyzp]+|wc)\s*[-–]\s*", "", cell, flags=re.I)
    cell = re.sub(r"<sup\b[^>]*>.*?</sup>|<ref\b[^>]*(?:/>|>.*?</ref>)", "", cell, flags=re.S)
    name = P.clean(cell).strip(" *†‡")
    return "Hamilton Kiltys" if name == "Hamilton Kilty" else name, P.team_of(cell)[1]


def standings(text):
    """Read split or compact W–L records, groups and explicit clinching marks."""
    text = section(text, r"(?:Final |Current )?Standings|Regular season")
    hs = P.headings(text)
    result = []
    for start, _, table in P.leaf_tables(text):
        path = P.heading_path(hs, start)
        conference = next((x for x in reversed(path) if x.lower().endswith("conference")), None)
        division, rank = "Overall", 0
        header = []
        for kind, cells in P.rows_of(table)[1]:
            values = [P.clean(c).strip() for c in cells]
            if len(values) == 1:
                label = values[0]
                if re.search(r"\bconference$", label, re.I):
                    conference, division, rank = label, "Overall", 0
                elif re.search(r"\bdivision(?: hockey)?$", label, re.I):
                    division, rank = label, 0
                continue
            if kind == "h":
                header = [re.sub(r"\.", "", x.upper()) for x in values]
                if re.search(r"\bdivision$", values[0], re.I):
                    division = values[0].title()
                    header[0] = "TEAM"
                continue
            # The first division table of 1998–99 omits the column headings.
            if not header and len(values) == 9 and division == "Central Division" and "[[" in cells[0]:
                header = "TEAM GP W L T OTL GF GA P".split()
            if len(values) != len(header) or "TEAM" not in header:
                continue
            col = dict(zip(header, values))
            num = {P.COLS[k]: P.intof(value) for k, value in col.items() if k in P.COLS}
            record = next(((k, v) for k, v in col.items() if "RECORD" in k or re.match(r"W[–-]L", k)), None)
            if record:
                label, value = record
                parts = re.fullmatch(r"(\d+)[–-](\d+)[–-](\d+)[–-](\d+)", value)
                if parts:
                    w, l, third, fourth = map(int, parts.groups())
                    num.update(w=w, l=l, gp=w + l + third + fourth)
                    if "RECORD" in label or "SOL" in label:
                        num.update(otl=third, sol=fourth)
                    elif re.search(r"[–-]T[–-]OTL", label):
                        num.update(t=third, otl=fourth)
            if num.get("w") is None or num.get("l") is None:
                continue
            pair = next((v for k, v in col.items() if re.fullmatch(r"GF\s*[–-]\s*GA", k)), "")
            goals = re.fullmatch(r"(\d+)\s*[–-]\s*(\d+)", pair)
            if goals:
                num.update(gf=int(goals[1]), ga=int(goals[2]))
            cell = cells[header.index("TEAM")]
            name, link = club(cell)
            if not name:
                continue
            rank += 1
            mark = re.match(r"\s*'*\s*([xyzp]+)\s*[-–]", cell, re.I)
            city = col.get("CENTRE")
            if city:
                city = re.sub(r",\s*(?:Ontario|New York|NY|ON)(?:,.*)?$", "", city)
            result.append(dict(team=name, link=link, conference=conference, division=division,
                               rank=P.intof(col.get("RANK")) or rank, city=city,
                               overall_winner=bool(mark and "z" in mark[1].lower()),
                               affiliation=None, **num))
    return result


def league_results(text, year, league):
    """Printed finalist and division-leader rows in the league history."""
    history = text.split("===Central League Jr. B Champions===", 1)[-1]
    history = history.split("===Sutherland Cup", 1)[0]
    if year >= 1992:
        history = section(text, "Champions").split("=== Dudley Hewitt Cup", 1)[0]
    final = []
    for _, _, table in P.leaf_tables(history):
        for _, cells in P.rows_of(table)[1]:
            if len(cells) < 2 or not re.match(rf"^{year + 1}\b", P.clean(cells[0])):
                continue
            entrants = [club(cell) for cell in cells[1:] if P.clean(cell)]
            marked = [club(cell) for cell in cells[1:] if "'''" in cell]
            if year == SPLIT and len(entrants) == 4:
                final = entrants[:2] if league == "ojhlcchl" else entrants[2:]
            elif marked:
                first = marked[0]
                runners = [club(cell) for cell in cells[1:] if "''" in cell and "'''" not in cell]
                if year < 1992:
                    runners = [entrant for entrant in entrants if entrant != first]
                final = [first] + runners[:1]
    return final


def regular_leaders(text, year, league):
    """The history uses bold for first overall, including one winner per split league."""
    for _, _, table in P.leaf_tables(section(text, "Regular season champions")):
        for _, cells in P.rows_of(table)[1]:
            if len(cells) < 3 or not re.match(rf"^{year}\s*[–-]", P.clean(cells[0])):
                continue
            ranked = [(club(cells[i]), P.intof(P.clean(cells[i + 1])), "'''" in cells[i])
                      for i in range(1, len(cells) - 1, 2)]
            if year == SPLIT:
                ranked = ranked[:2] if league == "ojhlcchl" else ranked[2:]
            return ranked
    return []


RESULT = re.compile(
    r"^(.+?)\s+(?:defeated|defeats|beat|eliminated)\s+(.+?)\s+"
    r"(\d+)\s*[-– ]\s*(games?|points?|goals?)\s*[-– ]*to\s*[-– ]*(\d+|none)\b", re.I
)


def playoff_results(text, year=None):
    """Read bracket and prose results inside the league's playoffs section."""
    text = section(text, r"(?:.* )?Playoffs|Postseason")
    text = re.sub(r"<ref\b[^>]*(?:/>|>.*?</ref>)", "", text, flags=re.S)
    # The bracket abbreviates two distinct clubs to Toronto. The seed and
    # conference table identify Toronto Jr. Canadiens at E2 and Patriots at W5.
    slots = {2012: {"14": "Toronto Jr. Canadiens"}, 2013: {"10": "Toronto Jr. Canadiens"},
             2024: {"3": "Toronto Jr. Canadiens", "16": "Toronto Patriots"}}
    for slot, name in slots.get(year, {}).items():
        text = re.sub(rf"(RD1-team{slot}=\s*'*)Toronto(?='*\s*$)", rf"\g<1>{name}", text, flags=re.M)
    bracket, bad = P.bracket_series(text, marked_ties=True)
    series = []
    for label, a, al, aw, b, bl, bw in bracket:
        if aw == bw:
            bad.append(f"{label}: {a} {aw}–{bw} {b}")
            continue
        if bw > aw:
            a, al, aw, b, bl, bw = b, bl, bw, a, al, aw
        series.append((label, a, al, b, bl, aw, bw, "games won"))
    label = "Playoffs"
    for line in text.splitlines()[1:]:
        if re.match(r"^'{3,5}[^']|^={3,}|^;", line):
            heading = P.clean(line).strip(" =;")
            if re.search(r"final|round|wild.?card|qualif|play.in", heading, re.I):
                label = heading
        if not re.match(r"^[:*][^:*]", line):
            continue
        plain = P.clean(line).strip(" :*")
        match = RESULT.match(plain)
        if not match:
            if re.search(r"\b(defeated|beat|games.to|wins series)\b", plain, re.I):
                bad.append(plain)
            continue
        a, b, aw, unit, bw = match.groups()
        names = re.split(r"\s+(?:defeated|defeats|beat|eliminated)\s+", line, maxsplit=1, flags=re.I)
        al, bl = (P.team_of(side)[1] for side in names)
        a, b = (re.sub(r"\s*\([^()]*\)$", "", name) for name in (a, b))
        series.append((label, a, al, b, bl, int(aw), 0 if bw.lower() == "none" else int(bw),
                       {"game": "games won", "point": "points", "goal": "total goals"}[unit.lower().rstrip("s")]))
    return series, bad


def trophy(league, year):
    if year < 1992:
        return "Central Junior B Championship"
    if year == 1992:
        return "CJAHL Championship"
    if year < 1998:
        return "OPJHL Championship"
    if year == SPLIT:
        return "CCHL Championship" if league == "ojhlcchl" else "OJAHL Championship"
    return "Frank L. Buckland Trophy"


def round_label(label, league, year):
    label = P.tidy_round(re.sub(r"\b(Semi|Quarter)[ -]Final", r"\1final", label, flags=re.I))
    if year in (2005, 2006) and re.fullmatch(r"(?:Buckland Trophy )?Semifinals?", label, re.I):
        return "Semifinals"
    if re.fullmatch(r"(?:league |[A-Z]+ |championship )?finals?|championship round|buckland (?:cup|trophy)(?: series| finals?)?", label, re.I) \
            and not re.search(r"division|conference", label, re.I):
        return trophy(league, year) + " Final"
    return label


def directory(text):
    """Current club and conference membership in the league article."""
    for _, _, table in P.leaf_tables(section(text, "Teams")):
        conference = None
        for _, cells in P.rows_of(table)[1]:
            if len(cells) == 1 and P.clean(cells[0]).endswith("Conference"):
                conference = P.clean(cells[0])
            if len(cells) == 3 and conference and P.team_of(cells[0])[1]:
                yield (*club(cells[0]), conference)


def history_standings(text):
    """Read dated statistical rows from club articles, retaining the printed finish."""
    text = re.sub(r"^\{\{alternating rows table[^\n]*$", "{|", text, flags=re.M | re.I)
    text = re.sub(r"^\{\{end\}\}$", "|}", text, flags=re.M)
    text = re.sub(r"\{\{abbr\|([^|{}]+)\|[^{}]+\}\}", r"\1", text, flags=re.I)
    text = re.sub(r"\{\{no redirect\|[^|{}]+\|([^|{}]+)\}\}", r"\1", text, flags=re.I)
    for _, _, table in P.leaf_tables(text):
        header = []
        for kind, cells in P.rows_of(table)[1]:
            col = [P.clean(c).strip() for c in cells]
            if kind == "h" or col and col[0].lower() in ("season", "year"):
                columns = [v.upper().replace(".", "") for v in col]
                header = (["SEASON", *columns, "PLAYOFFS"]
                          if columns and columns[0] == "GP" and "FINISH" in columns else columns)
                continue
            if not col or not {"GP", "W", "L"}.issubset(header):
                continue
            date = re.fullmatch(r"(\d{4})\s*[–-]\s*\d{2,4}", col[0])
            if not date or len(col) < header.index("L") + 1:
                continue
            by_header = dict(zip(header, col))
            stats = {P.COLS[k]: P.intof(v) for k, v in by_header.items() if k in P.COLS}
            if any(stats.get(k) is None for k in ("gp", "w", "l")):
                continue
            finish_idx = next((i for i, h in enumerate(header) if h in ("RESULTS", "FINISH", "PLACE", "STANDING", "STANDINGS")), None)
            finish = cells[finish_idx] if finish_idx is not None and finish_idx < len(cells) else ""
            playoffs = cells[header.index("PLAYOFFS")] if "PLAYOFFS" in header and header.index("PLAYOFFS") < len(cells) else ""
            yield int(date[1]), stats, finish, playoffs


def history_groups(finish):
    """Translate the club tables' standard abbreviations for published group ranks."""
    finish = P.clean(re.sub(r"<br\s*/?>", ";", finish, flags=re.I))
    division, conference, rank, league_rank = "Overall", None, None, None
    for entry in finish.split(";"):
        m = re.search(r"\b(\d+)(?:st|nd|rd|th)\s+(?:of \d+\s+)?(.+)", entry, re.I)
        if not m:
            continue
        name, number = m[2].strip(), int(m[1])
        if m2 := re.fullmatch(r"(North|Nor|South|Sou|East|West)(?: Div(?:ision)?)?", name, re.I):
            group = {"Nor": "North", "Sou": "South"}.get(m2[1].title(), m2[1].title())
            division, rank = group + " Division", number
        elif m2 := re.fullmatch(r"(NW|SW|NE|SE|East|West|North West|South East) Conf(?:erence)?", name, re.I):
            conference = {"NW": "North West", "SE": "South East", "SW": "South West",
                          "NE": "North East"}.get(m2[1].upper(), m2[1].title()) + " Conference"
            if division == "Overall":
                rank = number
        elif name.lower() in ("cjbhl", "ojhl", "opjhl", "overall"):
            league_rank = number
            if rank is None:
                rank = number
    return division, conference, rank, league_rank


def history_series(playoffs, name):
    """Return head-to-head results explicitly scored in a club's playoff column."""
    for entry in re.split(r"<br\s*/?>", playoffs, flags=re.I):
        link = P.team_of(entry)[1]
        plain = P.clean(entry)
        m = re.match(r"(Won|Lost)\s+(.+?)[, ]+\s*(\d+)\s*[-–:]\s*(\d+)\b", plain, re.I)
        if not m:
            m = re.match(r"(Won|Lost)(?: in)?\s+(.+?)\s+against\s+.+?\((\d+)\s*[-–:]\s*(\d+)\)", plain, re.I)
        if not m or not link or not re.search(r"\b(quarters?|semi-?finals?|finals?|round|league)\b", m[2], re.I):
            continue
        a, b = sorted((int(m[3]), int(m[4])), reverse=True)
        if a == b or a > 4:
            continue
        label = re.sub(r"\bConf\.?\s*", "Conference ", m[2], flags=re.I)
        label = re.sub(r"\bDiv\.?\s*", "Division ", label, flags=re.I)
        label = re.sub(r"\bQuarters?(?:-?finals?)?\b", "Quarterfinals", label, flags=re.I)
        label = re.sub(r"^(?:NW |SE |SW |NE )", "", label, flags=re.I)
        if label.lower() == "league":
            label = "Final"
        if re.search(r"centennial|royal bank|hewitt|national|regional|sutherland|\bSC\b", label, re.I) or link == "Sutherland Cup":
            continue
        won = m[1].lower() == "won"
        yield label, name if won else None, None if won else link, None if won else name, link if won else None, a, b, "games won"


def seasons(league, years, dry, write, quote):
    """Emit the same scoped legacy load as the other minor-hockey leagues."""
    import csv

    seed = Path(__file__).resolve().parents[2] / "db/seed/hockey_ojhl_club.csv"
    with seed.open(encoding="utf-8") as f:
        eras = list(csv.DictReader(f))
    history, title, rev = cached("league", TITLE)
    for year in years:
        main = [row for row in eras if row["league"] == league and int(row["first_year"]) <= year <= int(row["last_year"])]
        split = [row for row in eras if row["league"] == "ojhlcchl" and year == SPLIT
                 and int(row["first_year"]) <= year <= int(row["last_year"])] if league == "ojhl" else []
        article = F.season_title(league, year)
        text, page, revision = cached("season", article) if year >= 1992 else ("", title, rev)
        if page == title or not revision:
            text, page, revision = "", title, rev
        provenance = f"enwiki:{page}@{revision}"
        rows = standings(text)
        if year == 2021:
            for row in rows:
                row["overall_winner"] = False  # z marks a conference winner in these tables
        members = {row["club"]: row for row in main}
        links = {row["team"]: row["link"] for row in rows}
        directory_rows = {club_name: (link, conference) for club_name, link, conference in directory(history)}
        present = {row["team"] for row in rows}
        fallback, groups, issues = [], [], []
        for name, row in members.items():
            if name in present and year not in (2014, 2021):
                continue
            club_text, club_title, club_rev = cached("club", row["article"])
            links.setdefault(name, row["article"] if club_rev else None)
            if year == 2025 and name in directory_rows:
                groups.append(dict(team=name, division="Overall", conference=directory_rows[name][1], rank=0,
                                   src=f"group membership: enwiki:{title}@{rev}"))
            for yr, stats, finish, rounds in history_standings(club_text):
                if yr != year or (year < 1992 and "CJBHL" not in P.clean(finish)):
                    continue
                div, conf, rank, overall_rank = history_groups(finish)
                if year == 2025 and name in directory_rows:
                    conf = directory_rows[name][1]
                src = f"club standings: enwiki:{club_title}@{club_rev}"
                if name not in present:
                    rows.append(dict(team=name, division=div, conference=conf, rank=rank or 0, src=src,
                                     overall_winner=overall_rank == 1, **stats))
                elif year == 2021 and overall_rank == 1:
                    next(row for row in rows if row["team"] == name)["overall_winner"] = True
                if year != 2021:
                    fallback.extend((*result, f"enwiki:{club_title}@{club_rev}") for result in history_series(rounds, name))
                break

        # A season or league table takes precedence over a sparse club article.
        standings_by_name = {row["team"]: row for row in rows}
        leaders = regular_leaders(history, year, league)
        regular = []
        for (name, link), points, bold in leaders:
            name = "Wellington Dukes" if name == "Welington Dukes" else name
            if bold:
                regular.append(name)
            if year == 2019:
                label = {"Wellington Dukes": "East", "Pickering Panthers": "North",
                         "Toronto Jr. Canadiens": "South", "Oakville Blades": "West"}[name]
                existing = standings_by_name.get(name)
                if existing:
                    existing.update(division=label + " Division", rank=1)
                    if existing.get("pts") is not None and existing["pts"] != points:
                        issues.append(("standings", f"{name}: league history prints {points} points; "
                                                    f"club history prints {existing['pts']}"))
                else:
                    rows.append(dict(team=name, division=label + " Division", conference=None, rank=1, pts=points,
                                     src=f"division leaders: enwiki:{title}@{rev}", overall_winner=bold))
        if not regular:
            winners = {row["team"] for row in rows if row.get("overall_winner")}
            # The Junior B club tables give ranks for only part of each field.
            if len(winners) == 1:
                regular = sorted(winners)
            elif len(winners) > 1:
                issues.append(("standings", "More than one club history gives first overall: " + ", ".join(sorted(winners))))

        played, bad = playoff_results(text, year)
        issues.extend(("playoffs", line) for line in bad)
        eligible = {**members, **{row["club"]: row for row in split}}

        def match(name, link):
            if name and name.strip(" *†‡") in eligible:
                return name.strip(" *†‡")
            for needle in (link, name):
                if not needle:
                    continue
                target = re.sub(r"[^a-z0-9]", "", needle.lower().replace("canadians", "canadiens"))
                exact = [n for n, row in eligible.items()
                         if target in {re.sub(r"[^a-z0-9]", "", field.lower())
                                       for field in (n, links.get(n) or "", row["article"], row["display"])}]
                if len(exact) == 1:
                    return exact[0]
            aliases = {"Lakeshore": "Toronto Lakeshore Patriots", "Hamilton": "Hamilton Red Wings",
                       "Coubourg": "Cobourg Cougars", "Stouffvile": "Stouffville Spirit",
                       "Halliburton": "Haliburton County Huskies", "Markhalm Royals": "Markham Royals",
                       "St. Michaels": "St. Michael's Buzzers",
                       "Toronto Lakeshore Patriots": "Toronto Patriots" if year >= 2014 else "Toronto Lakeshore Patriots",
                       "Collingwood Blues (2020)": "Collingwood Blues", "Collingwood Blues (2020–)": "Collingwood Blues",
                       "Villanova": "Villanova Knights", "Huntsville-Muskoka": "Huntsville-Muskoka Otters",
                       "Trenton": "Trenton Sting" if year < 2007 else "Trenton Hercs" if year <= 2008 else "Trenton Golden Hawks"}
            for token in (link, name):
                if token in aliases and aliases[token] in eligible:
                    return aliases[token]
            if year == 2019 and link == "Haliburton County Huskies":
                return "Whitby Fury"
            if year >= 2020 and link == "Collingwood Blues (1988–2011)":
                return "Collingwood Blues"
            if year < 1992:
                aliases = {"Dixie Beehives": "Dixie Beehives (Junior B)", "Milton Merchants": "Milton Flyers",
                           "Burlington Cougars": "Burlington Mohawks", "Burlington Mohawks": "Burlington Cougars"}
                if link in aliases and aliases[link] in eligible:
                    return aliases[link]
            return P.P.match_name(name, eligible) if name else None

        results = {}
        for entries in ([(*row, provenance) for row in played], fallback):
            for label, a, al, b, bl, aw, bw, kind, source in entries:
                win, loss = match(a, al), match(b, bl)
                stage = round_label(label, league, year)
                if not win or not loss or win == loss:
                    issues.append(("playoffs", f"{stage}: {a or al} {aw}–{bw} {b or bl}"))
                    continue
                pair = frozenset((win, loss))
                key = (pair, stage.casefold())
                # A club history can abbreviate a round differently from its opponent.
                if source != provenance:
                    key = next((k for k in results if k[0] == pair), key)
                if key in results:
                    existing = results[key]
                    if (existing[1], existing[3], existing[4]) != (win, aw, bw):
                        issues.append(("playoffs", f"{stage}: conflicting results for {win} and {loss}"))
                        if existing[-1] != provenance and existing[1] == win:
                            results[key] = (*existing[:3], aw if aw == existing[3] else None,
                                            bw if bw == existing[4] else None, *existing[5:])
                    continue
                results[key] = (stage, win, loss, aw, bw, kind, source)

        contenders = league_results(history, year, league)
        printed, printed_link = P.champion_of(text)
        champion = match(printed, printed_link) if printed else None
        if contenders:
            listed = match(*contenders[0])
            if champion and champion != listed:
                issues.append(("champion", f"Season article names {champion}; league history names {listed}"))
            champion = champion or listed
            if len(contenders) == 2 and listed == champion:
                finalist = match(*contenders[1])
                final_stage = trophy(league, year) + " Final"
                key = (frozenset((champion, finalist)), final_stage.casefold())
                if champion and finalist:
                    if key not in results:
                        results[key] = (final_stage, champion, finalist, None, None, "games won", f"enwiki:{title}@{rev}")
        final_source = provenance
        if league == "ojhl" and year == 2025:
            national, np, nr = cached("national", "2026 Centennial Cup")
            if re.search(r"\[\[Toronto Patriots\]\].*championship in 2026", national):
                champion, final_source = "Toronto Patriots", f"enwiki:{np}@{nr}"
        if league == "ojhl" and year == SPLIT:
            shared = section(text, "Buckland Cup")
            cross = next((RESULT.match(P.clean(line).strip(" :*")) for line in shared.splitlines()
                          if line.startswith(":") and not line.startswith("::")), None)
            if cross and "Oakville Blades" in cross[1] and "Newmarket Hurricanes" in cross[2]:
                results[(frozenset(("Oakville Blades", "Newmarket Hurricanes")), "buckland cup final")] = (
                    "Buckland Cup Final", "Oakville Blades", "Newmarket Hurricanes", int(cross[3]), int(cross[5]),
                    "games won", provenance)

        if not text and year >= 1992:
            issues.append(("coverage", "English Wikipedia has no standalone season source. Retained corroborated league and club history."))
        if year < 1992 and not rows:
            issues.append(("coverage", "No regular-season standings published in the archived league and club articles."))
        print(f"{league} {year}: clubs={len(main)} standings={len(rows)} series={len(results)} "
              f"playoff champion={champion} regular champions={', '.join(regular)}")
        for page_kind, detail in dict.fromkeys(issues):
            print(f"  {page_kind}: {detail}")
        if dry:
            continue

        def values(*fields):
            return "(" + ", ".join("null" if x is None else str(x) if isinstance(x, int) else quote(x) for x in fields) + ")"

        schema = "legacy_wikipedia_hockey_minor"
        out = ["begin;"]
        out.extend(f"delete from {schema}.{table} where league = {quote(league)} and season = {year};"
                   for table in ("season", "team_season", "game", "standing", "series", "unparsed"))
        out.append(f"insert into {schema}.season (league, season, page_title, teams, fetched_on, champion, "
                   f"champion_link, champion_basis, revision_id) values "
                   + values(league, year, page, len(main), F.RUN_DATE, champion,
                            links.get(champion), final_source if champion else None, revision) + ";")
        if regular:
            regular_sql = ", ".join(quote(name) for name in regular)
            out.append(f"update {schema}.season set regular_champions = array[{regular_sql}] "
                       f"where league = {quote(league)} and season = {year};")
        for name in members:
            out.append(f"insert into {schema}.team_season (league, season, team_name, link_title) values "
                       + values(league, year, name, links.get(name)) + ";")
        retained = {(row["team"], row["division"]): row for row in groups + rows}
        for row in retained.values():
            if row["team"] not in members:
                raise ValueError(f"Missing club seed for {league} {year}: {row['team']}")
            out.append(f"insert into {schema}.standing values "
                       + values(league, year, row["team"], row["division"], row["conference"], row["rank"],
                                *(row.get(k) for k in ("gp", "w", "l", "t", "otl", "sol", "pts", "gf", "ga")),
                                links.get(row["team"]), None, row.get("src", f"standings table: {provenance}")) + ";")
        for label, win, loss, aw, bw, kind, source in results.values():
            rank = ordering(label)
            score = (aw, bw, None, None) if kind == "games won" else (None, None, aw, bw)
            out.append(f"insert into {schema}.series values "
                       + values(league, year, label, rank, win, loss, *score, kind, source) + ";")
        for page_kind, detail in dict.fromkeys(issues):
            out.append(f"insert into {schema}.unparsed values " + values(league, year, page_kind, detail) + ";")
        write("\n".join(out + ["commit;"]) + "\n")


def ordering(label):
    lower = label.lower()
    if "buckland cup final" in lower:
        return 8
    if "buckland trophy final" in lower or "championship final" in lower:
        return 7
    if "conference final" in lower or "rd of 4" in lower:
        return 6
    if "division final" in lower:
        return 4
    if lower.startswith("semifinal"):
        return 6
    if "semifinal" in lower or "second" in lower or "round 2" in lower or "round of 8" in lower:
        return 3
    if "quarter" in lower or "first" in lower or "round 1" in lower or "round of 16" in lower:
        return 2
    return 1
