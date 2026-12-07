#!/usr/bin/env python3
"""Parse the season articles of North American minor-league hockey (English Wikipedia wikitext) into standings, playoff series, games and a champion.

What an AHL season article holds (checked on all 90 seasons, 2026-10-28):
  * "Final standings": one wikitable per division (GP W L [T] [OTL] [SOL] Pts [Pts%] GF GA), the club cell carrying the NHL club(s) it was
    affiliated with in brackets ("[[Hershey Bears]] ([[Washington Capitals|WSH]])", "(independent)");
  * the Calder Cup playoffs as a bracket template ({{8TeamBracket}}, {{16TeamBracket}}, taken from the season's own playoffs article through
    {{#section:...}} in recent years) or as prose ("X defeated Y 3 games to 1");
  * the games of a series as {{NHLPlayoffs}} blocks on the playoffs article, where an editor wrote them out;
  * an infobox naming the Calder Cup winner (finals_champ).
Everything is a fact in a table or none: a row nothing here can read comes back in `unparsed`. No regular-season game is tabulated by any article,
so none is made up.
"""
import datetime, importlib.util, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("hockey_parse", os.path.join(HERE, "..", "hockey", "parse.py"))
P = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(P)   # clean(), wikitables(), rows_of(), headings(): the one wikitext reader
clean, wikitables, rows_of, headings, heading_path, intof = P.clean, P.wikitables, P.rows_of, P.headings, P.heading_path, P.intof
MONTHS = P.MONTHS
DASH = r"[–—\-]"


def strip_comments(text):
    """The wikitext without its <!-- comments --> (an editor's note after a heading hides the heading from a reader of the raw text)."""
    return re.sub(r"<!--.*?-->", "", text, flags=re.S)


# ---------------------------------------------------------------------------------------------------------------- standings
COLS = {"GP": "gp", "G": "gp", "W": "w", "WINS": "w", "L": "l", "LOSSES": "l", "T": "t", "TIES": "t", "OTL": "otl", "OL": "otl", "OT": "otl", "SOL": "sol",
        "SL": "sol", "PTS": "pts", "P": "pts", "POINTS": "pts", "GF": "gf", "GA": "ga"}
MARK = re.compile(r"^(?:'''|\s)*[xyzpe*†‡#]\s*[–-]\s*(?:'''|\s)*", re.I)       # '''y–''' (clinched), '''e–''' (eliminated)
NHL_ABBR = re.compile(r"\[\[[^\]|]+\|([A-Z]{2,4})\]\]")


def team_of(cell):
    """-> (display name, link title, affiliation) of a standings club cell: "'''x–'''[[Maine Mariners (AHL)|Maine Mariners]] ([[New Jersey Devils|NJD]])"."""
    c = MARK.sub("", cell.strip())
    c = re.sub(r"<ref[^>]*?/>|<ref[^>]*>.*?</ref>", "", c, flags=re.S)
    m = re.search(r"\[\[([^\]|#]+)(?:#[^\]|]*)?(?:\|([^\]]*))?\]\]", c)
    link = m.group(1).strip() if m else None
    shown = (m.group(2) or m.group(1)).strip() if m else None
    rest = c[m.end():] if m else c
    aff = None
    pm = re.search(r"\(([^()]*(?:\[\[[^\]]*\]\][^()]*)*)\)", rest)
    if pm:
        ab = NHL_ABBR.findall(pm.group(1))
        if ab: aff = "/".join(ab)
        elif re.search(r"independent", pm.group(1), re.I): aff = "independent"
        else:
            t = clean(pm.group(1))
            if t: aff = t[:60]
    name = clean(shown) if shown else clean(re.sub(r"\([^)]*\)", "", c))
    name = re.sub(r"^[xyzpe*†‡#]\s*[–-]\s*", "", name).strip(" *†‡")
    if link and not re.search(r"\bseason$", link):                   # a cell that shows only the city ("Cleveland" for [[Cleveland Barons (1937–1973)|Cleveland]]) takes the article's name
        full = re.sub(r"\s*\([^)]*\)$", "", link).strip()
        if len(full) > len(name) and full.startswith(name + " "): name = full
    return name, link, aff


def leaf_tables(text):
    """[(start, end, body)] of each innermost {| ... |} table, one that holds no other table: some standings are a table in a table (the outer one only lays them out)."""
    out, stack, pos = [], [], 0
    for line in text.splitlines(keepends=True):
        s = line.lstrip()
        if s.startswith("{|"):
            if stack: stack[-1][1] = True
            stack.append([pos, False])
        elif s.startswith("|}") and stack:
            st, has_child = stack.pop()
            if not has_child: out.append((st, pos + len(line), text[st:pos + len(line)]))
        pos += len(line)
    return out


def sphl_teams(text):
    """The season's club/city/arena table, including clubs without a standings row yet."""
    hs = headings(text)
    for pos, _, body in leaf_tables(text):
        if heading_path(hs, pos) != ["Teams"]:
            continue
        _, rows = rows_of(body)
        header = next((list(map(clean, cells)) for kind, cells in rows if kind == "h"), [])
        if header[:3] == ["Team", "City", "Arena"]:
            return [(clean(cells[0]), team_of(cells[0])[1], clean(cells[1]), cells[2])
                    for kind, cells in rows if kind == "d" and len(cells) >= 3]
    return []


CONF_LINE = re.compile(r"^(?:;\s*|'''\s*)([A-Za-z ]+? Conference)\s*(?:'''\s*)?(?:<br\s*/?>)?\s*$", re.M)


ABBR_LINK = re.compile(r"\[\[([^\]|#]+?)\s*\|\s*([A-Za-z.]{2,5})\s*\)?\s*\]\]")


def affiliation_of(cell):
    """The NHL club(s) a standings club cell names after the club's own link -> (label, links): "([[Detroit Red Wings|DET]]/[[San Jose Sharks|SJS]])" is ("DET/SJS",
    "Detroit Red Wings/San Jose Sharks"); "(independent)" or "(Ind.)" is ("independent", None); a footnote mark such as "(z)" is no affiliation."""
    c = MARK.sub("", cell.strip())
    c = re.sub(r"<ref[^>]*?/>|<ref[^>]*>.*?</ref>|<nowiki>.*?</nowiki>", "", c, flags=re.S)
    c = re.sub(r"\{\{\s*abbr\s*\|\s*([^|{}]*)\|[^{}]*\}\}", r"\1", c, flags=re.I)             # ({{abbr|Ind.|Independent}})
    m = re.search(r"\[\[([^\]|#]+)(?:#[^\]|]*)?(?:\|([^\]]*))?\]\]", c)
    rest = c[m.end():] if m else c
    pm = re.search(r"\((.*)", rest, re.S)
    if not pm: return None, None
    inner = pm.group(1)
    found = ABBR_LINK.findall(inner)
    if found: return "/".join(a for _t, a in found), "/".join(t for t, _a in found)
    txt = clean(inner).strip(" ()")
    if re.fullmatch(r"ind(ependent)?\.?", txt, re.I): return "independent", None
    if not txt or re.fullmatch(r"[a-z*]", txt): return None, None
    return txt[:60], None


def group_names(hs, pos, text=None):
    """The conference a table is under ('Eastern Conference'): the nearest enclosing heading that names one, or a bold or ';' line above it, whichever is closer."""
    hpos, hit = -1, None
    for t in reversed(heading_path(hs, pos)):
        if re.search(r"conference|league$", t, re.I) and not re.search(r"standings|playoff", t, re.I):
            hit = t; hpos = max((p for p, _lv, tt in hs if tt == t and p < pos), default=-1); break
    if text is not None:
        last = max((p for p, _lv, _t in hs if p < pos), default=-1)       # a heading after the line ends its reach
        for m in CONF_LINE.finditer(text, 0, pos):
            if m.start() > max(hpos, last): hit, hpos = m.group(1).strip(), m.start()
    return hit


OHL_GROUP = re.compile(r"(?:.+ (?:Division|Conference)|Group \w+|(?:Provincial|Metro) Jr\. A\.)$", re.I)


def parse_standings(text, v2=False, ohl=False, whl=False, qmjhl=False, ushl=False, sphl=False, nahl=False, fphl=False, mjhl=False, goals_required=True):
    """-> (rows, unparsed). A row: team, link, affiliation, division (the table's first header cell, else its caption), conference, rank_in_table and the numbers.
    A table that ranks a whole conference (headed "American Conference") is left out when the season also has the tables of its divisions."""
    hs = headings(text)
    rows, bad = [], []
    required = {"w", "l", "gp", "pts"} if ushl else {"w", "l", "gf"} if goals_required else {"w", "l"}
    for start, end, body in leaf_tables(text):
        path = heading_path(hs, start)
        if not any(re.search(r"standings?|regular season|final", h, re.I) for h in path) and not (fphl and "Teams" in path): continue
        junior = ohl or whl or qmjhl or ushl or nahl or mjhl
        if (junior or sphl) and any(re.search(r"play-?offs?", h, re.I) for h in path): continue
        cap, trs = rows_of(body)
        head = next((c for k, c in trs if k == "h" and (not fphl or len(c) > 1)), None)
        if not head: continue
        names = [clean(re.sub(r"\{\{\s*(?:abbr|tooltip)\s*\|\s*([^|{}]*)\|[^{}]*\}\}", r"\1", re.sub(r"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]", r"\1", x), flags=re.I)).upper().replace("%", "").replace(".", "").strip() for x in head]
        idx = {}
        for i, nm in enumerate(names[1:], 1):
            key = COLS.get(nm)
            if key and key not in idx: idx[key] = i
        if fphl:
            for i, cell in enumerate(head):
                label = clean(cell).upper()
                key = {"OTW": "otw", "OW": "otw", "SW": "sow", "SOW": "sow", "PCT": "pct", "PTS%": "pct", "%": "pct"}.get(label)
                if key:
                    idx[key] = i
        if not required.issubset(idx) and not (nahl and {"w", "l", "pts"}.issubset(idx)) and not (mjhl and {"w", "l"}.issubset(idx)): continue
        ti = max(min(idx.values()) - 1, 0)                          # the club column: one before the first number (a rank column may come first)
        if junior and "TEAM" in names: ti = names.index("TEAM")
        div = (clean(head[0]) or clean(cap) or None) if ti == 0 else (clean(cap) or clean(head[0]) or None)
        if (whl or qmjhl) and OHL_GROUP.fullmatch(clean(head[ti])):
            div = clean(head[ti])
        if v2 and re.fullmatch(r"(?:east coast hockey league|echl)(?: standings)?", div or "", re.I): div = "Overall"     # one table for the whole league: no division
        conf = group_names(hs, start, text)
        if junior or sphl:
            labels = [label for label in (*path, clean(cap), div or "")
                      if OHL_GROUP.fullmatch(label) or qmjhl and re.match(r"Division\s+\w", label, re.I)]
            conf = next((label.title() for label in reversed(labels) if label.lower().endswith("conference")), None)
            div = next((label for label in reversed(labels) if not label.lower().endswith("conference")), "Overall")
        if fphl:
            div = next((label for label in reversed(path) if label.endswith(" Division")), "Overall")
        rank = 0
        for k, cells in trs:
            if mjhl and k == "h" and len(cells) > ti and OHL_GROUP.fullmatch(clean(cells[ti])):
                div, rank = clean(cells[ti]).title(), 0
            if junior and len(cells) == 1 and OHL_GROUP.fullmatch(clean(cells[0])):
                div, rank = clean(cells[0]), 0
                continue
            if fphl and len(cells) == 1 and clean(cells[0]).endswith(" Division"):
                div, rank = clean(cells[0]), 0
                continue
            if k != "d" and not (junior and k == "h" and len(cells) >= max(idx.values()) + 1
                                  and re.search(r"\d", clean(cells[idx["w"]]))):
                continue
            if len(cells) < max(idx.values()) + 1 and not (junior and len(cells) > ti and "[[" in cells[ti]):
                continue
            cell = re.sub(r"^\s*'{2,5}([a-z]{1,3})'{2,5}\s*[-–—]\s*", "", cells[ti], flags=re.I) if nahl else re.split(r"<sup\b", cells[ti], maxsplit=1)[0] if fphl else cells[ti]
            name, link, aff = team_of(cell)
            if fphl and name == "Topeka Scarcrows" and link == "Topeka Scarecrows (FPHL)":
                name = "Topeka Scarecrows"
            if junior and link and re.search(r"\]\]\s+\w", cell):
                name = clean(re.split(r"<ref|<sup", MARK.sub("", cell), maxsplit=1)[0]).strip(" *†‡")
            if not name: continue
            aff_links = None
            if v2: aff, aff_links = affiliation_of(cells[ti])
            if junior: aff, aff_links = None, None
            values = [clean(c) for c in cells] if junior or fphl else cells
            vals = {key: intof(values[i]) if i < len(values) and re.search(r"\d", values[i]) else None for key, i in idx.items()}
            if fphl:
                vals["pct"] = values[idx["pct"]] if "pct" in idx else None
                if vals["pct"] and not re.fullmatch(r"(?:0?\.\d+|1(?:\.0+)?|0)", vals["pct"]):
                    vals["pct"] = None
                if vals.get("w") is not None and ("otw" in idx or "sow" in idx):
                    vals["rw"] = vals["w"]
                    vals["w"] += (vals.get("otw") or 0) + (vals.get("sow") or 0)
            if vals.get("w") is None or vals.get("l") is None:
                if junior and (link or len(cells) > max(idx.values())):
                    rows.append(dict(team=name, link=link, affiliation=None, affiliation_links=None,
                                     division=div, conference=conf, rank=None, **vals))
                bad.append(clean(cells[ti])); continue
            rank += 1
            group = div
            if junior and "DIV" in names and names.index("DIV") < len(cells):
                group = clean(cells[names.index("DIV")])
                if group and not group.lower().endswith("division"): group += " Division"
            printed_rank = intof(values[names.index("RANK")]) if (mjhl or (whl or qmjhl and div == "Overall") and conf) and "RANK" in names else None
            row = dict(team=name, link=link, affiliation=aff, affiliation_links=aff_links,
                       division=group, conference=conf, rank=printed_rank or rank, **vals)
            if whl or qmjhl:
                row["conference_order"] = printed_rank is not None
            rows.append(row)
    by_conf = lambda r: bool(r["division"]) and re.search(r"conference$", r["division"], re.I)
    if any(not by_conf(r) for r in rows): rows = [r for r in rows if not by_conf(r)]
    return rows, bad


QMJHL_TEAM_SPELLING = {
    "Acadie-Bathurst Titan": "Acadie–Bathurst Titan",
    "Lewiston MAINEiacs": "Lewiston Maineiacs",
    "Québec Remparts": "Quebec Remparts",
    "Sherbrooke Phœnix": "Sherbrooke Phoenix",
}


def qmjhl_standings(text):
    rows, bad = parse_standings(text, v2=True, qmjhl=True)
    for row in rows:
        row["team"] = QMJHL_TEAM_SPELLING.get(row["team"], row["team"])
    return list({(r["team"], r["division"]): r for r in rows}.values()), bad


def oha_season(text, year):
    """One season from the consolidated OHA Junior A standings, including its play-off notes."""
    start = re.search(rf"^==\s*{year}[–-][0-9]{{2,4}}\s*==\s*$", text, re.M)
    if not start:
        return text
    body = re.split(r"^==[^=]", text[start.end():], maxsplit=1, flags=re.M)[0]
    body = re.sub(r"^;\s*Play-?offs?\s*$", "==Playoffs==", body, flags=re.I | re.M)
    body = re.sub(r"^;\s*Awards\s*$", "===Awards===", body, flags=re.I | re.M)
    body = re.sub(r"^'{3,5}([^'\n]+)'{3,5}\s*$", r"===\1===", body, flags=re.M)
    return "==Regular season==\n" + body


# ---------------------------------------------------------------------------------------------------------------- templates
def templates(text, name):
    """Brace-matched {{name ...}} blocks -> bodies (without the outer braces)."""
    out, i, n = [], 0, len(text)
    pat = re.compile(r"\{\{\s*" + name, re.I)
    while True:
        m = pat.search(text, i)
        if not m: break
        depth, j = 0, m.start()
        while j < n - 1:
            two = text[j:j + 2]
            if two == "{{": depth += 1; j += 2; continue
            if two == "}}":
                depth -= 1; j += 2
                if depth == 0: out.append(text[m.start() + 2:j - 2]); break
                continue
            j += 1
        i = j if depth == 0 else m.end()
    return out


def kv_of(body):
    """Top-level |key=value pairs of a template body (links and nested templates keep their pipes)."""
    parts, depth, cur = [], 0, ""
    for ch_i, ch in enumerate(body):
        two = body[ch_i:ch_i + 2]
        if two in ("{{", "[["): depth += 1
        elif two in ("}}", "]]"): depth -= 1
        if ch == "|" and depth <= 0:
            parts.append(cur); cur = ""
        else:
            cur += ch
    parts.append(cur)
    kv = {}
    for p in parts[1:]:
        if "=" in p:
            k, v = p.split("=", 1)
            kv[k.strip().lower()] = v.strip()
    return kv


def section_of(text, label):
    """Text between <section begin=label /> and <section end=label /> (what {{#section:Page|label}} shows)."""
    m = re.search(r"<section\s+begin\s*=\s*['\"]?" + re.escape(label) + r"['\"]?\s*/>(.*?)<section\s+end\s*=\s*['\"]?" + re.escape(label) + r"['\"]?\s*/>", text, re.S | re.I)
    return m.group(1) if m else None


def expand_sections(text, pages):
    """Replace each {{#section:Page|label}} by that section of the page's saved text (pages: title -> text)."""
    def one(m):
        t = pages.get(m.group(1).strip().replace("_", " "))
        s = section_of(t, m.group(2).strip()) if t else None
        return s if s is not None else m.group(0)
    return re.sub(r"\{\{\s*#(?:section|lst)\s*:\s*([^|{}]+?)\s*\|\s*([^|{}]+?)\s*\}\}", one, text)


# ---------------------------------------------------------------------------------------------------------------- playoff series
BRACKET_NAME = r"(?:[^{}|\n]*[Bb]racket[^{}|\n]*|#invoke:\s*Build bracket)"


def bracket_series(text, marked_ties=False, game_scores=False, sphl=False):
    """Series from bracket templates ({{8TeamBracket}}, {{AHLBracket 1992-1995}}, {{#invoke:Build bracket}}): per round, the teams listed (slots in order)
    meet two by two; the score is games won, or goals in a total-goals round. USHL brackets (game_scores) and SPHL brackets (sphl) can list
    individual game scores instead.
    -> (series, unpaired): series are (round name, team A, link A, score A, team B, link B, score B)."""
    out, odd = [], []
    for body in templates(text, BRACKET_NAME):
        kv = kv_of(body)
        rounds = {}
        for k, v in kv.items():
            if game_scores:
                m = re.fullmatch(r"rd(\d+)-(team|score)(\d+)(?:-(\d+))?", k)
                if m:
                    slot = rounds.setdefault(int(m[1]), {}).setdefault(int(m[3]), {})
                    if m[4]:
                        slot.setdefault("games", {})[int(m[4])] = intof(clean(v))
                    else:
                        slot[m[2]] = v
                continue
            m = re.fullmatch(r"rd(\d+)-(team|score)(\d+)(?:-(\d+))?", k)
            if not m or (m[4] and (not sphl or m[2] != "score")):
                continue
            slot = rounds.setdefault(int(m[1]), {}).setdefault(int(m[3]), {})
            slot[f"game{m[4]}" if m[4] else m[2]] = v
        for rd in sorted(rounds):
            label = kv.get(f"rd{rd}", "")
            if sphl:
                label = re.split(r"<br\s*/?>", label, maxsplit=1)[0]
                if rd == max(rounds):
                    label = "President's Cup Final"
                elif not label:
                    label = "Semifinals" if len(rounds) == 2 else {1: "Quarterfinals", 2: "Semifinals"}.get(rd, "")
            name = clean(label) or f"Round {rd}"
            if marked_ties or sphl:
                # Keep the published slots: a bye in slot 2 does not pair slot 1 with slot 3.
                pairs = [(rounds[rd][n], rounds[rd].get(n + 1, {})) for n in sorted(rounds[rd]) if n % 2]
            else:
                slots = [rounds[rd][n] for n in sorted(rounds[rd]) if rounds[rd][n].get("team")]
                if len(slots) % 2:
                    odd.append(f"{name}: {len(slots)} teams listed"); slots = slots[:len(slots) - 1]
                pairs = zip(slots[0::2], slots[1::2])
            for a, b in pairs:
                if not a.get("team") or not b.get("team"): continue
                def side(s):
                    mm = re.search(r"\[\[([^\]|#]+)(?:\|([^\]]*))?\]\]", s["team"])
                    return (clean(s["team"]), mm.group(1).strip() if mm else None, intof(clean(s.get("score", ""))))
                (ta, la, sa), (tb, lb, sb) = side(a), side(b)
                if game_scores and (a.get("games") or b.get("games")):
                    ax = {i: g for i, g in a.get("games", {}).items() if g is not None}
                    bx = {i: g for i, g in b.get("games", {}).items() if g is not None}
                    if not ax or ax.keys() != bx.keys():
                        odd.append(f"{name}: {ta} v {tb}: incomplete per-game scores")
                        continue
                    sa = sum(ax[i] > bx[i] for i in ax)
                    sb = sum(bx[i] > ax[i] for i in ax)
                if sphl and sa is None and sb is None:
                    results = [(intof(clean(a[k])), intof(clean(b[k]))) for k in a.keys() & b.keys() if k.startswith("game")]
                    played = [(ga, gb) for ga, gb in results if ga is not None and gb is not None]
                    if played:
                        sa = sum(ga > gb for ga, gb in played)
                        sb = sum(gb > ga for ga, gb in played)
                if not ta or not tb or sa is None or sb is None: continue
                if marked_ties and sa == sb:
                    ba, bb = [any(s.get(k, "").startswith("'''") for k in ("team", "score")) for s in (a, b)]
                    if ba == bb:
                        odd.append(f"{name}: {ta} {sa} - {sb} {tb} (no tiebreak winner marked)")
                        continue
                    if bb: ta, la, tb, lb = tb, lb, ta, la
                out.append((name, ta, la, sa, tb, lb, sb))
    return out, odd


def nahl_clubs(text, league_article=False):
    """Team, division, arena and city from a season's Teams table."""
    hs = headings(text)
    for start, _, body in leaf_tables(text):
        path = heading_path(hs, start)
        if not any(t.lower() == ("current teams" if league_article else "teams") for t in path):
            continue
        division = None
        for _, cells in rows_of(body)[1]:
            if league_article:
                if len(cells) == 1 or len(cells) > 3 and re.fullmatch(r"Central|East|Midwest|South|Mountain", clean(cells[0])):
                    division = clean(cells[0]) + " Division"
                    cells = cells[1:]
                if division and len(cells) >= 3 and cells[0].lstrip("'").startswith("[["):
                    team, link, _ = team_of(cells[0])
                    yield team, link, division, cells[2], cells[1]
                continue
            if len(cells) == 1 and re.fullmatch(r".+ Division", clean(cells[0])):
                division = clean(cells[0])
            if division and len(cells) == 3 and cells[0].lstrip().startswith("[["):
                team, link, _ = team_of(cells[0])
                yield team, link, division, cells[1], cells[2]


def nahl_regular_champions(text):
    """The named winner in the league's season register, ignoring its record in small type."""
    for _, _, body in leaf_tables(text):
        rows = rows_of(body)[1]
        if not rows or "Regular Season Champion" not in rows[0][1]:
            continue
        index = rows[0][1].index("Regular Season Champion")
        for kind, cells in rows[1:]:
            if kind == "d" and len(cells) > index:
                year = re.search(r"\b\d{4}(?=[–-])", cells[1])
                if year:
                    yield int(year[0]), team_of(cells[index])[:2]


def nahl_round(label):
    name = re.sub(r"\s*\(Best[ -]of[ -]\d+\)", "", clean(label), flags=re.I).strip()
    name = name.replace("–", "-")
    if re.fullmatch(r"(?:Robertson Cup )?Finals?|Championship", name, re.I):
        return "Robertson Cup Final"
    return re.sub(r"\b(Semifinal|Quarterfinal|Division Final)s?\b", r"\1s", name, flags=re.I)


def nahl_bracket_series(text):
    """NAHL brackets may give wins, game scores, or a round-robin score matrix."""
    out, bad = [], []
    for body in templates(text, BRACKET_NAME):
        kv = kv_of(body)
        rounds = {}
        for key, value in kv.items():
            m = re.fullmatch(r"(rd\d+[a-z]?)-team(\d+)", key)
            if m and clean(value):
                rounds.setdefault(m[1], {})[int(m[2])] = team_of(value)[:2]
        for rd, teams in rounds.items():
            label = nahl_round(kv.get(rd, rd.upper()))
            number = int(re.search(r"\d+", rd)[0])
            robin = "round robin" in label.lower()
            single = bool(re.search(r"best-of-1\b|consolation|third place", clean(kv.get(rd, "")), re.I))
            best = re.search(r"best-of-(\d+)", clean(kv.get(rd, "")), re.I)
            max_wins = (int(best[1]) + 1) // 2 if best else None

            def score(slot, game=None):
                key = f"{rd}-score{slot}" + (f"-{game}" if game is not None else "")
                return intof(clean(kv.get(key, "")))

            for a in sorted(teams):
                opponents = [b for b in sorted(teams) if b > a] if robin else [a + 1] if a % 2 and a + 1 in teams else []
                for b in opponents:
                    if robin:
                        ga, gb = score(a, b), score(b, a)
                        if ga is None and gb is None:
                            continue
                        games = [(ga, gb)]
                    else:
                        games = [(score(a, n), score(b, n)) for n in range(1, 10)
                                 if f"{rd}-score{a}-{n}" in kv or f"{rd}-score{b}-{n}" in kv]
                        games = [(ga, gb) for ga, gb in games if ga is not None or gb is not None]
                        if not games and single:
                            games = [(score(a), score(b))]
                    if games:
                        if any(ga is None or gb is None for ga, gb in games):
                            bad.append(f"{label}: {teams[a][0]} v {teams[b][0]} has an incomplete game score")
                            continue
                        wa, wb = (sum(ga > gb for ga, gb in games), sum(ga < gb for ga, gb in games))
                    else:
                        wa, wb = score(a), score(b)
                    if wa is None or wb is None:
                        bad.append(f"{label}: {teams[a][0]} v {teams[b][0]} has no published win totals")
                        continue
                    if not robin and (wa == wb or max_wins and max(wa, wb) != max_wins):
                        bad.append(f"{label}: {teams[a][0]} v {teams[b][0]} gives {wa}–{wb} wins")
                        if wa == wb:
                            continue
                    out.append((label, number, teams[a], teams[b], wa, wb))
    return out, bad


PROSE = re.compile(r"^[*:#\s]*(?P<w>.+?)\s+(?:defeated|beat|won (?:over|against)|eliminated)\s+(?P<l>.+?)\s*,?\s*(?:(?P<a>\d+)\s*(?:games?\s*)?(?:to|[-–])\s*(?P<b>\d+)|(?P<ga>\d+)\s*(?:goals?)?\s*to\s*(?P<gb>\d+)\s*goals)", re.I)


def prose_series(text, ihl=False):
    """Series told in a sentence under the playoffs heading: "A defeated B 3 games to 1." -> (round, winner, link, loser, link, winner wins, loser wins, raw)."""
    out, unparsed = [], []
    cup = r"Turner[ -]+Cup" if ihl else "Calder Cup"
    m = re.search(r"^==\s*" + cup + r"[^=\n]*==\s*$(.*?)(?=^==[^=]|\Z)", text, re.M | re.S | re.I)
    if not m: return out, unparsed
    rnd = None
    for ln in m.group(1).splitlines():
        s = ln.strip()
        if not s: continue
        if s.startswith(";") or re.match(r"^={3,}", s):
            rnd = clean(s.strip(";= ")) or rnd; continue
        if not re.match(r"^[*:#]", s): continue
        if re.search(r"bye|earned|hockeydb|list of scores|^\*\s*\[http", s, re.I): continue
        links = [x.strip() for x in re.findall(r"\[\[([^\]|#]+)(?:\|[^\]]*)?\]\]", s)]
        plain = clean(re.sub(r"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]", r"\1", s))
        pm = PROSE.match(plain)
        if ihl:
            series = re.fullmatch(r"(.+?)\s+-\s+(.+?)\s+(\d+):(\d+) on series", plain.strip("*: "))
            if series:
                w, l, a, b = series.groups()
                wl, ll = links if len(links) == 2 else (None, None)
                out.append((rnd or "Playoffs", w, wl, l, ll, int(a), int(b), s[:300]))
            continue  # round-robin game scores in this section are not head-to-head series
        if not pm or not pm.group("a") or len(links) < 2:
            unparsed.append(s[:300]); continue
        out.append((rnd or "Playoffs", pm.group("w").strip("*: "), links[0], pm.group("l").strip(), links[1], int(pm.group("a")), int(pm.group("b")), s[:300]))
    return out, unparsed


OHL_RESULT = re.compile(
    r"^(.+?)\s+(?:defeats?|defeated|beat|eliminates?|eliminated)\s+(.+?)\s*[,]?\s+"
    r"(\d+)\s*(games?|wins?|goals?|points?)?\s*(?:to|" + DASH + r")\s*(\d+|none)\b", re.I)


def ohl_prose_series(text, semicolon_rounds=False, fphl=False):
    """Ontario results stated as wins, aggregate goals or points, with game scores where printed."""
    out = []
    hs = headings(text)
    lines = text.splitlines(keepends=True)
    pos = 0
    semicolon_round = None
    for i, line in enumerate(lines):
        path = heading_path(hs, pos)
        pos += len(line)
        if not path or not ROOT_HEAD.match(path[0]):
            continue
        if semicolon_rounds and line.lstrip().startswith(";"):
            semicolon_round = clean(line.lstrip(" ;"))
            continue
        if (len(path) < 2 and not semicolon_round
                or re.search(r"grand championship|round.robin", semicolon_round or path[-1], re.I)):
            continue
        plain = clean(line).strip("*: ")
        if fphl:
            seeded = re.fullmatch(r"\(\d+\)\s*(.+?)\s+-\s+\(\d+\)\s*(.+?)\s+(\d+):(\d+)", plain)
            if seeded:
                winner, loser, a, b = seeded.groups()
                plain = f"{winner} defeated {loser} {a} games to {b}"
        m = OHL_RESULT.match(plain)
        if not m: continue
        winner, loser, a, unit, b = m.groups()
        a, b = int(a), 0 if b.lower() == "none" else int(b)
        links = re.findall(r"\[\[([^\]|#]+)", line)
        wl, ll = links if len(links) == 2 else (None, None)
        rd = semicolon_round or round_of(hs, pos - len(line))[0]
        if fphl and not unit and round_stage(rd) == 0:
            # The FPHL's wild-card play-ins are single games. The article prints goals.
            a, b = 1, 0
        result = dict(round=rd, winner=winner, loser=loser, wl=wl, ll=ll, ww=a, lw=b, src=plain[:300])
        if (unit or "").lower() in ("goal", "goals", "point", "points"):
            result["gw"], result["gl"] = a, b
            result["kind"] = "total goals" if unit.lower().startswith("goal") else "points"
            scores = SCORE_RE.findall(lines[i + 1]) if i + 1 < len(lines) and lines[i + 1].lstrip().startswith(":") else []
            result["ww"] = sum(int(x) > int(y) for x, y in scores) if scores else None
            result["lw"] = sum(int(x) < int(y) for x, y in scores) if scores else None
        out.append(result)
    return out


def trophy_finals(text, score_heading="Series"):
    """Champions and results from an Ontario or Eastern Canada trophy season table."""
    out = {}
    for _start, _end, body in leaf_tables(text):
        if not re.search(r"^!\s*Season\s*!!\s*Champion\s*!!\s*(?:<small>)?" + re.escape(score_heading), body, re.M): continue
        for kind, cells in rows_of(body)[1]:
            if kind != "d" or len(cells) < 4: continue
            ym = re.match(r"(\d{4})[–-]\d{2,4}$", clean(cells[0]))
            if not ym: continue
            winner, wl, _ = team_of(cells[1])
            loser, ll, _ = team_of(cells[3])
            score = re.match(r"(\d+)\s*" + DASH + r"\s*(\d+)", clean(cells[2]))
            out[int(ym[1])] = (winner, wl, loser, ll, int(score[1]) if score else None, int(score[2]) if score else None)
    return out


def fphl_finals(text):
    """The FPHL article's championship table uses end years and puts the score last."""
    finals = {}
    for _start, _end, body in leaf_tables(text):
        if not re.search(r"^!Runner-up\s*$", body, re.M):
            continue
        for kind, cells in rows_of(body)[1]:
            if kind != "d" or len(cells) != 4:
                continue
            year = re.search(r"\b(20\d\d)$", clean(cells[0]).rstrip("] "))
            score = re.fullmatch(r"(\d+)\s*" + DASH + r"\s*(\d+)", clean(cells[3]))
            if year and score:
                winner, wl, _ = team_of(cells[1])
                loser, ll, _ = team_of(cells[2])
                finals[int(year[1]) - 1] = winner, wl, loser, ll, int(score[1]), int(score[2])
    return finals


def fphl_alignment(text):
    """Club alignments from the season's team table, even before standings are published."""
    for _start, _end, body in leaf_tables(text):
        if "Home arena" not in body or "Joined League" not in body:
            continue
        conference = division = None
        for kind, cells in rows_of(body)[1]:
            first = clean(cells[0])
            if len(cells) == 1 and first.endswith(" Conference"):
                conference, division = first, None
            elif len(cells) == 1 and first.endswith(" Division"):
                division = first
            elif kind == "d" and division and "[[" in cells[0] and len(cells) == 5:
                name, link, _ = team_of(cells[0])
                yield dict(team=name, link=link, division=division, conference=conference, rank=None, affiliation=None)


def whl_finals(text):
    """The season, champion, finalist and wins in the Ed Chynoweth Cup table."""
    out = {}
    for _, _, body in leaf_tables(text):
        if not re.search(r"^!Winning team", body, re.M):
            continue
        for kind, cells in rows_of(body)[1]:
            if kind != "d" or len(cells) < 4:
                continue
            year = re.fullmatch(r"(\d{4})[–-]\d{2,4}", clean(cells[0]))
            wins = re.match(r"(\d+)\s*" + DASH + r"\s*(\d+)", clean(cells[3]))
            if year and wins:
                winner, wl, _ = team_of(cells[1])
                loser, ll, _ = team_of(cells[2])
                out[int(year[1])] = (winner, wl, loser, ll, int(wins[1]), int(wins[2]))
    return out


def memorial_finalists(text):
    """Memorial Cup finalists, other tournament entries, and the published final score."""
    out = {}
    for _start, _end, body in leaf_tables(text):
        for kind, cells in rows_of(body)[1]:
            if kind != "d" or len(cells) < 5: continue
            year = re.fullmatch(r"\d{4}", clean(cells[0]))
            if not year: continue
            y = int(year[0])
            score = SCORE_RE.search(clean(re.sub(r"\{\{sort\|[^|}]+\|([^}]+)\}\}", r"\1", cells[2])))
            if not score: continue
            entrants = []
            for cell in (cells[1], cells[3], *cells[4:-1]):
                bare = re.sub(r"\{\{small\|.*?\}\}", "", cell, flags=re.I).strip()
                name, link, _ = team_of(bare)
                if name and (link or len(entrants) < 2): entrants.append((name, link))
            if len(entrants) >= 2:
                out[y] = (entrants, int(score[1]), int(score[2]))
    return out


def memorial_games(text):
    """Individual tournament results from score lists or the two game-box layouts, in source order."""
    hs = headings(text)
    games = []
    bold_stages = [m for m in re.finditer(r"^'{3,5}([^'\n]+)'{3,5}\s*$", text, re.M)
                   if re.search(r"final|tie.break|round.robin", m[1], re.I)]
    for pos, body in templates_at(text, r"(?:NHLPlayoffs|fieldhockeybox|Ice hockey box)\b"):
        path = heading_path(hs, pos)
        if not path or not re.search(r"schedule|tournament|scores|playoffs", path[0], re.I): continue
        if any(re.search(r"\b(?:OHL|WHL|QMJHL) playoffs\b|road to", h, re.I) for h in path): continue
        kv = kv_of(body)
        teams = [team_of(kv.get("team" + i, ""))[:2] for i in ("1", "2")]
        score = SCORE_RE.search(kv.get("score1", kv.get("score", "")).replace("&ndash;", "–"))
        if not score or not all(t[0] for t in teams): continue
        a, b = map(int, score.groups())
        won = kv.get("won1")
        who = int(won) - 1 if won in ("1", "2") else (0 if a > b else 1)
        section_start = max((p for p, _level, _heading in hs if p < pos), default=0)
        stage = next((m[1] for m in reversed(bold_stages) if section_start < m.start() < pos), path[-1])
        games.append((pos, stage, teams[who], teams[1 - who], max(a, b), min(a, b)))
    if games: return [(r, w, l, a, b) for _, r, w, l, a, b in games]

    offset, stage = 0, None
    for line in text.splitlines(keepends=True):
        path = heading_path(hs, offset)
        offset += len(line)
        if not any(re.search(r"^(?:schedule and )?scores$", h, re.I) for h in path): continue
        label = re.fullmatch(r"'{3,5}([^'\n]+)'{3,5}\s*", line)
        if label:
            stage = label[1]
        if not line.lstrip().startswith("*"): continue
        plain = clean(line).strip("* ")
        plain = re.sub(r"^(?:Game\s+\d+|(?:May|June)\s+\d+)\s*[:–—-]?\s+", "", plain, flags=re.I)
        m = re.fullmatch(r"(.+?)\s+(\d+)\s*" + DASH + r"\s*(\d+)\s+([^();]+)[^\n]*", plain)
        if m:
            ta, sa, sb, tb = m.groups()
        else:
            m = re.fullmatch(r"(.+?)\s+(?:[–—-]\s*)?(\d+),?\s+(.*?)\s+(?:[–—-]\s*)?(\d+)(?:[;\s].*)?", plain)
            if not m: continue
            ta, sa, tb, sb = m.groups()
        a, b = int(sa), int(sb)
        ta, tb = ta.strip(), tb.strip().strip(" .")
        w, l = (ta, tb) if a > b else (tb, ta)
        games.append((stage or path[-1], (w, None), (l, None), max(a, b), min(a, b)))
    return games


def champion_of(text, key="finals_champ"):
    """-> (name, link) from an infobox championship field."""
    m = re.search(r"^\s*\|\s*" + key + r"\s*=[^\S\n]*(.*)$", text, re.I | re.M)
    if not m: return None, None
    t = m.group(1)
    mm = re.search(r"\[\[([^\]|#]+)(?:\|([^\]]*))?\]\]", t)
    name = clean(t)
    return (name or None), (mm.group(1).strip() if mm else None)


def infobox_value(text, key):
    m = re.search(r"^\s*\|\s*" + key + r"\s*=[^\S\n]*(.*)$", text, re.I | re.M)
    return clean(m.group(1)) if m and clean(m.group(1)) else None


# ---------------------------------------------------------------------------------------------------------------- playoff games
DATE_RE = re.compile(r"^\W*(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:\s*,?\s*(\d{4}))?", re.I)
SCORE_RE = re.compile(r"(\d{1,2})\s*" + DASH + r"\s*(\d{1,2})")


def playoff_games(text, season):
    """Games from each {{NHLPlayoffs}} block. The two numbers of scoreN read home-visitor, or visitor-home when the block says homeright=yes;
    homeN (1 or 2) names the home team when the block gives it. A block that gives neither homeN nor wonN for a game does not say whose points are whose:
    that game comes back in `bad`, not guessed.
    -> (games, bad): game = dict(team1, team2, date, home, away, home_pts, away_pts, overtime, src)."""
    games, bad = [], []
    for body in templates(text, r"NHLPlayoffs"):
        kv = kv_of(body)
        t1, t2 = clean(kv.get("team1", "")), clean(kv.get("team2", ""))
        if not t1 or not t2: continue
        first_is_home = kv.get("homeright", "").strip().lower() not in ("yes", "y", "1", "true")
        for n in range(1, 9):
            sc, dt = kv.get(f"score{n}"), kv.get(f"date{n}")
            if not sc or not dt: continue
            sc_c = clean(sc.replace("&ndash;", "–").replace("&mdash;", "—"))
            sm, dm = SCORE_RE.search(sc_c), DATE_RE.match(clean(dt))
            if not sm or not dm:
                bad.append(f"{t1} v {t2} game {n}: {dt} / {sc}"); continue
            mon = next(v for k, v in MONTHS.items() if k.startswith(dm.group(1).lower()[:3]))
            yr = int(dm.group(3)) if dm.group(3) else (season if mon >= 8 else season + 1)
            try: d = datetime.date(yr, mon, int(dm.group(2)))
            except ValueError:
                bad.append(f"{t1} v {t2} game {n}: bad date {dt}"); continue
            x, y = int(sm.group(1)), int(sm.group(2))
            hs, won = kv.get(f"home{n}", "").strip(), kv.get(f"won{n}", "").strip()
            if x == y:
                bad.append(f"{t1} v {t2} game {n}: tied score {sc_c}"); continue
            if hs in ("1", "2"):
                first = int(hs) if first_is_home else 3 - int(hs)       # which team's points come first
                if won in ("1", "2") and (first if x > y else 3 - first) != int(won):
                    bad.append(f"{t1} v {t2} game {n}: winner and score disagree {sc_c} won{n}={won} home{n}={hs}"); continue
            elif won in ("1", "2"):
                first = int(won) if x > y else 3 - int(won)
            else:
                bad.append(f"{t1} v {t2} game {n}: home side unknown {dt} / {sc_c}"); continue
            home_team = first if first_is_home else 3 - first
            pts = {first: x, 3 - first: y}
            names = {1: t1, 2: t2}
            ot = bool(re.search(r"\bS?OT\b|overtime|shootout|\bSO\b", sc_c, re.I)) or kv.get(f"ot{n}", "").strip().lower() not in ("", "0", "no", "n")
            games.append(dict(team1=t1, team2=t2, date=d, home=names[home_team], away=names[3 - home_team],
                              home_pts=pts[home_team], away_pts=pts[3 - home_team], overtime=ot,
                              src=f"NHLPlayoffs {t1} v {t2} g{n} {dt} {sc_c}"[:300]))
    return games, bad


# ---------------------------------------------------------------------------------------------------------------- bracket templates by name
def template_body(text):
    """What a template page shows when another page transcludes it: the <includeonly> part if there is one, else the page without its <noinclude> parts."""
    inc = re.findall(r"<includeonly>(.*?)</includeonly>", text, re.S | re.I)
    if inc: return "".join(inc)
    return re.sub(r"<noinclude>.*?</noinclude>", "", text, flags=re.S | re.I)


def expand_named(text, tpls):
    """Replace {{2013 Kelly Cup Playoffs}} by that template's body (tpls: title -> wikitext)."""
    def one(m):
        t = tpls.get(m.group(1).strip())
        return template_body(t) if t else m.group(0)
    return re.sub(r"\{\{\s*(\d{4} (?:Kelly|Riley) Cup [Pp]layoffs)\s*\}\}", one, text)


# ---------------------------------------------------------------------------------------------------------------- series told by game blocks and game tables
SERIES_HEAD = re.compile(r"\s(?:vs\.?|v\.?)\s")
ROOT_HEAD = re.compile(r"^(?:\d{4}\s+)?(?:(?:Kelly|Riley|Calder|Turner|President's|Commissioner'?s?)[ -]+Cup[ -]+|Gilles-Courteau Trophy\s+|(?:CMJHL|WCJHL|WCHL|WHL|QMJHL|League)\s+)?(?:play-?offs?|postseason)(?:\s+(?:brackets?|format|seeds?|results))?$|^playoff\s+(?:brackets?|format|seeds?)$", re.I)
SIDE_HEAD = re.compile(r"^(?:american|national|eastern|western|northern|southern|north|south|east|west|central|atlantic|pacific|mountain)(?:\s+(?:conference|division))?$", re.I)
WINS_SERIES = re.compile(r"(.+?)\s+(?:wins?|won|defeats?|defeated)\s+(?:the\s+)?(?:best[- ]of[- ]\w+\s+)?series\b[^0-9]*?(\d+)\s*(?:–|—|-|to)\s*(\d+)", re.I)


def templates_at(text, name):
    """Brace-matched {{name ...}} blocks -> (position, body)."""
    out, i, n = [], 0, len(text)
    pat = re.compile(r"\{\{\s*" + name, re.I)
    while True:
        m = pat.search(text, i)
        if not m: break
        depth, j = 0, m.start()
        while j < n - 1:
            two = text[j:j + 2]
            if two == "{{": depth += 1; j += 2; continue
            if two == "}}":
                depth -= 1; j += 2
                if depth == 0: out.append((m.start(), text[m.start() + 2:j - 2])); break
                continue
            j += 1
        i = j if depth == 0 else m.end()
    return out


def sports_table_standings(text):
    """Standings printed by Module:Sports table, with its explicit team order and scoring."""
    hs = headings(text)
    out = []
    for pos, body in templates_at(text, r"#invoke:\s*sports table\s*\|\s*main\b"):
        if not any(re.search(r"standings?|regular season", h, re.I) for h in heading_path(hs, pos)):
            continue
        data = kv_of(body)
        title = clean(data.get("title", "")).split(":", 1)[0].strip()
        conference_title = re.fullmatch(r"(.+ Conference)(?: wild.?cards?)?", title, re.I)
        conference = conference_title[1].title() if conference_title else group_names(hs, pos)
        division = re.sub(r"\bdivision$", "Division", title, flags=re.I) if title.lower().endswith("division") else "Overall"
        ranks = sorted((int(k[4:]), v.lower()) for k, v in data.items() if re.fullmatch(r"team\d+", k))
        for rank, code in ranks:
            name, link, _ = team_of(data.get(f"name_{code}", ""))
            if not name:
                continue
            group = clean(data.get(f"group_{code}", "")) or division
            if group == "Cen.":
                group = "Central"
            if group != "Overall" and not group.lower().endswith("division"):
                group += " Division"
            numbers = {key: intof(clean(data.get(f"{field}_{code}", ""))) for key, field in (
                ("w", "win"), ("l", "loss"), ("t", "draw"), ("otl", "otloss"),
                ("sol", "soloss"), ("gf", "gf"), ("ga", "ga"),
            )}
            # The module accepts row numbers as well as team codes for statistics.
            if numbers["sol"] is None:
                numbers["sol"] = intof(clean(data.get(f"soloss_{rank}", "")))
            if numbers["w"] is None or numbers["l"] is None:
                rank = None
                gp = points = None
            else:
                w, l, t, otl, sol = (numbers[k] or 0 for k in ("w", "l", "t", "otl", "sol"))
                gp = w + l + t + otl + sol
                adjust = re.fullmatch(r"[+-]?\d+", data.get(f"adjustpts_{code}", ""))
                points = 2 * w + t + otl + sol + (int(adjust[0]) if adjust else 0)
            out.append(dict(team=name, link=link, affiliation=None, affiliation_links=None,
                            division=group, conference=conference, rank=rank, gp=gp, pts=points,
                            conference_order=bool(conference_title and "wild" not in title.lower()), **numbers))
    return out


def round_of(hs, pos):
    """-> (round name, group): the heading a series sits under ("American Conference quarterfinals"), and the outermost round heading it belongs to ("First round")."""
    path = [t for t in heading_path(hs, pos) if not SERIES_HEAD.search(" " + t + " ")]
    body = [t for t in path if not ROOT_HEAD.match(t)]
    if not body: return "Playoffs", "Playoffs"
    name = body[-1]
    if SIDE_HEAD.match(name) and len(body) > 1: name = body[-2]
    return re.sub(r"^\d{4}\s+", "", name), re.sub(r"^\d{4}\s+", "", body[0])


def loose(x):
    return re.sub(r"[^a-z]", "", (x or "").lower())


def which_side(name, a, b):
    """0 or 1: which of the two series teams a (shortened) name stands for, else None."""
    n, la, lb = loose(name), loose(a), loose(b)
    if not n: return None
    ha, hb = n == la or la.startswith(n) or n.startswith(la), n == lb or lb.startswith(n) or n.startswith(lb)
    if ha != hb: return 0 if ha else 1
    ta = {w for w in re.findall(r"[a-z]{4,}", (a or "").lower())}; tb = {w for w in re.findall(r"[a-z]{4,}", (b or "").lower())}
    tn = {w for w in re.findall(r"[a-z]{4,}", (name or "").lower())}
    if (tn & ta) and not (tn & tb): return 0
    if (tn & tb) and not (tn & ta): return 1
    return None


def block_series(text, ohl=False, whl=False):
    """The series of {{NHLPlayoffs}} blocks (one per series, with the "X wins series 4 – 3" line), each under its round heading.
    -> (series, bad): series = dict(round, group, team1, team2, wins1, wins2, src)."""
    hs = headings(text)
    out, bad = [], []
    ontario_boxes = {}
    for pos, body in templates_at(text, "NHLPlayoffs"):
        path = heading_path(hs, pos)
        tiebreaker = whl and next((h for h in path if re.search(r"tie.?breaker", h, re.I)), None)
        if (ohl or whl) and (not tiebreaker and not any(ROOT_HEAD.match(h) for h in path)
                             or any(re.search(r"round.robin", h, re.I) for h in path)):
            continue
        kv = kv_of(body)
        t1, t2 = clean(kv.get("team1", "")), clean(kv.get("team2", ""))
        if not t1 or not t2: continue
        rd, grp = round_of(hs, pos)
        if tiebreaker:
            rd = grp = tiebreaker
        st = clean(kv.get("series", "").replace("&ndash;", "–").replace("&mdash;", "—"))
        m = WINS_SERIES.search(st)
        w1 = w2 = None
        if m:
            side = which_side(m.group(1), t1, t2)
            a, b = int(m.group(2)), int(m.group(3))
            if side is not None: w1, w2 = (a, b) if side == 0 else (b, a)
        if ohl or whl:
            # A points-series article can split a single matchup across several boxes.
            path = tuple(heading_path(hs, pos))
            row = ontario_boxes.setdefault((path, t1, t2), [rd, grp, 0, 0, None, None, ""])
            wins = [kv.get(f"won{n}", "").strip() for n in range(1, 10) if kv.get(f"score{n}")]
            row[2] += wins.count("1")
            row[3] += wins.count("2")
            if w1 is not None:
                row[4:] = [w1, w2, st]
            continue
        if w1 is None:
            won = [kv.get(f"won{n}", "").strip() for n in range(1, 10) if kv.get(f"score{n}")]
            if won and all(x in ("1", "2") for x in won):
                w1, w2 = won.count("1"), won.count("2")
        if w1 is None or w1 == w2:
            bad.append(f"{rd}: {t1} v {t2}: no result ({st[:60]})"); continue
        out.append(dict(round=rd, group=grp, team1=t1, team2=t2, wins1=w1, wins2=w2, src=f"NHLPlayoffs {t1} v {t2}: {st}"[:300]))
    for (_path, t1, t2), (rd, grp, ga, gb, wa, wb, st) in ontario_boxes.items():
        if ga == gb:
            if wa is None or max(wa, wb) > 4:
                bad.append(f"{rd}: {t1} v {t2}: no game-win result ({st[:60]})")
                continue
            ga, gb = wa, wb
        out.append(dict(round=rd, group=grp, team1=t1, team2=t2, wins1=ga, wins2=gb,
                        listed_wins=(wa, wb), src=f"NHLPlayoffs {t1} v {t2}: {st}"[:300]))
    return out, bad


def table_games(text, season):
    """Games and series from the playoff tables of the 1990s and 2000s articles: a table headed "A vs. B" with Date, Away and Home columns ("Charlotte 2", "'''S. Carolina 4'''",
    an OT cell where it went to overtime) and a last row "A wins series 3–0".
    -> (series, games, bad): series as in block_series; game = dict(home, away, date, home_pts, away_pts, overtime, src, team1, team2) with the series' own names for the clubs."""
    hs = headings(text)
    series, games, bad = [], [], []
    for start, end, body in leaf_tables(text):
        cap, trs = rows_of(body)
        hrows = [c for k, c in trs if k == "h"]
        if not hrows or len(hrows[0]) != 1: continue
        title = clean(hrows[0][0])
        pm = re.match(r"^(?P<prefix>.*?\b(?:Quarterfinals?|Semifinals?|Finals?|Wild ?cards?|Round|Playoffs?)\b)?\s*(?P<rest>.*)$", title)
        rest = re.sub(r"\(\s*[A-Za-z]{0,3}\.?\s*\d+\s*\)", "", pm.group("rest")).strip()
        m = re.match(r"^(.+?)\s+vs\.?\s+(.+?)$", rest)
        if not m or len(hrows) < 2 or not re.search(r"date", " ".join(hrows[1]), re.I): continue
        a, b = m.group(1).strip(), m.group(2).strip()
        rd, grp = round_of(hs, start)
        if pm.group("prefix"): rd = re.sub(r"^\d{4}\s+", "", pm.group("prefix").strip())
        elif clean(cap): rd = clean(cap)
        res, g_here = None, []
        for k, cells in trs:
            if k != "d": continue
            if len(cells) == 1:
                mm = WINS_SERIES.search(clean(cells[0]).replace("&ndash;", "–"))
                if mm: res = (mm.group(1), int(mm.group(2)), int(mm.group(3)))
                continue
            dm = DATE_RE.match(clean(cells[0]))
            if not dm or len(cells) < 3: continue
            sides = []
            for c in cells[1:3]:
                cc = clean(c)
                sm = re.match(r"^(.*?)\s+(\d{1,2})\s*(?:\(?\b(?:S?OT|SO)\b\)?)?$", cc) or re.match(r"^(\d{1,2})\s+(.*?)\s*(?:\(?\b(?:S?OT|SO)\b\)?)?$", cc)
                if not sm: sides = []; break
                sides.append((sm.group(1).strip(), int(sm.group(2))) if sm.group(2).isdigit() else (sm.group(2).strip(), int(sm.group(1))))
            if len(sides) != 2:
                bad.append(f"{a} v {b}: {clean(' | '.join(cells))[:80]}"); continue
            sa, sb = which_side(sides[0][0], a, b), which_side(sides[1][0], a, b)
            if sa is None or sb is None or sa == sb:
                bad.append(f"{a} v {b}: clubs not told apart: {sides[0][0]} / {sides[1][0]}"); continue
            mon = next(v for k2, v in MONTHS.items() if k2.startswith(dm.group(1).lower()[:3]))
            yr = int(dm.group(3)) if dm.group(3) else (season if mon >= 8 else season + 1)
            try: d = datetime.date(yr, mon, int(dm.group(2)))
            except ValueError:
                bad.append(f"{a} v {b}: bad date {cells[0]}"); continue
            names = (a, b)
            away, home = names[sa], names[sb]
            ot = bool(re.search(r"\d?\bS?OT\b|\bSO\b|overtime|shootout|\dOT", " ".join(cells[1:]), re.I)) or len(cells) > 3 and bool(re.search(r"OT", clean(cells[3]), re.I))
            g_here.append(dict(team1=a, team2=b, date=d, home=home, away=away, home_pts=sides[1][1], away_pts=sides[0][1], overtime=ot, src=f"game table {a} v {b} {clean(cells[0])}"[:300]))
        games += g_here
        if res:
            side = which_side(res[0], a, b)
            if side is None: bad.append(f"{a} v {b}: winner {res[0]} not told apart"); continue
            w1, w2 = (res[1], res[2]) if side == 0 else (res[2], res[1])
            if w1 != w2: series.append(dict(round=rd, group=grp, team1=a, team2=b, wins1=w1, wins2=w2, src=f"game table {a} v {b}: {res[0]} wins {res[1]}-{res[2]}"[:300]))
    return series, games, bad


def listed_champions(text):
    """The champion column of the league's "List of ... seasons" table -> {start year: (name, link)}."""
    out = {}
    for _s, _e, body in leaf_tables(text):
        _cap, trs = rows_of(body)
        for k, cells in trs:
            if k != "d" or len(cells) < 3: continue
            ym = re.search(r"\[\[(\d{4})[–-]\d{2,4} [^\]|]*season", " ".join(cells[:3]))
            if not ym: continue
            last = cells[-1]
            lm = re.search(r"\[\[([^\]|#]+)(?:\|([^\]]*))?\]\]", last)
            name = clean(last)
            if name: out[int(ym.group(1))] = (name, lm.group(1).strip() if lm else None)
    return out


def sphl_award_winners(text, heading):
    """The SPHL article lists Cup winners by ending year and Coffey winners by season."""
    hs = headings(text)
    winners = {}
    for pos, _, body in leaf_tables(text):
        if heading not in heading_path(hs, pos):
            continue
        _, rows = rows_of(body)
        for kind, cells in rows:
            if kind != "d" or len(cells) < 3:
                continue
            year = re.fullmatch(r"(\d{4})(?:[–-]\d{2})?", clean(cells[0]))
            if year:
                name, link, _ = team_of(cells[1])
                winners[int(year[1]) - (heading == "President's Cup")] = (name, link)
    return winners


def turner_finals(text):
    """Turner Cup finals (including a finalist cell shared by two consecutive seasons)."""
    out = {}
    for _s, _e, body in leaf_tables(text):
        if not re.search(r"^!\s*Season\s*!!\s*Champion\s*!!\s*Finalist\s*!!\s*Games", body, re.M): continue
        shared_until = 0
        for raw in re.split(r"^\|-.*$", body, flags=re.M)[1:]:
            ym = re.search(r"\[\[(\d{4})[–-]\d{2,4} IHL season", raw)
            if not ym: continue
            y = int(ym.group(1))
            _cap, rows = rows_of("{|\n|-\n" + raw + "\n|}")
            cells = next((c for k, c in rows if k == "d"), [])
            score = re.fullmatch(r"(\d+)\s*" + DASH + r"\s*(\d+)", clean(cells[-1])) if cells else None
            if not score or len(cells) not in (3, 4): continue
            w, wl, _aff = team_of(cells[1])
            if len(cells) == 4:
                l, ll, _aff = team_of(cells[2])
                span = re.search(r'rowspan\s*=\s*"?(\d+)', raw, re.I)
                shared_until = y + int(span.group(1)) - 1 if span else y
            elif shared_until >= y and y - 1 in out:
                l, ll = out[y - 1][2:4]
            else:
                continue
            if w and l: out[y] = (w, wl, l, ll, int(score.group(1)), int(score.group(2)))
    return out


MONTH_WORDS = r"(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)"


def tidy_round(name):
    """A round as readers name it: no dates ("April 2–8"), no "(Best of 5)", the 1990s spellings made one ("Divisional", "Wildcard", "Semis", "1st Round", "Kelley")."""
    n = clean(name or "")
    n = re.sub(r"\bTurner[ -]+Cup[ -]+", "Turner Cup ", n, flags=re.I)
    n = re.sub(r"^Turner Cup 1/8 Finals$", "First Round", n, flags=re.I)
    n = re.sub(r"\(\s*best of \d+\s*\)", "", n, flags=re.I)
    n = re.sub(r"\s+" + MONTH_WORDS + r"\.?\s+\d{1,2}\s*(?:–|—|-)?\s*(?:" + MONTH_WORDS + r"\.?\s+)?\d{0,2}\s*$", "", n, flags=re.I)
    n = re.sub(r"\bKelley\b", "Kelly", n)
    n = re.sub(r"\bDivisional\b", "Division", n, flags=re.I)
    n = re.sub(r"\bWild-?\s?cards?\b", "Wild Card", n, flags=re.I)
    n = re.sub(r"\bSemis\b", "Semifinals", n, flags=re.I)
    n = re.sub(r"\bQuarters\b", "Quarterfinals", n, flags=re.I)
    n = re.sub(r"\b1st\b", "First", n, flags=re.I)
    n = re.sub(r"\b2nd\b", "Second", n, flags=re.I)
    n = re.sub(r"\s+", " ", n).strip(" -–:")
    return (n[:1].upper() + n[1:]) if n else n


def ushl_round(name):
    """One label for the same Clark Cup round in brackets, game boxes and club histories."""
    name = re.sub(r"\(\s*best[ -]of[ -]?(?:\d+|[a-z]+)\s*\)", "", name, flags=re.I)
    name = tidy_round(re.sub(r"\b(semi|quarter)[ -]final", r"\1final", name, flags=re.I))
    if re.fullmatch(r"(?:Clark Cup )?(?:championship|finals?)(?: game)?", name, re.I):
        return "Clark Cup Final"
    terms = {"Quarterfinal": "Quarterfinals", "Semifinal": "Semifinals", "Final": "Finals"}
    return " ".join(terms.get(word.title(), word.title()) for word in name.split())


def ushl_club_playoffs(text, season):
    """A club article's playoff cell for one USHL season."""
    for _, _, table in leaf_tables(text):
        rows = rows_of(table)[1]
        if not any(kind == "h" and any(clean(c).strip().lower() in ("playoffs", "postseason") for c in cells)
                   for kind, cells in rows):
            continue
        for kind, cells in rows:
            if kind != "d" or len(cells) < 4 or not re.fullmatch(rf"{season}{DASH}\d{{2,4}}", clean(cells[0])):
                continue
            return re.sub(r"<ref\b[^>]*?/>|<ref\b[^>]*>.*?</ref>", "", cells[-1], flags=re.S | re.I)
    return ""


def ushl_club_series(raw):
    """Explicit matchup and game wins from a club's season-by-season playoff cell."""
    result = []
    for m in re.finditer(r"(Won|Lost)\s+(?:the\s+)?"
                         r"((?:Clark Cup\s+)?(?:quarter[ -]?finals?|semi[ -]?finals?|finals?|championship|first round))"
                         r"\s*'*,?\s*(\d+)\s*" + DASH + r"\s*(\d+)\s*,?\s+vs[.,]?\s*"
                         r"\[\[([^\]|#]+)(?:\|([^\]]+))?\]\]", raw, re.I):
        won = m[1].lower() == "won"
        a, b = int(m[3]), int(m[4])
        if 0 <= min(a, b) < max(a, b) <= 4 and won == (a > b):
            result.append((ushl_round(m[2]), m[6] or m[5], m[5], a, b))
    return result


def ushl_club_round_robin(raw):
    """Individual game scores in a club's early Clark Cup round robin."""
    if not re.search(r"in Clark Cup round[ -]robin", raw, re.I):
        return []
    return [(m[5] or m[4], m[4], int(m[2]), int(m[3]))
            for m in re.finditer(r"\b([WL]),\s*(\d+)\s*" + DASH + r"\s*(\d+)\s+vs\.\s+"
                                 r"\[\[([^\]|#]+)(?:\|([^\]]+))?\]\]", raw)
            if (m[1] == "W") == (int(m[2]) > int(m[3])) and m[2] != m[3]]


def ushl_flyers_series(text, season):
    """The Flyers' dated USHL-only playoff results, before the Canadian playdowns."""
    section = re.search(rf"^\*{season + 1}\s+[^\n]+\n((?::[^\n]+\n)+)", text, re.M)
    if not section:
        return []
    results = []
    for line in section[1].splitlines():
        m = re.search(r"Flyers''' defeated \[\[([^\]]+)\]\] ''(\d+)-games-to-(\d+|none)''", line)
        if not m or len(results) >= 3:
            break
        opponent, a, b = m.groups()
        results.append((("Quarterfinals", "Semifinals", "Clark Cup Final")[len(results)], opponent, opponent,
                        int(a), int(b) if b != "none" else 0))
    return results if len(results) == 3 and "USHL CHAMPIONS" in section[1].splitlines()[2] else []


def ushl_2007_games(text):
    """Opening best-of-seven series and the single-game divisional round robins in 2007."""
    hs = headings(text)
    result = []
    for start, _, table in leaf_tables(text):
        path = heading_path(hs, start)
        opening = "Opening Round" in path
        if "Clark Cup Playoffs" not in path or not (opening or "Quarterfinals" in path):
            continue
        wins = {}
        for kind, cells in rows_of(table)[1]:
            if kind != "d" or len(cells) < 5 or not DATE_RE.match(clean(cells[0])):
                continue
            a, b = clean(cells[1]), clean(cells[3])
            ag, bg = intof(clean(cells[2])), intof(clean(cells[4]))
            if not a or not b or ag is None or bg is None or ag == bg:
                continue
            w, l = (a, b) if ag > bg else (b, a)
            if opening:
                wins[w] = wins.get(w, 0) + 1
                wins.setdefault(l, 0)
            else:
                result.append(dict(round="Divisional Round Robin", winner=w, loser=l, ww=1, lw=0,
                                   gw=max(ag, bg), gl=min(ag, bg), kind="single game", src="season game table"))
        if opening and len(wins) == 2:
            w, l = sorted(wins, key=wins.get, reverse=True)
            if wins[w] == 4 and wins[l] < 4:
                result.append(dict(round="Opening Round", winner=w, loser=l, ww=wins[w], lw=wins[l],
                                   kind="games won", src="season game table"))
    return result


def ushl_champion_rows(text, heading):
    """Named winners of the USHL league article's senior, Anderson Cup or Clark Cup table."""
    section = re.search(r"^===\s*" + re.escape(heading) + r"\s*===\s*$(.*?)(?=^={2,3}[^=]|\Z)", text, re.M | re.S)
    result = {}
    for _, _, table in leaf_tables(section[1] if section else ""):
        for kind, cells in rows_of(table)[1]:
            if kind != "d" or len(cells) != 2:
                continue
            year = re.fullmatch(r"(\d{4})(?:[–-]\d{2,4})?", clean(cells[0]))
            if not year:
                continue
            start = int(year[1]) - (len(clean(cells[0])) == 4)
            raw = re.sub(r"<ref\b[^>]*?/>|<ref\b[^>]*>.*?</ref>", "", cells[1], flags=re.S | re.I)
            names = [team_of(re.sub(r"^\s*and\s+", "", part, flags=re.I))[:2]
                     for part in re.split(r"<br\s*/?>", raw, flags=re.I)]
            result[start] = [(name, link) for name, link in names if name and not re.search(r"not awarded|no playoffs", name, re.I)]
    return result


def ushl_listed_regular(text, season):
    """The Anderson Cup column of the USHL junior seasons list."""
    for _, _, table in leaf_tables(text):
        for kind, cells in rows_of(table)[1]:
            if kind == "d" and len(cells) == 8 and re.fullmatch(rf"{season}{DASH}\d{{2,4}}", clean(cells[1])):
                return team_of(re.sub(r"<small>.*?</small>|\{\{small\|.*?\}\}", "", cells[6], flags=re.I))[:2]
    return None, None


def round_stage(name):
    """How far into the playoffs a round is, from its name (0 wild card ... 6 the final), so the two conferences' brackets, which name their rounds differently, line up; None when it is not told."""
    n = (name or "").lower()
    if re.search(r"wild ?card|^preliminary|tie.?breaker", n): return 0
    if (re.search(r"(kelly|riley) cup", n) and re.search(r"\bfinals?\b", n)
        or re.fullmatch(r"(?:(?:kelly|riley|turner|clark|(?:j\. ross )?robertson|ed chynoweth|president's|commissioner'?s?|ignite) cup|gilles-courteau trophy)(?: finals?)?|(?:the )?finals?|(?:whl|wchl|qmjhl) championship", n)): return 6
    if re.search(r"conference final", n): return 5
    if re.search(r"(?:division|regional) final", n): return 4
    if re.search(r"semifinal|second round", n): return 3
    if re.search(r"quarterfinal", n): return 2
    if re.search(r"first round|round 1", n): return 1
    return None
