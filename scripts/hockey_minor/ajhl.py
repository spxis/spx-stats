"""AJHL source layouts for the minor-league loader (English Wikipedia, CC BY-SA 4.0)."""
import csv
import json
import re
from collections import defaultdict
from pathlib import Path

import parse as P
from season import Clubs, lk

ROOT = Path(__file__).resolve().parents[2]
LEAGUE = "Alberta Junior Hockey League"
CUPS = (
    (1963, "AJHL Championship"),
    (1964, "Carling O'Keefe Cup"),
    (1997, "Rogers Wireless Cup"),
    (2007, "Enerflex Cup"),
    (2012, "Gas Drive Cup"),
    (2017, "Inter Pipeline Cup"),
)
SCORE = r"(\d+)\s*[:–—-]\s*(\d+)"
RESULT = re.compile(
    r"^(Won|Lost)\s+(?:the\s+)?"
    r"((?:(?:Div(?:ision(?:al)?)?\.?|Cross[- ]?over)\s+)?"
    r"(?:preliminary(?: series| round)?|wild[ -]?card|(?:\d+(?:st|nd|rd|th)|first|second|third) round|"
    r"quarter[ -]?finals?|semi[ -]?finals?|finals?|(?:AJHL|league) (?:championship|finals?)))\b"
    r"\s*[,.:]?\s*(.*)$", re.I,
)


def source(page):
    return f"enwiki:{page['resolved']}@{page['revid']}"


def tables(text):
    text = P.strip_comments(text)
    text = re.sub(r"^\{\{alternating rows table\b[^\n]*\}\}[ \t]*$", "{| class=wikitable", text, flags=re.I | re.M)
    text = re.sub(r"^\{\{end\}\}[ \t]*$", "|}", text, flags=re.I | re.M)
    text = re.sub(r"\{\{(?:font color|colour)\|[^|{}]+\|([^{}]+)\}\}", r"\1", text, flags=re.I)
    return text


def numeric(value):
    value = P.clean(value).replace(",", "")
    return int(value) if value.isdecimal() else None


def division_of(text):
    m = re.search(r"\b(North|South|Northern|Southern)\b", text, re.I)
    if m:
        return m[1].title() + " Division"
    return "Overall"


def record_rows(text):
    """Read club-history rows with the team's published finish and playoff text."""
    text = tables(text)
    hs = P.headings(text)
    for start, _, table in P.leaf_tables(text):
        if any("British Columbia Hockey League" in h for h in P.heading_path(hs, start)):
            continue
        _, rows = P.rows_of(table)
        if not rows:
            continue
        fields = [P.clean(c).upper() for c in rows[0][1]]
        if fields[:2] != ["SEASON", "GP"] or not {"W", "L"}.issubset(fields):
            continue
        for _, cells in rows[1:]:
            cells = [re.sub(r"<sup\b[^>]*>.*?</sup>", "", c, flags=re.I) for c in cells]
            m = re.match(r"((?:19|20)\d{2})[–—-](?:\d{4}|\d{2})(?!\d)", P.clean(cells[0]))
            if not m or len(cells) < 4 or "BCHL" in cells[0]:
                continue
            values = dict(zip(fields, cells))
            stats = {key: numeric(values[h]) for h, key in P.COLS.items() if h in values}
            finish = next((P.clean(values[h]) for h in ("FINISH", "STANDING", "REGULAR SEASON") if h in values), "")
            other = re.search(r"\b(?:BCHL|SJHL|RMJHL|PCJHL|Peace-Cariboo)\b", finish, re.I)
            if other:
                continue
            ambiguous = numeric(values.get("T/OTL", ""))
            if ambiguous is not None:
                # A positive combined value cannot be split when the record is ambiguous.
                if ambiguous == 0:
                    stats["t"] = 0
                else:
                    stats["combined_losses"] = ambiguous
            playoffs = next((values[h] for h in ("PLAYOFFS", "POST-SEASON", "POSTSEASON") if h in values), "")
            yield int(m[1]), stats, finish, playoffs


def club_series(text, team, clubs, provenance):
    for part in re.split(r"<br\s*/?>|;\s*", P.strip_comments(text), flags=re.I):
        cleaned = P.clean(part)
        m = RESULT.match(cleaned)
        if not m:
            continue
        result, label, rest = m.groups()
        score = re.search(SCORE, rest)
        if not score:
            continue
        away = re.sub(r"\s*(?:against|vs\.?|over)\s+", " ", rest, flags=re.I)
        away = re.sub(SCORE, "", away).strip(" (),.:-–")
        away = re.sub(r"^(?:vs\.?|against|over)\s+", "", away, flags=re.I)
        match = re.search(r"\[\[([^|\]#]+)", part)
        opponent = clubs.find(away, match[1].strip() if match else None)
        a, b = map(int, score.groups())
        if not opponent or opponent == team or a == b:
            continue
        winner, loser = (team, opponent) if result.lower() == "won" else (opponent, team)
        yield dict(round=label, winner=winner, loser=loser, ww=max(a, b), lw=min(a, b), src=provenance)


def saints_results(text):
    """Ordered series from the Saints' separate playoff history."""
    section = re.search(r"^===\s*Playoff record\s*===\s*\n(.*?)(?=^==|\Z)", text, re.I | re.M | re.S)
    if not section:
        return
    for block in re.split(r"(?m)^\*(?=\d{4} )", section[1]):
        heading, _, body = block.partition("\n")
        lines = [P.clean(line.lstrip(":")) for line in body.splitlines() if line.startswith(":")]
        matches = []
        for line in lines:
            m = re.match(r"(.+?) defeated (.+?) (\d+)-games-to-(\d+|none)\b", line, re.I)
            if m:
                matches.append(m.groups())
        if not heading or not matches:
            continue
        year = int(heading[:4]) - 1
        for winner, loser, a, b in matches:
            yield year, dict(round="Playoffs", winner=winner, loser=loser,
                             ww=int(a), lw=0 if b.lower() == "none" else int(b))


def cup_name(year):
    return next(name for first, name in reversed(CUPS) if year >= first)


def round_name(label, year):
    raw = P.tidy_round(label).lower().replace("-", "")
    if raw == "playoffs":
        return "Playoffs", None
    if "championship" in raw or re.fullmatch(r"(?:round 4|finals?|league finals?)", raw):
        return cup_name(year) + " Final", 6
    if "quarterfinal" in raw:
        return "Quarterfinals", 2
    if "semifinal" in raw:
        return "Semifinals", 3
    if "division final" in raw or "div. final" in raw:
        return "Division Finals", 4
    if raw == "round 3":
        return "Semifinals", 3
    if raw == "round 2":
        return "Quarterfinals", 2
    if "second round" in raw:
        return "Second Round", 2
    if "preliminary" in raw or "wild" in raw:
        return "Preliminary Round", 0
    return "First Round", 1


def listed_finals(league):
    text = league["text"].split("League champions by year", 1)[1].split("== National championships", 1)[0]
    for found in re.finditer(r"^\|\s*(\d{4})\s*\|\|([^\n]*)$", text, re.M):
        y, rest = found.groups()
        cells = [y, *rest.split("||")]
        champ = P.clean(cells[1]).strip()
        if "Not awarded" in champ:
            continue
        yield int(y) - 1, champ, P.clean(cells[2]) if len(cells) > 2 else ""


def read_cache(cache):
    pages = {}
    for filename in ("initial", "older-seasons", "clubs", "supplemental"):
        with (Path(cache) / f"{filename}.json").open() as f:
            pages.update(json.load(f))
    return pages


def run(cache, years, dry, write):
    pages = read_cache(cache)
    with (ROOT / "db/seed/hockey_ajhl_club.csv").open() as f:
        eras = list(csv.DictReader(f))
    club_pages = defaultdict(set)
    for e in eras:
        if e["franchise"] != "MAPLELEAFS":
            club_pages[e["franchise"]].add(e["article_title"])
    standings, playoff_lines = defaultdict(list), defaultdict(list)
    for key, titles in club_pages.items():
        for title in sorted(titles):
            page = pages[title]
            for y, stats, finish, playoffs in record_rows(page["text"]):
                era = next((e for e in eras if e["franchise"] == key and int(e["first_year"]) <= y <= int(e["last_year"])), None)
                if not era:
                    continue
                # Separate pages for a franchise's eras can overlap. Only the page of that era
                # supplies its line, except the Saints article, which also lists the Movers and Mets.
                if title != era["article_title"]:
                    continue
                name = era["club"]
                group = division_of(finish)
                rank_text = finish
                if group == "Overall" and "in division" in finish:
                    rank_text = re.sub(r"\b\d+(?:st|nd|rd|th) in division", "", finish, flags=re.I)
                rank = re.search(r"\b(\d+)(?:st|nd|rd|th)\b", rank_text, re.I)
                first = bool(re.search(r"\b1st\s+(?:of \d+[,]?\s+)?(?:overall|place|AJHL)\b", finish, re.I))
                if stats.get("w") is not None and stats.get("l") is not None:
                    standings[y].append(dict(stats, team=name, division=group, conference=None,
                                             rank=int(rank[1]) if rank else 0, first=first,
                                             src=source(page), link=title))
                if playoffs:
                    playoff_lines[y].append((name, playoffs, source(page)))

    saints = pages["St. Albert Saints"]
    saints_series = defaultdict(list)
    for year, item in saints_results(saints["text"]):
        saints_series[year].append(dict(item, src=source(saints)))

    league = pages[LEAGUE]
    finals = {y: (w, l, source(league)) for y, w, l in listed_finals(league)}
    # The founding club's article supplies the playoff-only 1963–64 final.
    inaugural = pages["Calgary Cowboys (AJHL)"]
    if "three games to one" in inaugural["text"]:
        finals[1963] = ("Calgary Buffaloes", "Calgary Cowboys", source(inaugural))

    for y in years or range(1963, 2027):
        label = f"{y}–{(y+1)%100:02} AJHL season"
        page = pages.get(label, {"missing": True})
        text = tables(page.get("text", ""))
        teams = {}
        for e in eras:
            if int(e["first_year"]) <= y <= int(e["last_year"]):
                teams[e["club"]] = {"link": e["article_title"]}
        clubs = Clubs([dict(team=name, **values) for name, values in teams.items()])
        # A redirect shared by two original Edmonton entries cannot identify either one by itself.
        clubs.by_link = {lk(v["link"]): k for k, v in teams.items()
                         if sum(w["link"] == v["link"] for w in teams.values()) == 1}
        std = {r["team"]: r for r in standings[y]}
        notes = []
        regular = re.split(r"(?im)^==\s*(?:scoring leaders|leading goaltenders|post[- ]season|playoffs)\s*==", text, 1)[0]
        found, bad = P.parse_standings(regular, ohl=True, goals_required=False)
        notes.extend(("standings", entry) for entry in bad)
        for r in found:
            team = clubs.find(r["team"], r["link"])
            if not team:
                notes.append(("standings", f"{source(page)}: unmapped team {r['team']}"))
                continue
            old = std.get(team, {})
            # The season table has precedence. A same-season club table can add goals
            # where the league table did not print that column and the record matches.
            if all(old.get(k) == r.get(k) for k in ("gp", "w", "l", "pts")):
                for stat in ("gf", "ga"):
                    if stat in old:
                        r.setdefault(stat, old[stat])
            std[team] = dict(r, team=team, src=source(page), first=old.get("first", False), division=r["division"].title())
        # The departing clubs' own articles can give partial records as they stood in
        # February, outside the published overall table of the eleven finishing clubs.
        if y == 2023:
            for team, r in std.items():
                if r["src"] != source(page):
                    r.update(rank=0, first=False, division="Overall", partial=True)
        for r in std.values():
            if "combined_losses" not in r:
                continue
            # In the ties era, a combined column can be called ties only when the
            # article explicitly prints the pre-shootout scoring pattern.
            n = r.pop("combined_losses")
            if y >= 2006:
                r["otl"] = n
            elif y < 1991:
                r["t"] = n
            else:
                notes.append(("standings", f"{r['src']}: {r['team']} lists {n} ties/overtime losses together"))
        infobox = next(iter(P.templates(text, r"Infobox sports season\b")), "")
        fields = P.kv_of(infobox)
        declared = P.clean(fields.get("season_champs", "") or fields.get("season_champions", ""))
        if not declared:
            prose = P.clean(text)
            declared = next((name for name in teams if re.search(
                rf"\b{re.escape(name)} finished the regular season in (?:first|1st) place overall\b", prose, re.I)), None)
        declared = clubs.find(declared) if declared else None
        first = {r["team"] for r in std.values() if r.get("first")}
        # The Rustlers article lists five regular-season titles, some without a remaining standing row.
        rustlers = pages["Red Deer Rustlers"]["text"]
        titles = re.search(r"(?im)^:.*Regular season titles won:.*$", rustlers)
        if titles and "Red Deer Rustlers" in teams and any(
            xy == y % 100 for xy in (int(m[-2:]) for m in re.findall(r"(\d{2,4})[–-]\d{2}\b", titles[0]))
        ):
            first.add("Red Deer Rustlers")
        first = sorted(first)
        if len(first) > 1 and not declared:
            notes.append(("regular champions", "Conflicting published first-place finishes: " + ", ".join(first)))
        regular_champions = [declared] if declared else first if len(first) == 1 else []

        postseason = re.split(r"(?im)^==\s*(?:post[- ]season|playoffs)\s*==", text, 1)
        postseason = re.split(r"(?im)^==[^=]", postseason[1], 1)[0] if len(postseason) > 1 else ""
        bracket, odd = P.bracket_series(postseason, marked_ties=True)
        notes.extend(("bracket", entry) for entry in odd)
        series = {}
        for rd, ta, la, a, tb, lb, b in bracket:
            team_a, team_b = clubs.find(ta, la), clubs.find(tb, lb)
            if not team_a or not team_b or team_a == team_b or a == b:
                notes.append(("bracket", f"{rd}: {ta} {a}–{b} {tb}"))
                continue
            w, l = (team_a, team_b) if a > b else (team_b, team_a)
            series[frozenset((w, l))] = dict(round=rd, winner=w, loser=l, ww=max(a, b), lw=min(a, b), src=source(page))
        champ, runner, basis = finals.get(y, (None, None, None))
        if y == 1965 and runner == "Edmonton Canadians":
            runner = "Edmonton Western Movers"
        champ, runner = clubs.find(champ), clubs.find(runner)
        final_pair = frozenset((champ, runner))
        candidates = defaultdict(list)
        for team, text_line, provenance in playoff_lines[y]:
            for item in club_series(text_line, team, clubs, provenance):
                candidates[frozenset((team, item["loser"] if team == item["winner"] else item["winner"]))].append(item)
        for item in saints_series[y]:
            w, l = clubs.find(item["winner"]), clubs.find(item["loser"])
            if w and l and w != l:
                candidates[frozenset((w, l))].append(dict(item, winner=w, loser=l))
        for pair, items in candidates.items():
            if (bracket and pair not in series) or y == 2020:
                continue
            options = {(i["winner"], i["ww"], i["lw"]) for i in items}
            if pair in series:
                official = series[pair]
                if options != {(official["winner"], official["ww"], official["lw"])}:
                    notes.append(("playoffs", f"{official['winner']} vs {official['loser']}: club and season results differ"))
                continue
            item = items[0]
            if len(options) != 1:
                notes.append(("playoffs", f"{' / '.join(sorted(pair))}: conflicting club results {sorted(options)}"))
                if len({i["winner"] for i in items}) != 1:
                    continue
                item = dict(item, **{field: item[field] if len({i[field] for i in items}) == 1 else None
                                     for field in ("ww", "lw")})
            if pair == final_pair and item["winner"] != champ:
                notes.append(("playoffs", f"{champ} vs {runner}: club result disagrees with the league champion"))
                continue
            series[pair] = item
        if champ and runner:
            if final_pair not in series:
                score = (3, 1) if y == 1963 else (None, None)
                series[final_pair] = dict(round="Final", winner=champ, loser=runner, ww=score[0], lw=score[1], src=basis)
            elif series[final_pair]["winner"] != champ:
                notes.append(("playoffs", f"{champ} vs {runner}: postseason bracket disagrees with the league champion"))
                series[final_pair].update(winner=champ, loser=runner, ww=None, lw=None, src=basis)
            series[final_pair]["round"] = "Final"
        for r in series.values():
            r["round"], r["no"] = round_name(r["round"], y)
            r["kind"] = "wins"
        # The legacy source retains the split-column ambiguity. Core omits an
        # irreconcilable GP value so its record constraint remains meaningful.
        for r in std.values():
            if r.get("partial"):
                r["src"] += " partial"
        print(f"ajhl {y}: {len(teams)} clubs, {len(std)} standings, {len(series)} series, {champ or '—'}, "
              f"regular champion {', '.join(regular_champions) or '—'}, {len(notes)} issues")
        if not dry:
            write("ajhl", y, list(std.values()), series.values(), (), notes, champ, teams.get(champ, {}).get("link"), basis,
                  teams=[dict(team=name, **values) for name, values in teams.items()], n_teams=len(teams),
                  regular_champions=regular_champions or None,
                  page_title=page.get("resolved") if not page["missing"] else LEAGUE)
