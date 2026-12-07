"""BCHL season and club tables within the Wikipedia minor-hockey loader."""
import csv
import json
import re
from collections import defaultdict
from pathlib import Path

import parse as P

SEED = Path(__file__).resolve().parents[2] / "db" / "seed" / "hockey_bchl_club.csv"
YEAR = re.compile(r"^(\d{4})[–-]\d{2,4}$")
MARK = re.compile(r"^[xyzep]+\s*[–-]\s*", re.I)
BREAK = r"<br\s*/?\s*>"
RECORD = re.compile(r"^\d+(?:\s*[–-]\s*\d+){2,4}$")
NUMBER = re.compile(r"\d[\d,]*")


def plain(text):
    return P.clean(re.sub(r"\{\{\s*abbr\|((?:\[\[[^]]+\]\]|[^|{}])+?)\|[^{}]+\}\}", r"\1", text, flags=re.I)).strip(" '")


def number(text):
    return P.intof(text) if NUMBER.fullmatch(text) else None


def cache_pages(cache, folder):
    """Resolved article title, Wikidata item and revision from the cached API responses."""
    pages, aliases = {}, {}
    for file in sorted((Path(cache) / folder).glob("*.json")):
        query = json.loads(file.read_text(encoding="utf-8"))["query"]
        for row in query.get("normalized", []) + query.get("redirects", []):
            aliases[row["from"]] = row["to"]
        for row in query["pages"]:
            if not row.get("missing") and row.get("revisions"):
                pages[row["title"]] = row
    return pages, aliases


def article_text(page):
    return P.strip_comments(page["revisions"][0]["slots"]["main"]["content"]) if page else ""


def league_finals(text):
    """League champions and runners-up, in the season ending in the printed year."""
    for _, _, table in P.leaf_tables(text):
        if "League runner-up" not in table:
            continue
        for kind, cells in P.rows_of(table)[1]:
            if kind == "d" and len(cells) == 3 and re.fullmatch(r"\d{4}", plain(cells[0])):
                yield int(plain(cells[0])) - 1, plain(cells[1]), plain(cells[2])


def alignment(label):
    label = label.strip()
    if re.fullmatch(r".+ conference", label, re.I):
        return "Overall", label.title()
    if re.fullmatch(r".+ (?:division|pod)", label, re.I):
        parent = re.match(r"^(Coastal|Interior) (?:East|West) Division$", label, re.I)
        return label.title(), parent[1].title() + " Conference" if parent else None
    return "Overall", None


def roster_alignment(text):
    """Division membership from the roster table when standings rank whole conferences."""
    for _, _, table in P.leaf_tables(text):
        rows = P.rows_of(table)[1]
        if not rows or [plain(c) for c in rows[0][1]][:3] != ["Conference", "Division", "Team"]:
            continue
        conference = division = None
        for _, cells in rows[1:]:
            group_cells = cells[:-3] if len(cells) >= 3 else cells
            dimensions = [plain(cell) for cell in group_cells]
            if len(dimensions) == 2 and dimensions[0] in ("Coastal", "Interior"):
                conference, division = dimensions
            elif len(dimensions) == 1 and dimensions[0] in ("East", "West"):
                division = dimensions[0]
            if conference and division and len(cells) in (3, 4, 5):
                name, link, _ = P.team_of(cells[-3])
                yield name, link, f"{conference} {division} Division", f"{conference} Conference"


def alternating_tables(text):
    """Read the alternating-rows template as an ordinary table."""
    text = re.sub(r"(?im)^\{\{alternating rows table[^\n]*\}\}\s*$", "{|", text)
    return re.sub(r"(?im)^\{\{end\}\}\s*$", "|}", text)


def standings(text, year):
    """Regular-season table records, including the compact W-L-T-OTL format."""
    text = alternating_tables(text)
    headings = P.headings(text)
    for pos, _, table in P.leaf_tables(text):
        path = P.heading_path(headings, pos)
        if not any(re.search(r"standings|regular season", h, re.I) for h in path):
            continue
        if any(re.search(r"leader|goaltenders|player statistics|playoffs|scoring|attendance", h, re.I) for h in path):
            continue
        caption, rows = P.rows_of(table)
        caption = caption.rsplit("|", 1)[-1].strip()
        division, conf = alignment(caption)
        if division == "Overall" and not conf:
            conf = P.group_names(headings, pos)
        rank = 0
        parent = None
        cols = []
        for kind, cells in rows:
            labels = [plain(c) for c in cells]
            if len(cells) == 1:
                label = labels[0]
                if re.search(r"\b(?:division|conference|pod)$", label, re.I):
                    division, conf = alignment(label)
                    if conf and division == "Overall":
                        parent = conf
                    elif parent and division in ("Island Division", "Mainland Division"):
                        conf = parent
                    rank = 0
                continue
            if kind == "h":
                cols = [c.upper().replace(".", "").strip() for c in labels]
                continue
            if len(cols) != len(cells):
                continue
            data = {P.COLS[c]: number(v) for c, v in zip(cols, labels) if c in P.COLS}
            for col, val in zip(cols, labels):
                if col in ("T/O/S", "OTL/T") and year >= 2019:
                    # Recent BCHL results end in a win or loss. The table combines both kinds of extra-time loss.
                    data["otl"] = number(val)
                elif RECORD.fullmatch(val) and re.fullmatch(r"W[–-]L(?:[–-](?:T|OTL|SOL)){1,3}", col):
                    for key, n in zip(re.split(r"[–-]", col), re.split(r"\s*[–-]\s*", val)):
                        data[P.COLS[key]] = int(n)
            if data.get("w") is None or data.get("l") is None or data.get("pts") is None:
                continue
            rank += 1
            if "gp" not in data:
                data["gp"] = sum(data.get(k) or 0 for k in ("w", "l", "t", "otl", "sol"))
            name, link, _ = P.team_of(MARK.sub("", cells[0]))
            yield dict(team=name, link=link, division=division, conference=conf, rank=rank,
                       regular_champion=bool(re.match(r"^[xye]*z\s*[–-]", labels[0], re.I)), **data)


def club_records(text):
    """Historical club standings and playoff notes from the season-by-season tables."""
    text = alternating_tables(text)
    headings = P.headings(text)
    for pos, _, table in P.leaf_tables(text):
        path = P.heading_path(headings, pos)
        if not any(re.search(r"season.by.season|season records", label, re.I) for label in path):
            continue
        _, rows = P.rows_of(table)
        cols = []
        for _, cells in rows:
            labels = [plain(c).upper() for c in cells]
            if {"GP", "W", "L"}.issubset(labels) and not YEAR.fullmatch(labels[0]):
                cols = labels
                continue
            year = YEAR.fullmatch(labels[0]) if labels else None
            if not year or not cols:
                continue
            # Vernon's tables have separate regular-season and playoff columns and put the year in a header cell.
            if cols[0] == "FINISH" and len(cells) == len(cols) + 2:
                labels = ["SEASON", "DIVISION", *cols]
            else:
                labels = cols
            if len(cells) != len(labels):
                continue
            values = {}
            for key, value in zip(labels, cells):
                values.setdefault(key, value)
            record = {P.COLS[key]: number(plain(val)) for key, val in values.items() if key in P.COLS}
            if record.get("gp") is None or record.get("w") is None or record.get("l") is None:
                continue
            places = [plain(value) for value in re.split(BREAK, values.get("FINISH", values.get("RESULTS", "")), flags=re.I)]
            yield int(year[1]), record, places, plain(values.get("DIVISION", "")), values.get("PLAYOFFS", values.get("RESULT", ""))


def club_standing(record, finish, division):
    place = re.match(r"(\d+)(?:st|nd|rd|th)(?: of \d+)?(?:\s*[,;]?\s*(?:in\s+)?)?(.*)", finish, re.I)
    if not place:
        return None
    group = division if division and division != "—" else place[2]
    group = re.sub(r"^(?:the\s+)|\s*\([^)]*\)$", "", group, flags=re.I)
    if group in ("BCJHL-C", "BCHL-C"):
        group = "Coastal"
    elif group in ("BCJHL-I", "BCHL-I"):
        group = "Interior"
    if group.lower() in ("coastal", "interior", "island", "mainland", "alberta"):
        group += " Division"
    div, conf = alignment(group)
    return dict(division=div, conference=conf, rank=int(place[1]), **record)


def regular_champions(text):
    """Explicit season champions can include one in each of two separate competitions."""
    match = re.search(r"^\|\s*season_champs\s*=([^\n]*)", text, re.M | re.I)
    cell = match[1] if match else ""
    award = re.search(r"^[ \t]*[*;]+[ \t']*Ron Boileau Memorial Trophy[^\n:]*:[' ]*([^\n]*)(?:\n\*\*[ \t]*([^\n]+))?", text, re.M | re.I)
    if award and (award[1].strip() or award[2]):
        name, link, _ = P.team_of(award[1].strip() or award[2])
        name = re.sub(r",\s*\d+\s+pts.*$", "", name, flags=re.I)
        if name:
            yield name, link
    for part in re.split(BREAK, cell or "", flags=re.I):
        name, link, _ = P.team_of(part)
        if name:
            yield name, link


def playoffs(text, linked=False):
    """Use the existing bracket parser on BCHL playoff sections and exclude regional cups."""
    hs = P.headings(text)
    for pos, body in P.templates_at(text, P.BRACKET_NAME):
        path = P.heading_path(hs, pos)
        data = P.kv_of(body)
        if any(re.search(r"Doyle Cup|Western Canada Cup|Mowat Cup|Rocky Mountain Challenge", h, re.I) for h in path):
            continue
        if not linked and not (any(re.search(r"playoffs?|post.season|Fred Page Cup", h, re.I) for h in path)
                               or "Fred Page Cup" in data.get("rd4", "")):
            continue
        alberta = any(h == "Alberta Division" for h in path)
        by_label = {plain(data.get(f"rd{i}", "")) or f"Round {i}": i for i in range(1, 7)}
        for label, a, al, sa, b, bl, sb in P.bracket_series("{{" + body + "}}", marked_ties=True)[0]:
            if sa == sb:
                continue
            rnd = by_label[label]
            if alberta:
                label = "Alberta " + label
            elif re.fullmatch(r"Finals?", label, re.I) or "Fred Page Cup Final" in label:
                label = "Fred Page Cup Final"
            elif re.fullmatch(r"Rogers BCHL Cup Finals?", label, re.I):
                label = "Rogers BCHL Cup Final"
            yield (label, rnd, a, al, sa, b, bl, sb) if sa > sb else (label, rnd, b, bl, sb, a, al, sa)


def historical_series(cell):
    """Head-to-head game-win totals explicitly given in a club's Playoffs cell."""
    cell = re.sub(r"<ref[^>]*?/>|<ref[^>]*>.*?</ref>", "", cell, flags=re.S)
    for part in re.split(BREAK + r"|;\s*", cell, flags=re.I):
        links = re.findall(r"\[\[([^]|#]+)(?:#[^]|]*)?(?:\|([^]]+))?\]\]", part)
        displayed = plain(part)
        match = re.match(r"^(Lost|Won|Fred Page Cup Champions)\s*(.*?),?\s*(\d+)\s*[–-]\s*(\d+)\s*(.*)$", displayed, re.I)
        if not match or re.search(r"round.robin|doyle|mowat|abbott|royal bank|centennial|\(OT\)|goals", displayed, re.I):
            continue
        result, label, a, b, tail = match.groups()
        label = label.strip(" ,")
        if not tail.startswith(("(", "vs", ",")):
            continue
        opponent = links[-1] if links else (plain(tail).strip(" ,()"), None)
        won = result.lower() != "lost"
        yield label, opponent[1] or opponent[0], opponent[0], int(a), int(b), won, "default" in displayed.lower()


def season_rows(cache, league_article, club_finder, selected):
    """Combine league-season records with club histories, keeping source disagreements."""
    finals = {y: (w, l) for y, w, l in league_finals(league_article)}
    pages, aliases = cache_pages(cache, "clubs")
    history, history_aliases = cache_pages(cache, "history")
    revisions, revision_aliases = cache_pages(cache, "revisions")
    pages.update(history)
    aliases.update(history_aliases)
    seeds = list(csv.DictReader(SEED.open(encoding="utf-8")))
    records = {title: list(club_records(article_text(page))) for title, page in pages.items()}
    for year, title in selected:
        teams = {}
        for seed in seeds:
            if not int(seed["first_year"]) <= year <= int(seed["last_year"]):
                continue
            article = seed["article_title"]
            teams[seed["display"]] = (article, aliases.get(article, article), seed["franchise"])
        clubs = club_finder([{"team": team, "link": article} for team, (article, _, _) in teams.items()])
        origins = {resolved: team for team, (_, resolved, _) in teams.items()}
        season_page = revisions.get(revision_aliases.get(title, title))
        text = article_text(season_page) if season_page else ""
        league_rows = {}
        results = {}
        issues = []
        regular = set()
        final_table = finals.get(year)
        champion = final_winner = final_loser = None

        def find(name, link=None):
            return (clubs.find(name) or origins.get(aliases.get(link, link))
                    or clubs.find(MARK.sub("", name), link)) if name else None

        def add_series(label, rnd, winner, loser, ww, lw, src, kind=None):
            if not winner or not loser or winner == loser:
                issues.append(("playoffs", f"{label}: {winner} {ww}–{lw} {loser} ({src})"))
                return
            label = P.tidy_round(re.sub(r"semi-finals?", "Semifinals",
                                       re.sub(r"quarter-finals?", "Quarterfinals", label, flags=re.I), flags=re.I))
            if re.fullmatch(r"(?:Fred Page Cup )?Finals?", label, re.I):
                label = "Fred Page Cup Final"
            pair = frozenset((winner, loser))
            key = (pair, label) if label.startswith(("Alberta ", "Round robin")) else (pair, "")
            old = results.get(key)
            if old:
                if (old[2], old[3], old[4], old[5]) != (winner, loser, ww, lw) and ww is not None:
                    issues.append(("playoffs", f"{label}: {winner} {ww}–{lw} {loser} disagrees with {old[6]} ({src})"))
                return
            results[key] = (label, rnd, winner, loser, ww, lw, src, kind)

        for row in standings(text, year):
            name = find(row["team"], row["link"])
            if not name:
                issues.append(("standing", f"Unmapped season-table team {row['team']}"))
                continue
            if row["regular_champion"]:
                regular.add(name)
            league_rows[name] = {**row, "src": season_page["title"]}
        linked = history.get("2008 Fred Page Cup Playoffs") if year == 2007 else None
        for page in [p for p in (season_page, linked) if p]:
            for label, rnd, w, wl, ww, l, ll, lw in playoffs(article_text(page), linked=page is linked):
                winner, loser = find(w, wl), find(l, ll)
                if winner and loser:
                    add_series(label, rnd, winner, loser, ww, lw, page["title"])
                else:
                    issues.append(("playoffs", f"{label}: unmapped {w} {ww}–{lw} {l} ({page['title']})"))

        for name, link in regular_champions(text):
            club = find(name, link)
            if club:
                regular.add(club)
            else:
                issues.append(("regular champion", f"Unmapped regular-season champion {name}"))
        if year == 2007 and "regular season winners" in article_text(linked):
            regular.add("Nanaimo Clippers")
        if year == 1977:
            regular.add("Merritt Centennials")  # league history identifies this club when describing the Doyle Cup
        if year == 2008 and re.search(r"Vernon Vipers\]\] finished the regular season in 1st place overall", text):
            issues.append(("regular champion", "The season article names Victoria in its infobox and Vernon in the prose."))
            # The season table and the 2009 national tournament article both support Victoria.
            regular.add("Victoria Grizzlies")
        if final_table:
            final_winner, final_loser = (find(team) for team in final_table)
            if year == 1978 and final_winner is None:
                final_winner = find("Bellingham Ice Hawks")
            champion = final_winner
            if year == 1977 and "crowning Nanaimo as the playoff champion" in league_article:
                champion = "Nanaimo Clippers"
                issues.append(("champion", "The league history names Nanaimo; the championship table names Merritt, which was excused from the league playoffs."))
                final_winner = champion
            if not final_winner or not final_loser:
                issues.append(("champion", f"Unmapped final: {final_table[0]} / {final_table[1]}"))

        published_bracket = bool(results)
        club_first = set()
        for team, (article, resolved, franchise) in teams.items():
            extra = {
                ("bchl:RICHMOND", "Richmond Sockeyes"): "Richmond Sockeyes",
                ("bchl:RICHMOND", "Langley Chiefs"): "Chilliwack Chiefs (1990–2006)",
                ("bchl:POWELL", "Abbotsford Flyers"): "Abbotsford Flyers",
                ("bchl:COWICHAN", "Victoria Warriors"): "Cowichan Valley Capitals",
                ("bchl:COLTS", "Chilliwack Colts"): "Trail Smoke Eaters",
                ("bchl:ICEHAWKS", team): "Trail Smoke Eaters",
            }.get((franchise, team))
            sources = list(dict.fromkeys(filter(None, (extra, resolved))))
            if franchise == "bchl:MERRITT" and year < 1973:
                sources = ["Kamloops Rockets"]
            for source in sources:
                for rec_year, record, places, div, cell in records.get(source, ()):
                    if rec_year != year:
                        continue
                    row = club_standing(record, places[0], div)
                    if row:
                        existing = league_rows.get(team)
                        if not existing:
                            league_rows[team] = {**row, "src": source, "link": article}
                        elif all(existing.get(k) == row.get(k) for k in ("w", "l", "pts")):
                            for key in ("gf", "ga", "gp"):
                                if existing.get(key) is None and row.get(key) is not None:
                                    existing[key] = row[key]
                                    existing["src"] = season_page["title"] + "; " + source if season_page else source
                    if year != 2020 and any(re.fullmatch(r"1st(?: of \d+)?[ ,]+(?:OMJHL|OJHL|BCJHL|BCHL)", place, re.I)
                                            for place in places):
                        club_first.add(team)
                    candidates = historical_series(cell) if not published_bracket and year < 2020 else ()
                    for label, opponent, link, a, b, won, default in candidates:
                        other = find(opponent, link)
                        winner, loser, ww, lw = (team, other, a, b) if won else (other, team, b, a)
                        if other and (ww > lw or default):
                            if "champions" in plain(cell).lower() and not label:
                                label = "Fred Page Cup Final"
                            if not label:
                                continue
                            label = re.sub(r"^div\.?\s+", "Division ", label, flags=re.I)
                            label = re.sub(r"^(?:in|the)\s+", "", label, flags=re.I)
                            rnd = P.round_stage(label)
                            add_series(label, rnd, winner, loser, ww, lw, source, "default" if default else None)
                    break
                if team in league_rows:
                    break

        if year == 1977 and final_winner and final_loser and "the series stood at 2 games to 1" in article_text(pages.get("Nanaimo Clippers", {})):
            add_series("Fred Page Cup Final", 6, final_winner, final_loser, 2, 1, "Nanaimo Clippers", "default")
        if year == 1978 and final_winner and final_loser and "four-games-to-none over the Kamloops Rockets" in article_text(pages.get("Bellingham Blazers", {})).replace("[[Kamloops Rockets]]", "Kamloops Rockets"):
            add_series("Fred Page Cup Final", 6, final_winner, final_loser, 4, 0, "Bellingham Blazers")
        if final_winner and final_loser:
            add_series("Fred Page Cup Final", 6, final_winner, final_loser, None, None, "British Columbia Hockey League")
        for team, link, division, conference in roster_alignment(text):
            row = league_rows.get(find(team, link))
            if row is None:
                continue
            if row["conference"] in ("Interior East Conference", "Interior West Conference"):
                issues.append(("standing", f"{team}: standings caption says {row['conference']}; the roster table identifies a division."))
            elif row["division"] == "Overall" and row["conference"] == conference:
                row["src"] = "conference rank: " + row["src"]
            row["division"], row["conference"] = division, conference
        if not regular and len(club_first) == 1:
            regular.update(club_first)
        elif club_first - regular:
            issues.append(("regular champion", "Club histories name a different league leader: " + ", ".join(sorted(club_first - regular))))
        if not regular and year < 1972 and len(league_rows) == len(teams) and all(
            r["division"] == "Overall" and not r["conference"] for r in league_rows.values()
        ):
            # The club histories print league ranks for these undivided seasons.
            first = [name for name, row in league_rows.items() if row["rank"] == 1]
            if len(first) == 1:
                regular.add(first[0])
        yield year, teams, season_page, league_rows, results, champion, sorted(regular), issues


def national_finals(text):
    """Read the national finals without interpreting a single-game score as series wins."""
    for _, _, table in P.leaf_tables(text):
        if not re.search(r"Eastern Finalist|! Year !! Champion !! Runner-up", table):
            continue
        multi = False
        for kind, cells in P.rows_of(table)[1]:
            if kind == "h":
                multi = "Eastern Finalist" in cells
                continue
            if len(cells) < 4 or not re.fullmatch(r"\d{4}", plain(cells[0])):
                continue
            score = re.match(r"^(\d+)\s*[–-]\s*(\d+)", plain(cells[3]))
            if not score:
                continue
            a, al, _ = P.team_of(cells[1])
            b, bl, _ = P.team_of(cells[2])
            sa, sb = map(int, score.groups())
            if multi:
                if sb > sa:
                    a, al, sa, b, bl, sb = b, bl, sb, a, al, sa
            else:
                sa, sb = 1, 0
            yield int(plain(cells[0])) - 1, a, al, b, bl, sa, sb


def national_entrants(text):
    """The tournament field and early national-bracket participants, excluding rolls of league winners."""
    hs = P.headings(text)
    for pos, body in P.templates_at(text, r"#invoke:\s*sports table\s*\|\s*main\b"):
        if any(re.search(r"round.robin|standings", h, re.I) for h in P.heading_path(hs, pos)):
            for key, cell in P.kv_of(body).items():
                if key.startswith("name_"):
                    yield P.team_of(cell)[:2]
    for pos, body in P.templates_at(text, P.BRACKET_NAME):
        if not any(re.search(r"playoffs|tournament|final", h, re.I) for h in P.heading_path(hs, pos)):
            continue
        for key, cell in P.kv_of(body).items():
            if re.fullmatch(r"rd\d+-team\d+", key) and cell:
                yield P.team_of(cell)[:2]
    for pos, _, table in P.leaf_tables(text):
        if not any(re.search(r"^Teams$|round.robin|standings", h, re.I) for h in P.heading_path(hs, pos)):
            continue
        for kind, cells in P.rows_of(table)[1]:
            if kind == "d":
                for cell in cells:
                    if re.search(r"\[\[", cell):
                        yield P.team_of(cell)[:2]
    for match in re.finditer(r"^\*\s*'''(\[\[.+?\]\])'''", text, re.M):
        if "Teams" in P.heading_path(hs, match.start()):
            yield P.team_of(match[1])[:2]


def national_rows(cache, cup_article, club_finder, regular_seasons):
    """BCHL national entries with the final for each edition they entered."""
    pages, _ = cache_pages(cache, "national")
    finals = {row[0]: row[1:] for row in national_finals(cup_article)}
    _, aliases = cache_pages(cache, "clubs")
    for page in sorted(pages.values(), key=lambda p: P.intof(p["title"])):
        year = P.intof(page["title"]) - 1
        teams = regular_seasons.get(year)
        if not teams:
            continue
        text = article_text(page)
        finder = club_finder([{"team": name, "link": None} for name in teams])
        aliases_by_team = defaultdict(set)
        for name, (article, resolved, _) in teams.items():
            aliases_by_team[article].add(name)
            aliases_by_team[resolved].add(name)
        aliases_by_team["Bellingham Blazers"].update(
            name for name, (_, _, key) in teams.items() if key == "bchl:BELLINGHAM1"
        )

        def matched(name, link):
            hit = finder.find(name)
            options = aliases_by_team.get(aliases.get(link, link), set())
            return hit or (next(iter(options)) if len(options) == 1 else None)

        entrants = {matched(name, link) for name, link in national_entrants(text)}
        entrants.discard(None)
        w, wl, l, ll, ww, lw = finals[year]
        tw, tl = matched(w, wl), matched(l, ll)
        entrants.update(team for team in (tw, tl) if team)
        if not entrants:
            continue
        teams_out = {name: teams[name][0] for name in sorted(entrants)}
        teams_out.setdefault(tw or w, wl)
        teams_out.setdefault(tl or l, ll)
        yield year, page, teams_out, entrants, tw or w, tl or l, ww, lw
