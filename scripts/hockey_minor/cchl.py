"""Central Canada league and club records from archived English Wikipedia revisions."""
import csv
import json
from pathlib import Path
import re

import parse as P

LEAGUE_TITLE = "Central Canada Hockey League"
SEED = Path(__file__).resolve().parents[2] / "db" / "seed"
STAT = ("gp", "w", "l", "t", "otl", "sol", "pts", "gf", "ga")
SEASON = re.compile(r"((?:19|20)\d\d)\s*[-–—]\s*(?:\d{4}|\d\d)\b")
DASH = r"[-–—:]"
BREAK = r"<br\s*/?>|\n+"
GROUP = re.compile(r"\b(Robinson|Yzerman|East(?:ern)?|West(?:ern)?)\b(?:\s+division)?$", re.I)
PLACE = re.compile(r"^(\d+)(?:st|nd|rd|th)(?:\s+of\s+\d+)?\s*(?:in\s+)?(.*)$", re.I)
PLAYOFF = re.compile(r"\b(won|lost)\s+(?:(?:the|in)\s+)*(?P<round>(?:[\w.]+\s+){0,4}?"
                     r"(?:play.?in|first round|quarter[- ]?finals?|semi[- ]?finals?|finals?))\b(?P<result>.*)", re.I)
SCORE = re.compile(rf"\b([0-4])\s*{DASH}\s*([0-4])\b")
LEAGUE_FINISH = re.compile(r"^(?:overall|OHDJHL|CJHL|CCHL|CHL)$", re.I)
ALIASES = {"buckinghambeavers": "Buckingham Castors", "ottawajuniorsenators": "Ottawa Jr. Senators",
           "ottawamwrangers": "Rockland Nationals", "ottawajrsenators": "Ottawa Jr. Senators",
           "pembrokecas": "Pembroke C&A's", "smithfalls": "Smiths Falls Bears",
           "kanatastallions": "Kanata Lasers", "hullbeavers": "Hull Castors"}


def key(value):
    return re.sub(r"[^a-z0-9]", "", value.lower())


def tidy(value):
    value = re.sub(r"<abbr\b[^>]*>(.*?)</abbr[^>]*>", r"\1", value, flags=re.I)
    value = re.sub(r"\{\{\s*abbr\s*\|([^|{}]+)\|[^{}]*\}\}", r"\1", value, flags=re.I)
    value = re.sub(r"\{\{\s*colou?r\s*\|[^|{}]+\|([^{}]+)\}\}", r"\1", value, flags=re.I)
    return P.clean(value)


def sources(raw, kind):
    manifest = json.loads((raw / f"{kind}-revisions.json").read_text(encoding="utf-8"))
    return {title: (P.strip_comments((raw / kind / row["file"]).read_text(encoding="utf-8")), row)
            for title, row in manifest.items() if not row.get("missing")}


def citation(record):
    return f"enwiki:{record['resolved']}@{record['revision_id']}"


def ranges():
    with (SEED / "hockey_cchl_club.csv").open(encoding="utf-8") as f:
        return list(csv.DictReader(f))


def clubs_in(eras, y):
    if y == 2020:
        return []
    return [r for r in eras if int(r["first_year"]) <= y and (not r["last_year"] or y <= int(r["last_year"]))]


def club_name(clubs, name, link=None):
    """Resolve a name or article within one season, retaining distinct clubs with shared historical names."""
    display = {key(r["display"]): r["display"] for r in clubs}
    for candidate in (name, link):
        if not candidate:
            continue
        lookup = key(candidate)
        if lookup in display:
            return display[lookup]
        alias = ALIASES.get(lookup)
        if alias:
            matches = {r["display"] for r in clubs
                       if r["display"] == alias or r["article_title"] == alias}
            if len(matches) == 1:
                return matches.pop()
    for article in (link, name):
        matches = {r["display"] for r in clubs if article == r["article_title"] and article != LEAGUE_TITLE}
        if len(matches) == 1:
            return matches.pop()
    return P.P.match_name(name, display.values()) if name else None


def sections(text, pattern):
    hs = [(pos, heading) for pos, level, heading in P.headings(text) if level == 2]
    for (pos, heading), (end, _) in zip(hs, hs[1:] + [(len(text), "")]):
        if re.search(pattern, heading, re.I):
            yield text[pos:end]


def values(cells, columns):
    return {field: P.intof(tidy(cells[i])) for field, i in columns.items() if i < len(cells)}


def columns(headers):
    return {field: i for i, label in enumerate(headers) if (field := P.COLS.get(label))
            or (field := {"GAMES": "gp", "WON": "w", "LOST": "l", "TIED": "t",
                          "GOALS FOR": "gf", "GOALS AGAINST": "ga"}.get(label))}


def division(label):
    group = GROUP.search(label.strip())
    return group[1].capitalize() + " Division" if group else None


def standings(text):
    """Read combined W–L records, split stat columns and division bands in the season table."""
    for section in sections(text, r"regular season|standings"):
        for _, _, table in P.leaf_tables(section):
            label = "Overall"
            header = None
            place = 0
            for kind, cells in P.rows_of(table)[1]:
                names = [tidy(c) for c in cells]
                if len(names) == 1 and (group := division(names[0])):
                    label, place = group, 0
                elif kind == "h" and "Team" in names:
                    header = [re.sub(r"\s*[-–—]\s*", "-", n.upper()) for n in names]
                    ix = columns(header)
                    combined = next((i for i, h in enumerate(header) if h.startswith("W-L-")), None)
                elif kind == "d" and header and len(cells) == len(header):
                    team, link, _ = P.team_of(cells[header.index("TEAM")])
                    if not team:
                        continue
                    stats = values(cells, ix)
                    if combined is not None:
                        labels = header[combined].split("-")
                        record = re.findall(r"\d+", names[combined])
                        if len(record) != len(labels):
                            continue
                        stats.update({P.COLS[k]: int(v) for k, v in zip(labels, record)})
                        stats["gp"] = sum(map(int, record))
                    if "GF-GA" in header:
                        goals = re.findall(r"\d+", names[header.index("GF-GA")])
                        if len(goals) == 2:
                            stats["gf"], stats["ga"] = map(int, goals)
                    if stats.get("w") is None or stats.get("l") is None:
                        continue
                    place += 1
                    rank = P.intof(names[header.index("RANK")]) if "RANK" in header else place
                    yield team, link, label, rank, stats


def club_rows(text):
    """Club season tables also use alternating-row syntax and unstyled header cells."""
    text = re.sub(r"^\{\{alternating rows table[^\n]*\}\}\s*$", "{|", text, flags=re.I | re.M)
    text = re.sub(r"^\{\{end\}\}\s*$", "|}", text, flags=re.I | re.M)
    for _, _, table in P.leaf_tables(text):
        header = None
        for _, cells in P.rows_of(table)[1]:
            tokens = [tidy(c).upper() for c in cells]
            if tokens and tokens[0] in ("SEASON", "YEAR") and {"W", "L"} <= set(tokens):
                header = tokens
                ix = columns(tokens)
                finish = next((i for i, t in enumerate(tokens) if t in ("FINISH", "REGULAR SEASON", "STANDING")), None)
                post = next((i for i, t in enumerate(tokens) if t in ("POST-SEASON", "POSTSEASON", "PLAYOFFS")), None)
            elif header and len(cells) >= len(header) and (m := SEASON.match(tokens[0])):
                vals = values(cells, ix)
                if vals.get("w") is None or vals.get("l") is None:
                    continue
                finish_text = cells[finish] if finish is not None else ""
                result = cells[post] if post is not None else ""
                yield int(m[1]), vals, finish_text, result


def ranks(finish):
    """A printed division place and an overall place are independent."""
    found = {}
    for part in re.split(BREAK, finish):
        place = PLACE.match(tidy(part))
        if place and LEAGUE_FINISH.fullmatch(place[2]):
            found["Overall"] = int(place[1])
        elif place:
            group = {"CJHL-R": "Robinson Division", "CJHL-Y": "Yzerman Division"}.get(place[2]) or division(place[2])
            if group:
                found[group] = int(place[1])
    return found


def league_finals(text):
    for section in sections(text, r"^league championships$"):
        for _, _, table in P.leaf_tables(section):
            for kind, cells in P.rows_of(table)[1]:
                if kind == "d" and len(cells) >= 2 and re.fullmatch(r"\d{4}", tidy(cells[0])):
                    winner, loser = (cells[1:3] + [""])[:2]
                    if "cancel" not in tidy(winner).lower():
                        yield int(tidy(cells[0])) - 1, winner, loser


def round_name(name, trophy):
    label = name.lower()
    if re.search(r"play.?in|prelim|seeding", label):
        return "Play-in", 1
    if re.search(r"quarter|first round|round 1", label):
        return "Quarterfinals", 2
    if re.search(r"semi|round 2", label):
        return "Semifinals", 3
    if re.search(r"final|championship|round 3", label):
        return trophy + " Final", 6
    return None, None


def club_series(result):
    for line in re.split(BREAK, result):
        link = re.search(r"\[\[([^|\]#]+)", line)
        match = PLAYOFF.search(tidy(line))
        if not match:
            continue
        tail = match["result"]
        scores = SCORE.search(tail)
        opponent = re.search(r"\b(?:against|to|over)\s+([^,;(]+)", tail, re.I)
        name = opponent[1].strip() if opponent else None
        if link or name:
            total = tuple(sorted(map(int, scores.groups()), reverse=True)) if scores else (None, None)
            yield match[1].lower() == "won", match["round"], name or link[1], link[1] if link else None, total


def matching_stats(a, b):
    return all(a.get(k) is None or b.get(k) is None or a[k] == b[k] for k in ("gp", "w", "l", "pts"))


def league_data(raw, years):
    text, root = sources(raw, "league")[LEAGUE_TITLE]
    finals = {y: (winner, loser) for y, winner, loser in league_finals(text)}
    articles = {kind: sources(raw, kind) for kind in ("season", "club")}
    season_sources = {int(SEASON.match(title)[1]): data for title, data in articles["season"].items()}
    with (SEED / "hockey_cchl_playoff_prose.csv").open(encoding="utf-8") as f:
        supplemental = list(csv.DictReader(f))
    history = {}
    for title, (body, record) in articles["club"].items():
        if title != record["resolved"] or title == LEAGUE_TITLE:
            continue
        for y, vals, finish, result in club_rows(body):
            history.setdefault(y, {})[title] = (vals, ranks(finish), result, citation(record))
    eras = ranges()
    for y in years:
        clubs = clubs_in(eras, y)
        body, record = season_sources.get(y, (text, root))
        src = citation(record)
        trophy = "Art Bogart Cup" if 1972 <= y < 2007 else "Bogart Cup"
        table_rows, series, issues = {}, {}, []

        def add_series(label, winner, loser, score, basis, official=False):
            if not winner or not loser or winner == loser:
                return
            label, stage = round_name(label, trophy)
            if not stage:
                return
            pair = (stage, *sorted((winner, loser)))
            old = series.get(pair)
            new = (label, stage, winner, loser, *score, basis)
            if old and (old[2:4] != new[2:4] or old[4] is not None and new[4] is not None and old[4:6] != new[4:6]):
                issues.append(("playoffs", f"{label}: {old[2]} and {old[3]} have conflicting results in {old[6]} and {basis}"))
                if not official:
                    return
            if not old or official or old[4] is None:
                series[pair] = new

        season_standings = list(standings(body)) if record is not root else []
        for name, link, group, rank, vals in season_standings:
            team = club_name(clubs, name, link)
            if not team:
                issues.append(("standings", f"Unmatched club: {name}"))
                continue
            table_rows[team, group] = (rank, vals, src)

        for title, (vals, places, result, source) in history.get(y, {}).items():
            team = club_name(clubs, title)
            if not team:
                continue
            published = {group: row for (name, group), row in table_rows.items() if name == team}
            if published and not matching_stats(next(iter(published.values()))[1], vals):
                issues.append(("standings", f"{team}: results differ in {src} and {source}"))
                places = {}
            if published:
                for group, (rank, published_vals, basis) in published.items():
                    if matching_stats(published_vals, vals):
                        # Only fill omissions from an independently matching record.
                        full = {**vals, **{k: v for k, v in published_vals.items() if v is not None}}
                        table_rows[team, group] = (rank, full, basis)
                if set(published) != {"Overall"}:
                    places = {k: v for k, v in places.items() if k == "Overall"}
            for group, place in (places or ({} if published else {"Overall": 0})).items():
                table_rows.setdefault((team, group), (place, vals, source))
            for won, label, opponent, link, score in club_series(result):
                other = club_name(clubs, opponent, link)
                add_series(label, team if won else other, other if won else team, score, source)

        bracket_stages = set()
        if record is not root:
            for postseason in sections(body, r"bogart cup play.?offs|^post.?season$"):
                brackets, unpaired = P.bracket_series(postseason, marked_ties=True)
                issues.extend(("playoffs", value) for value in unpaired)
                for label, a, alink, sa, b, blink, sb in brackets:
                    stage = round_name(label, trophy)[1]
                    if stage:
                        bracket_stages.add(stage)
                    names = a, b
                    a, b = club_name(clubs, a, alink), club_name(clubs, b, blink)
                    if not a or not b:
                        issues.append(("playoffs", f"{label}: unmatched bracket club in {' / '.join(names)}"))
                    if sa == sb:
                        continue
                    winner, loser = (a, b) if sa > sb else (b, a)
                    add_series(label, winner, loser, (max(sa, sb), min(sa, sb)), src, official=True)
        for pair, result in list(series.items()):
            if pair[0] in bracket_stages and result[6] != src:
                # A club history can collapse a play-in into the first round or give a different opponent.
                issues.append(("playoffs", f"{result[0]}: {result[2]} and {result[3]} do not match the published bracket"))
                del series[pair]

        for item in supplemental:
            if int(item["season"]) != y:
                continue
            a, b = item["winner"], item["loser"]
            if not club_name(clubs, a) or not club_name(clubs, b):
                raise ValueError(f"{y}: invalid playoff prose clubs {a} / {b}")
            label = item["round"]
            basis = citation(articles[item["source"]][item["article_title"]][1])
            score = tuple(int(item[f"{side}_wins"]) if item[f"{side}_wins"] else None for side in ("winner", "loser"))
            if label.endswith("(cancelled)"):
                series[0, *sorted((a, b))] = (label, None, a, b, *score, basis)
            else:
                add_series(label, a, b, score, basis)

        winner, runner = finals.get(y, ("", ""))
        champion = club_name(clubs, *P.team_of(winner)[:2])
        runner = club_name(clubs, *P.team_of(runner)[:2])
        if champion and runner:
            pair = (6, *sorted((champion, runner)))
            score = series[pair][4:6] if pair in series and series[pair][2] == champion else (None, None)
            add_series("Final", champion, runner, score, citation(root), official=pair not in series or series[pair][2] != champion)
        regular = sorted({team for (team, group), (rank, _, _) in table_rows.items() if group == "Overall" and rank == 1})
        if len(regular) > 1:
            issues.append(("standings", f"Conflicting first overall places: {', '.join(regular)}"))
            regular = []
        yield y, clubs, record, champion, regular, table_rows, series, sorted(set(issues))


def load_league(raw, run_date, years, dry, schema, q, n, write):
    league_record = sources(raw, "league")[LEAGUE_TITLE][1]
    for y, clubs, record, champion, regular, rows, series, issues in league_data(raw, years):
        print(f"cchl {y}: clubs={len(clubs)} standings={len({team for team, _ in rows})} "
              f"series={len(series)} champion={champion or '-'} regular={', '.join(regular) or '-'} issues={len(issues)}")
        if dry:
            continue
        league = "'cchl'"
        out = ["begin;"]
        out.extend(f"delete from {schema}.{table} where league = {league} and season = {y};"
                   for table in ("season", "team_season", "game", "standing", "series", "unparsed"))
        winners = "array[" + ", ".join(map(q, regular)) + "]::text[]" if regular else "null"
        basis = citation(league_record) if champion else None
        out.append(f"insert into {schema}.season (league, season, page_title, teams, fetched_on, champion, champion_basis, "
                   f"regular_champions, revision_id) values ({league}, {y}, {q(record['resolved'])}, {len(clubs)}, "
                   f"{q(run_date)}, {q(champion)}, {q(basis)}, {winners}, {record['revision_id']});")
        for c in clubs:
            out.append(f"insert into {schema}.team_season (league, season, team_name, link_title) "
                       f"values ({league}, {y}, {q(c['display'])}, {q(c['article_title'])});")
        for (team, group), (rank, vals, src) in sorted(rows.items()):
            stats = ", ".join(n(vals.get(k)) for k in STAT)
            out.append(f"insert into {schema}.standing values ({league}, {y}, {q(team)}, {q(group)}, null, "
                       f"{n(rank or 0)}, {stats}, {q(None)}, null, {q(src)});")
        for label, stage, winner, loser, ww, lw, src in sorted(series.values()):
            out.append(f"insert into {schema}.series values ({league}, {y}, {q(label)}, {n(stage)}, {q(winner)}, "
                       f"{q(loser)}, {n(ww)}, {n(lw)}, null, null, {q('cancelled' if stage is None else 'games won')}, {q(src)});")
        for kind, issue in issues:
            out.append(f"insert into {schema}.unparsed values ({league}, {y}, {q(kind)}, {q(issue)});")
        write("\n".join(out + ["commit;"]) + "\n")


def load_national(raw, run_date, years, dry, schema, q, write):
    national = sources(raw, "national")
    memorial = sources(raw, "memorial")
    evidence = {"national": national, "memorial": memorial, "club": sources(raw, "club")}
    editions = {
        (competition, int(title.split()[0])): record
        for competition, pages in (("centennial", national), ("memorial", memorial))
        for title, (_, record) in pages.items()
    }
    eras = ranges()
    with (SEED / "hockey_cchl_national.csv").open(encoding="utf-8") as f:
        entries = list(csv.DictReader(f))
    for entry in entries:
        edition = int(entry["edition"])
        y = edition - 1
        if years and edition not in years:
            continue
        competition, club, result = entry["competition"], entry["club"], entry["result"]
        match = next(r for r in clubs_in(eras, y) if r["display"] == club)
        record = editions[competition, edition]
        basis = evidence[entry["source"]][entry["article_title"]][1]
        league = q(competition + "_cchl")
        print(f"{competition} {edition}: {club}, {result} ({citation(basis)})")
        if dry:
            continue
        champion = club if result == "Champion" else None
        write(f"""begin;
delete from {schema}.team_season where league = {league} and season = {y};
delete from {schema}.season where league = {league} and season = {y};
insert into {schema}.season
  (league, season, page_title, teams, fetched_on, champion, champion_basis, revision_id)
values ({league}, {y}, {q(record['resolved'])}, 1, {q(run_date)}, {q(champion)}, {q(citation(basis))}, {record['revision_id']});
insert into {schema}.team_season (league, season, team_name, link_title, affiliation, affiliation_links)
values ({league}, {y}, {q(club)}, {q(match['article_title'])}, {q(result)}, {q(citation(basis))});
commit;
""")
