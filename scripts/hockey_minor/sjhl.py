"""SJHL standings and playoff evidence from the archived English Wikipedia revisions."""
import csv
import json
from pathlib import Path
import re

import parse as P

SEED = Path(__file__).resolve().parents[2] / 'db/seed/hockey_sjhl_club.csv'
LEAGUE = 'Saskatchewan Junior Hockey League'
SPAN = re.compile(r'^(\d{4})\s*[-–—]\s*\d{2,4}$')
LINK = re.compile(r'\[\[([^|#\]]+)')
LINE_BREAK = re.compile(r'<br\s*/?\s*>', re.I)
STAGES = {'Preliminary': 1, 'First Round': 1, 'Quarterfinals': 2, 'Semifinals': 3, 'Final': 4}
ALIASES = {
    'Battleford Barons': 'Battlefords North Stars', 'Battlefords Barons': 'Battlefords North Stars',
    'North Battleford Stars': 'Battlefords North Stars', 'North Battleford North Stars': 'Battlefords North Stars',
    'North Battleford': 'Battlefords North Stars', 'Battlefords': 'Battlefords North Stars',
    'Swift Current Indians': 'Swift Current Broncos (SJHL)', 'Swift Current Broncos': 'Swift Current Broncos (SJHL)',
    'Regina Blues': 'Regina Pat Blues', 'Regina Pat Blues': 'Regina Blues',
    'Lloydminster Lancers': 'Lloydminster Bobcats', 'Minot': 'Saskatoon Rage', 'Melford': 'Melfort Mustangs',
    'Saskatoon Titans': 'Kindersley Klippers', 'Saskatoon Macs': 'Saskatoon Olympics',
    'Creighton Bombers': 'Flin Flon Bombers', 'Hounds': 'Notre Dame Hounds',
}
for alias in ('Minot Americans', 'Minot Top Guns', "Beardy's Rage"):
    ALIASES[alias] = 'Saskatoon Rage'


def visible(cell):
    """Display text of evidence cells. References are unrelated to the cell's value."""
    cell = re.sub(r'\{\{(?:efn|sfn)[^{}]*\}\}', '', cell, flags=re.I)
    cell = re.sub(r'\{\{\s*(?:abbr|colour|font color)\s*\|([^{}]*)\}\}',
                  lambda m: m[1].split('|')[0 if 'abbr' in m[0].lower() else -1], cell, flags=re.I)
    return P.clean(re.sub(r'<[^>]*>', '', re.sub(r'<ref\b[^>]*?/>|<ref\b[^>]*>.*?</ref>', '', cell, flags=re.S | re.I)))


def source(record):
    return f"enwiki:{record['title']}@{record['revid']}"


def read_pages(cache, group):
    folder = Path(cache) / group
    records = json.loads((folder / 'fetched.json').read_text(encoding='utf-8'))
    return {name: (record, P.strip_comments((folder / record['file']).read_text(encoding='utf-8')))
            for name, record in records.items() if not record.get('missing') and not record.get('disambiguation')}


def tables(text):
    # The standings use both ordinary wikitables and this template as the table opener.
    text = re.sub(r'(?im)^\{\{alternating rows table\|[^\n]*\}\}', '{|', text)
    text = re.sub(r'(?im)^\{\{end\}\}[ \t]*$', '|}', text)
    text = re.sub(r'(?im)^\|\+(.*)$', lambda m: '|+' + visible(P.P.strip_attr(m[1])), text)
    for _, _, body in P.leaf_tables(text):
        yield P.rows_of(body)


def team_in(cell, year, eras):
    name = visible(cell)
    name = re.sub(r'^[xyze]{1,3}\s*[-–—]\s*', '', name, flags=re.I)
    links = LINK.findall(cell)
    options = (name.strip(' ,:;'), *links[:1])
    for option in options:
        for field in ('name', 'article'):
            matched = {row['name'] for row in eras if row[field].casefold() == option.casefold()}
            if len(matched) == 1:
                return matched.pop()
        if option in ALIASES:
            alias = ALIASES[option]
            matched = {row['name'] for row in eras if alias in (row['name'], row['article'])}
            if len(matched) == 1:
                return matched.pop()
    # Only unlinked, unambiguous contemporary shorthand can fall back to the shared name matcher.
    return P.P.match_name(options[0], [row['name'] for row in eras])


def finish(cell):
    """Read printed overall and division places separately, including a club's season summary."""
    ranks = {}
    for part in LINE_BREAK.split(cell):
        m = re.match(r'^(\d+)(?:st|nd|rd|th)(?: of \d+)?\s*(.*)$', visible(part), re.I)
        if not m:
            continue
        label = re.sub(r'^(?:in\s+)?(?:SA?JHL\b\s*)?', '', m[2], flags=re.I).strip()
        if label.lower() in ('', 'overall', 'league', 'in league'):
            ranks['Overall'] = int(m[1])
        elif label.lower() not in ('division', 'div'):
            group = re.sub(r'\s+div\.?$', '', label, flags=re.I)
            group = group if group.endswith(' Division') else group + ' Division'
            ranks[group] = int(m[1])
    return ranks


def columns(cells):
    return [re.sub(r'[.\s]+', '', visible(c)).upper() for c in cells]


def numbers(head, cells):
    out = {}
    for label, cell in zip(head, cells):
        col = P.COLS.get(label)
        if col is None and label in ('T/OTL', 'T-OTL'):
            col = 't'  # These combined columns occur in pre-OTL club records.
        if col:
            value = visible(cell)
            out[col] = int(value) if re.fullmatch(r'\d+', value) else None
    return out


def table_standings(text, year, eras):
    """Keep league-wide ranks and division ranks when both tables are printed."""
    start = re.search(r'^==\s*(?:Regular season(?: standings)?|Final standings)\s*==\s*$', text, re.M | re.I)
    if not start:
        return []
    text = re.split(r'^==[^=\n].*?==\s*$', text[start.end():], maxsplit=1, flags=re.M)[0]
    out = []
    for caption, rows in tables(text):
        head = next((cells for _, cells in rows if {'GP', 'W', 'L'} <= set(columns(cells))), None)
        if not head:
            continue
        cols = columns(head)
        index = cols.index('TEAM') if 'TEAM' in cols else 0
        group = next((g for g in (caption, visible(head[index])) if g.endswith(' Division')), 'Overall')
        rank = 0
        for _, cells in rows:
            if len(cells) <= cols.index('L') or cells == head:
                continue
            stats = numbers(cols, cells)
            if stats.get('gp') is None:
                continue
            name = team_in(cells[index], year, eras)
            if not name:
                raise ValueError(f'{year} standings club could not be matched: {cells[index]}')
            rank += 1
            printed = P.intof(visible(cells[cols.index('RANK')])) if 'RANK' in cols else None
            out.append((name, group, printed or rank, stats))
    return out


def current_divisions(text, eras):
    """The league's current team directory prints membership even without standings."""
    section = text.split('==Teams==', 1)[1].split('===Former===', 1)[0]
    out = {}
    for _, rows in tables(section):
        division = None
        for _, cells in rows:
            head = visible(cells[0])
            if len(cells) == 1 and head.endswith(' Division'):
                division = head
            elif division and len(cells) >= 4 and (name := team_in(cells[0], 2026, eras)):
                out[name] = division
    return out


def club_standings(text, eras):
    """Read standings and playoff cells from a club's dated SJHL rows."""
    for _, rows in tables(text):
        heads = [columns(c) for _, c in rows if {'SEASON', 'GP', 'W', 'L'} <= set(columns(c))]
        if not heads:
            continue
        cols = heads[0]
        if 'FINALRANKING' in cols:
            i = cols.index('FINALRANKING')
            cols = cols[:i] + ['DIVISION', 'LEAGUE'] + cols[i+1:]
        for _, cells in rows:
            m = SPAN.fullmatch(visible(cells[0]))
            if not m or (year := int(m[1])) not in eras:
                continue
            stats = numbers(cols, cells)
            if stats.get('gp') is None or stats.get('w') is None or stats.get('l') is None:
                continue
            by_label = dict(zip(cols, cells))
            ranks = {}
            for heading in ('FINISH', 'RESULTS', 'REGULARSEASON', 'DIVISION', 'OVERALL', 'LEAGUE', 'DIV.RANK', 'LEAGUERANK'):
                if heading in by_label and (heading != 'DIVISION' or visible(by_label[heading]) != '—'):
                    ranks.update(finish(by_label[heading]))
            postseason = next((by_label[key] for key in ('PLAYOFFS', 'POST-SEASON', 'POSTSEASON', 'PLAYOFFRESULTS') if key in by_label), '')
            yield year, eras[year], stats, ranks, postseason


def league_finals(text):
    """Read named champions and runners-up, keeping the trophy headers by era."""
    section = text.split('==League champions==', 1)[1].split('==Timeline of teams==', 1)[0]
    finals = {}
    trophy = None
    for _, rows in tables(section):
        for _, cells in rows:
            if len(cells) == 1 and ' Cup' in visible(cells[0]):
                trophy = visible(cells[0]).split(' (', 1)[0].strip()
                continue
            year = visible(cells[0])
            if re.fullmatch(r'\d{4}', year) and len(cells) >= 2:
                pair = tuple(cells[1:3]) if len(cells) >= 3 else (None, None)
                finals[int(year) - 1] = (*pair, trophy)
    return finals


def round_name(raw):
    n = re.sub(r'[- ]+', '', raw.lower())
    if 'quarterfinal' in n or n in ('round2', 'secondround'):
        return 'Quarterfinals'
    if 'semifinal' in n or n == 'round3':
        return 'Semifinals'
    if any(label in n for label in ('wildcard', 'preliminary', 'qualifying', 'playin')):
        return 'Preliminary'
    if n in ('round1', 'firstround'):
        return 'First Round'
    if 'final' in n or n == 'round4':
        return 'Final'
    return 'Playoffs'


SCORE = r'(\d+)\s*(?:[-–— ]*games?[-–— ]*)?(?:[-–—:]\s*|to\s+)(?:\s*to\s*[- ]*)?(\d+|none)'
SCORE_RE = re.compile(SCORE, re.I)
OUTSIDE_CUP = re.compile(r'\[\[(?:\d{4} )?(?:ANAVET|Abbott|Centennial|Royal Bank|Western Canada|Memorial) Cup', re.I)


def score_of(text):
    match = SCORE_RE.search(text)
    if not match:
        return None
    a, b = int(match[1]), 0 if match[2].lower() == 'none' else int(match[2])
    # A games-won tally is at most four here. Single-game goals do not become wins.
    return (max(a, b), min(a, b)) if max(a, b) <= 4 and a != b else None


def club_cell_series(cell, own, year, eras):
    for part in LINE_BREAK.split(cell):
        if OUTSIDE_CUP.search(part):
            break
        links = LINK.findall(part)
        text = visible(part)
        m = re.match(r'^(Won|Lost)\s+(quarter[- ]?finals?|semi[- ]?finals?|(?:league )?finals?|preliminary|wild[- ]?card|first round|qualifying round|play[- ]in (?:round|rd))\b', text, re.I)
        score = score_of(text)
        if m and links:
            other = team_in(links[-1], year, eras)
            if other and other != own:
                winner, loser = (own, other) if m[1].lower() == 'won' else (other, own)
                yield round_name(m[2]), winner, loser, *(score or (None, None))


def club_list_series(text, own_by_year, eras_by_year):
    """Read explicit club playoff runs, stopping at their first interleague matchup."""
    blocks = re.split(r'^\*+\s*(19\d\d|20\d\d)\b([^\n]*)\n', text, flags=re.M)
    for index in range(1, len(blocks), 3):
        year = int(blocks[index]) - 1
        if year not in own_by_year:
            continue
        own = own_by_year[year]
        games = []
        for line in blocks[index + 2].splitlines():
            if not line.startswith(':'):
                if line.strip():
                    break
                continue
            if OUTSIDE_CUP.search(line):
                break
            m = re.search(r'(.+?)\s+(?:defeated|beat)\s+(.+?)\s*[, ]\s*'+SCORE, visible(line.lstrip(':')), re.I)
            if not m or not score_of(m[0]):
                continue
            names = [team_in(part, year, eras_by_year[year]) for part in m.group(1, 2)]
            if not all(names) or own not in names or names[0] == names[1]:
                continue
            games.append((*names, *score_of(m[0])))
            if re.search(r'\bSA?JHL champions\b', visible(line), re.I):
                break
        endpoint = round_name(visible(blocks[index + 1]))
        if endpoint == 'Playoffs' and re.search(r'\bwon (?:league|SA?JHL)\b', visible(blocks[index + 1]), re.I):
            endpoint = 'Final'
        for pos, (winner, loser, ww, lw) in enumerate(games):
            # The exit round identifies the club's final domestic matchup. Earlier
            # rounds can be identified by the other team's own exit or a bracket.
            stage = endpoint if pos == len(games) - 1 else 'Playoffs'
            yield year, (stage, winner, loser, ww, lw)


def bracket(text, year, eras):
    start = re.search(r'^==\s*(?:Post-season|Playoffs)\s*==\s*$', text, re.M | re.I)
    if not start:
        return
    text = re.split(r'^==[^=\n].*?==\s*$', text[start.end():], maxsplit=1, flags=re.M)[0]
    rows, _ = P.bracket_series(text)
    rounds = {'Round 1': 'Quarterfinals', 'Round 2': 'Semifinals', 'Round 3': 'Final'}
    if year in (2017, 2018):
        rounds = {'Round 1': 'Preliminary', 'Round 2': 'Quarterfinals', 'Round 3': 'Semifinals', 'Round 4': 'Final'}
    for label, a, al, sa, b, bl, sb in rows:
        if 'ANAVET' in label.upper():
            continue
        a = team_in(al or a, year, eras)
        b = team_in(bl or b, year, eras)
        if a and b and a != b:
            winner, loser, ww, lw = (a, b, sa, sb) if sa >= sb else (b, a, sb, sa)
            yield rounds.get(label, round_name(label)), winner, loser, ww, lw


def seasons(cache):
    """Merge contemporary season tables, club histories and the league finals list."""
    with SEED.open(encoding='utf-8') as f:
        clubs = list(csv.DictReader(f))
    years = range(1968, 2027)
    eras = {y: [r for r in clubs if int(r['first_year']) <= y <= int(r['last_year'])] for y in years}
    league, history = read_pages(cache, 'league')[LEAGUE]
    finals = league_finals(history)
    season_pages = {int(t[:4]): page for t, page in read_pages(cache, 'season').items()}
    club_pages = {page[0]['title']: page for page in read_pages(cache, 'clubs').values()}
    divisions = current_divisions(history, eras[2026])
    standings = {y: {} for y in years}
    series = {y: {} for y in years}
    issues = {y: [] for y in years}
    explicit_winners = {y: set() for y in years}

    def keep_series(year, row, citation, priority):
        stage, a, b, sa, sb = row
        key = tuple(sorted((a, b)))
        series[year].setdefault(key, []).append((priority, stage, a, b, sa, sb, citation))

    for title, (record, text) in club_pages.items():
        own = {y: next(r['name'] for r in eras[y] if r['article'] == title)
               for y in years if any(r['article'] == title for r in eras[y])}
        citation = source(record)
        for year, name, stats, ranks, playoff_cell in club_standings(text, own):
            standings[year][name] = (stats, ranks, citation)
            for row in club_cell_series(playoff_cell, name, year, eras[year]):
                keep_series(year, row, citation, 2)
        for year, row in club_list_series(text, own, eras):
            keep_series(year, row, citation, 2)
        if title == 'Notre Dame Hounds':
            titles = re.search(r'^\|\s*reg_season_titles\s*=\s*(.*)$', text, re.M)
            if titles:
                for season in re.findall(r'\b(\d{4})[–-]\d{2}\b', titles[1]):
                    if int(season) in own:
                        explicit_winners[int(season)].add(own[int(season)])

    for year, (record, text) in season_pages.items():
        citation = source(record)
        printed = {}
        for name, group, rank, stats in table_standings(text, year, eras[year]):
            printed.setdefault(name, {})[group] = rank
            prior, places, _ = standings[year].get(name, ({}, {}, citation))
            if group == 'Overall' or name not in standings[year] or len(printed[name]) == 1:
                for col, value in stats.items():
                    if value is not None and prior.get(col) is not None and prior[col] != value:
                        issues[year].append(('standing', f'{name}: {col} differs in the club and season articles ({prior[col]} and {value})'))
                prior = prior | {k: v for k, v in stats.items() if v is not None}
            standings[year][name] = (prior, places, citation)
        for name, groups in printed.items():
            stats, places, citation = standings[year][name]
            if any(g != 'Overall' for g in groups):
                places = {g: v for g, v in places.items() if g == 'Overall'}
            standings[year][name] = (stats, places | groups, citation)
        published_series = list(bracket(text, year, eras[year]))
        if published_series:
            keys = {tuple(sorted(row[1:3])) for row in published_series}
            for key in series[year].keys() - keys:
                issues[year].append(('series', f'Club account reports {key[0]} / {key[1]}, absent from the season bracket'))
                del series[year][key]
        for row in published_series:
            keep_series(year, row, citation, 3)
        if year == 2019 and 'finished the regular season in first place overall' in text:
            lead = re.search(r'(\[\[[^\]]+\]\]) finished the regular season in first place overall', text)
            if lead:
                explicit_winners[year].add(team_in(lead[1], year, eras[year]))
        if year == 2023:
            # The championship article places the eight highest overall in seed order.
            for body in P.templates(text, P.BRACKET_NAME):
                values = P.kv_of(body)
                if values.get('rd1-seed1') == '1' and (top := team_in(values['rd1-team1'], year, eras[year])):
                    explicit_winners[year].add(top)
                    break

    for year in years:
        record = season_pages.get(year, (league, ''))[0]
        a, b, trophy = finals.get(year, (None, None, 'Canterra Seeds Cup'))
        champion = team_in(a, year, eras[year]) if a else None
        runner = team_in(b, year, eras[year]) if b else None
        if a and (not champion or not runner):
            raise ValueError(f'{year} final clubs could not be matched: {a}, {b}')
        if champion:
            keep_series(year, ('Final', champion, runner, None, None), source(league), 4)
        result = []
        for key, reports in sorted(series[year].items()):
            ordered = sorted(set(reports), key=lambda r: (r[0], r[1] != 'Playoffs', r[4] is not None, r[-1], r[1:4]), reverse=True)
            explicit = next((r for r in ordered if r[1] != 'Playoffs'), ordered[0])
            stage = explicit[1]
            a, b = explicit[2:4]
            pairs = [(p, x, z, ca, cb, src) for p, _, x, z, ca, cb, src in ordered if ca is not None]
            scores = {(x, z, ca, cb) for _, x, z, ca, cb, _ in pairs}
            ww = lw = None
            citation = explicit[-1]
            if scores:
                strongest = [v for v in pairs if v[0] == pairs[0][0]]
                agrees = {(x, z, ca, cb) for _, x, z, ca, cb, _ in strongest}
                if len(agrees) == 1 and (stage != 'Final' or (a, b) == strongest[0][1:3]):
                    _, a, b, ww, lw, citation = strongest[0]
                if len(scores) > 1 or ww is None:
                    found = ', '.join(f'{x} {ca}–{cb} {z}' for x, z, ca, cb in sorted(scores))
                    issues[year].append(('series', f'{stage}: published results differ for {key[0]} / {key[1]} ({found})'))
            incomplete = year == 2019 and (ww is None or ww < 4)
            if stage == 'Final':
                if (a, b) != (champion, runner):
                    issues[year].append(('series', f'{a} / {b}: club account calls this a final'))
                    stage = 'Playoffs'
                else:
                    stage = trophy + ' Final'
            result.append((stage, STAGES.get(stage, 4 if stage.endswith(' Cup Final') else None),
                           a, b, ww, lw, 'incomplete' if incomplete else 'games', citation))
        ranks = {team for team, (_, groups, _) in standings[year].items() if groups.get('Overall') == 1}
        if year > 2020:
            # Where the league-wide table exists, it takes precedence over club summaries.
            overall = {name for name, group, rank, _ in table_standings(season_pages.get(year, (None, ''))[1], year, eras[year])
                       if group == 'Overall' and rank == 1}
            ranks = overall or ranks
        winners = set() if year in (2020, 2026) else explicit_winners[year] or ranks
        if len(winners) == 1:
            name = next(iter(winners))
            for team, (stats, places, citation) in standings[year].items():
                if team == name:
                    standings[year][team] = (stats, places | {'Overall': 1}, citation)
                elif places.get('Overall') == 1:
                    issues[year].append(('standing', f'{team}: competing first-place claim; kept {name} from the league-wide evidence'))
                    standings[year][team] = (stats, {g: r for g, r in places.items() if g != 'Overall'}, citation)
        if len(winners) > 1 and not explicit_winners[year]:
            issues[year].append(('standing', 'Different articles claim first overall: ' + ', '.join(sorted(winners))))
            winners = set()
        yield dict(year=year, page=record, clubs=eras[year], standings=standings[year], series=result,
                   champion=champion, champion_source=source(league) if champion else None,
                   regular_champions=sorted(winners), issues=issues[year],
                   group_membership=divisions if year == 2026 else {})
