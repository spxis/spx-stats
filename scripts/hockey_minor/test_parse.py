#!/usr/bin/env python3
"""Checks for scripts/hockey_minor: the table shapes the AHL season articles use, in the articles' own wikitext. Pure: no network, no database.
Run:  python3 -I -m unittest discover -s scripts/hockey_minor -p 'test_*.py'     (from the repo root)"""
import datetime, os, sys, unittest
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import fetch as F, parse as P   # noqa: E402

OLD = """==Final standings==
{| class="wikitable"
|-
! bgcolor="#DDDDFF" width="30%" | East
! bgcolor="#DDDDFF" width="5%" | GP
! bgcolor="#DDDDFF" width="5%" | W
! bgcolor="#DDDDFF" width="5%" | L
! bgcolor="#DDDDFF" width="5%" | T
! bgcolor="#DDDDFF" width="7.5%" | Pts
! bgcolor="#DDDDFF" width="7.5%" | GF
! bgcolor="#DDDDFF" width="7.5%" | GA
|-
|[[Providence Reds]] ([[Chicago Black Hawks|CHI]]) ||56||31||21||4||66||196||171
|-
|[[Springfield Indians]] ([[New York Americans|NYA]]) ||56||26||21||9||61||157||149
|}

{| class="wikitable"
|-
! bgcolor="#DDDDFF" width="30%" | West
! bgcolor="#DDDDFF" width="5%" | GP
! bgcolor="#DDDDFF" width="5%" | W
! bgcolor="#DDDDFF" width="5%" | L
! bgcolor="#DDDDFF" width="5%" | T
! bgcolor="#DDDDFF" width="7.5%" | Pts
! bgcolor="#DDDDFF" width="7.5%" | GF
! bgcolor="#DDDDFF" width="7.5%" | GA
|-
|[[Cleveland Barons (1937-1973)|Cleveland Barons]] (independent) ||56||26||21|| 9||61||177||162
|-
|[[Hershey Bears]] ([[Boston Bruins|BOS]]/[[Calgary Flames|CGY]]) ||56||24||23|| 9||57||193||189
|}
==Scoring leaders==
"""

NEW = """== Final standings ==
=== Eastern Conference ===
{| class="wikitable" style="width:50em"
|- bgcolor="#DDDDFF"
! width="35%" | Atlantic Division
! width="5%" | {{abbr|GP|Games played}}
! width="5%" | {{abbr|W|Wins}}
! width="5%" | {{abbr|L|Losses}}
! width="5%" | {{abbr|OTL|Overtime losses}}
! width="5%" | {{abbr|SOL|Shootout losses}}
! width="7.5%" | {{abbr|Pts|Points}}
! width="7.5%" | {{abbr|Pts%|Points percentage}}
! width="7.5%" | {{abbr|GF|Goals for}}
! width="7.5%" | {{abbr|GA|Goals against}}
|- bgcolor=#97DEFF
| '''y–'''[[Charlotte Checkers]] ([[Carolina Hurricanes|CAR]]) || 76 || 51 || 17 || 7 || 1 || '''110''' || .724 || 255 || 189
|- bgcolor=#ffcccc
| '''e–'''[[Hartford Wolf Pack]] ([[New York Rangers|NYR]]) || 76 || 29 || 36 || 7 || 4 || '''69''' || .454 || 209 || 266
|}
=== Western Conference ===
{| class="wikitable" style="width:50em"
! width="35%" | Pacific Division
! GP !! W !! L !! OTL !! SOL !! Pts !! GF !! GA
|-
| [[Cleveland Barons (1937–1973)|Cleveland]] || 10 || 5 || 3 || 1 || 1 || 12 || 30 || 28
|}
== Statistical leaders ==
"""

BRACKET = """{{6TeamBracket-Info |style=2
| RD1=Preliminary Round
| RD2=League Semi-Final
| RD3=Calder Cup Final
| RD1-seed1=E2
| RD1-team1=[[New Haven Eagles|New Haven]]
| RD1-score1=0
| RD1-seed2=W2
| RD1-team2='''[[Hershey Bears|Hershey]]'''
| RD1-score2='''2'''
| RD2-seed1=E1
| RD2-team1=[[Providence Reds|Providence]]
| RD2-score1=1
| RD2-seed2=W1
| RD2-team2='''[[Cleveland Barons (1937–1973)|Cleveland]]'''
| RD2-score2='''3'''
| RD3-seed1=W1
| RD3-team1='''[[Cleveland Barons (1937–1973)|Cleveland]]'''
| RD3-score1='''3'''
| RD3-seed2=W2
| RD3-team2=[[Hershey Bears|Hershey]]
| RD3-score2=2
}}
"""

PROSE = """==Calder Cup playoffs==
;First round
*[[Cleveland Barons (1937-1973)|Cleveland Barons]] defeated [[Syracuse Warriors]] 3 games to 1.
*[[Pittsburgh Hornets]] earned second round bye.
;Finals
*[[Cleveland Barons (1937-1973)|Cleveland Barons]] defeated [[Pittsburgh Hornets]] 4 games to 3, to win the Calder Cup.
* [http://www.hockeydb.com/ihdb/stats/playoffdisplay.php3 list of scores]

==Trophy and Award winners==
"""

GAMES = """{{NHLPlayoffs
|team1=Rochester Americans
|team2=New Haven Nighthawks
|date1=April 3
|score1=4 - 3
|ot1=OT
|won1=1
|date2=April 5
|score2=2 - 1
|won2=1
|date3=April 10
|score3=5 - 2
|won3=2
|date4=April 13
|home4=2
|score4=1 &ndash; 5
|date5=April 14
|score5=4 - 1
|series=New Haven won series 4 – 2
 }}
{{NHLPlayoffs
|team1=Charlotte Checkers
|team2=Providence Bruins
|homeright=yes
|date1=April 20
|home1=2
|score1=5–4
|won1=1
|date2=April 24
|home2=1
|score2=0–3
|won2=1
}}
"""


class Standings(unittest.TestCase):
    def test_old_table_with_ties_and_affiliations(self):
        rows, bad = P.parse_standings(OLD)
        self.assertEqual(bad, [])
        self.assertEqual([(r["team"], r["division"], r["affiliation"], r["w"], r["l"], r["t"], r["pts"], r["gf"], r["ga"]) for r in rows], [
            ("Providence Reds", "East", "CHI", 31, 21, 4, 66, 196, 171),
            ("Springfield Indians", "East", "NYA", 26, 21, 9, 61, 157, 149),
            ("Cleveland Barons", "West", "independent", 26, 21, 9, 61, 177, 162),
            ("Hershey Bears", "West", "BOS/CGY", 24, 23, 9, 57, 193, 189)])
        self.assertEqual([r["rank"] for r in rows], [1, 2, 1, 2])

    def test_new_table_with_otl_sol_and_conference(self):
        rows, bad = P.parse_standings(NEW)
        self.assertEqual(len(rows), 3)
        a = rows[0]
        self.assertEqual((a["team"], a["conference"], a["division"], a["gp"], a["w"], a["l"], a["otl"], a["sol"], a["pts"], a["gf"], a["ga"], a["affiliation"]),
                         ("Charlotte Checkers", "Eastern Conference", "Atlantic Division", 76, 51, 17, 7, 1, 110, 255, 189, "CAR"))
        self.assertIsNone(a.get("t"))
        self.assertEqual(rows[1]["team"], "Hartford Wolf Pack")
        self.assertEqual((rows[2]["conference"], rows[2]["division"], rows[2]["otl"], rows[2]["sol"]), ("Western Conference", "Pacific Division", 1, 1))

    def test_a_cell_with_only_the_city_takes_the_articles_name(self):
        rows, _ = P.parse_standings(NEW)
        self.assertEqual(rows[2]["team"], "Cleveland Barons")


class Playoffs(unittest.TestCase):
    def test_bracket_pairs_teams_two_by_two(self):
        series, odd = P.bracket_series(BRACKET)
        self.assertEqual(odd, [])
        self.assertEqual(series, [
            ("Preliminary Round", "New Haven", "New Haven Eagles", 0, "Hershey", "Hershey Bears", 2),
            ("League Semi-Final", "Providence", "Providence Reds", 1, "Cleveland", "Cleveland Barons (1937–1973)", 3),
            ("Calder Cup Final", "Cleveland", "Cleveland Barons (1937–1973)", 3, "Hershey", "Hershey Bears", 2)])

    def test_sentences_with_games_to_games(self):
        out, unparsed = P.prose_series(PROSE)
        self.assertEqual(unparsed, [])
        self.assertEqual([(r[0], r[1], r[2], r[3], r[4], r[5], r[6]) for r in out], [
            ("First round", "Cleveland Barons", "Cleveland Barons (1937-1973)", "Syracuse Warriors", "Syracuse Warriors", 3, 1),
            ("Finals", "Cleveland Barons", "Cleveland Barons (1937-1973)", "Pittsburgh Hornets", "Pittsburgh Hornets", 4, 3)])

    def test_a_section_of_another_article(self):
        text = "x {{#section:2019 Calder Cup playoffs|2019bracket}} y"
        page = "a <section begin=2019bracket />BRACKET<section end=2019bracket /> b"
        self.assertEqual(P.expand_sections(text, {"2019 Calder Cup playoffs": page}), "x BRACKET y")

    def test_champion_from_the_infobox(self):
        self.assertEqual(P.champion_of("| finals_champ = [[Cleveland Barons (1937–73)|Cleveland Barons]]\n| finals_runner-up = [[Hershey Bears]]"),
                         ("Cleveland Barons", "Cleveland Barons (1937–73)"))
        self.assertEqual(P.champion_of("| finals_runner-up = [[Hershey Bears]]"), (None, None))


class Games(unittest.TestCase):
    def test_score_order_follows_homeright_and_the_winner(self):
        games, _bad = P.playoff_games(GAMES, 1973)
        g = {(x["date"], x["home"]): x for x in games}
        # no homeN: the winner owns the larger number; home-visitor order, so the first number is the home team's
        a = g[(datetime.date(1974, 4, 3), "Rochester Americans")]
        self.assertEqual((a["away"], a["home_pts"], a["away_pts"], a["overtime"]), ("New Haven Nighthawks", 4, 3, True))
        b = g[(datetime.date(1974, 4, 10), "New Haven Nighthawks")]
        self.assertEqual((b["away"], b["home_pts"], b["away_pts"], b["overtime"]), ("Rochester Americans", 5, 2, False))
        # homeN given (team 2 at home), first number is the home team's: 1-5 is a home loss, so the visitor won it
        c = g[(datetime.date(1974, 4, 13), "New Haven Nighthawks")]
        self.assertEqual((c["home_pts"], c["away_pts"]), (1, 5))
        # homeright=yes: visitor-home
        d = g[(datetime.date(1974, 4, 20), "Providence Bruins")]
        self.assertEqual((d["away"], d["home_pts"], d["away_pts"]), ("Charlotte Checkers", 4, 5))
        e = g[(datetime.date(1974, 4, 24), "Charlotte Checkers")]
        self.assertEqual((e["home_pts"], e["away_pts"]), (3, 0))

    def test_a_game_with_neither_home_nor_winner_is_not_guessed(self):
        games, bad = P.playoff_games(GAMES, 1973)
        self.assertEqual(len(games), 6)           # game 5 of the first block names neither homeN nor wonN
        self.assertTrue(any("home side unknown" in b for b in bad))


class Fetch(unittest.TestCase):
    def test_titles(self):
        self.assertEqual(F.season_title("ahl", 1936), "1936–37 AHL season")
        self.assertEqual(F.season_title("ahl", 1999), "1999–00 AHL season")
        self.assertEqual(F.playoffs_title("ahl", 2018), "2019 Calder Cup playoffs")
        self.assertEqual(F.years("ahl")[0], 1936)
        self.assertEqual(F.years("ahl")[-1], 2025)

    def test_templates_and_sections(self):
        self.assertEqual(F.template_titles("{{2005–06 AHL West Division standings}} {{x}}"), ["2005–06 AHL West Division standings"])
        self.assertEqual(F.section_pages("{{#section:2019 Calder Cup playoffs|2019bracket}}"), ["2019 Calder Cup playoffs"])


# ---------------------------------------------------------------------------------------------------------------- the ECHL's shapes
LINKED_HEAD = """== Standings ==<!-- note to editors -->
;Eastern Conference
{| class="wikitable sortable" style="text-align:center"
|-
!  style="width:30%;" class="unsortable"| North Division
!  style="width:5%;"| {{abbr|GP|Games played}}
!  style="width:5%;"| {{abbr|W|Wins}}
!  style="width:5%;"| {{abbr|L|Losses}}
!  style="width:5%;"| {{abbr|[[Overtime (ice hockey)|OTL]]|Overtime losses}}
!  style="width:5%;"| {{abbr|[[Overtime (ice hockey)|SOL]]|Shootout loss}}
!  style="width:5%;"| {{abbr|GF|Goals for}}
!  style="width:5%;"| {{abbr|GA|Goals against}}
!  style="width:5%;"| {{abbr|[[Ice hockey#Periods and overtime|PTS]]|Points}}
|- bgcolor=#ffeeaa
|align=left| '''y''' – [[Newfoundland Growlers]] ([[Toronto Maple Leafs|TOR]]) ||72||43||21||4||4||258||207||'''94'''
|- bgcolor=
|align=left| [[Reading Royals]] ([[Philadelphia Flyers|PHI]]/[[Toronto Maple Leafs|TOR]])||72||34||28||4||6||229||229||'''78'''
|-
|align=left| [[Maine Mariners (ECHL)|Maine Mariners]] (independent)||72||37||32||2||1||221||247||'''77'''
|}
"""

NESTED = """== Regular season ==
=== Standings ===
==== By division ====
'''Eastern Conference'''<br>
{| border="0" cellspacing="0" cellpadding="0"
|-
| colspan="2" |
{| class="wikitable sortable"
|+ Atlantic Division
! style="width 5em;" |
! style="width:20em;" class="unsortable" |
! {{abbr|GP|Games played}}
! {{abbr|W|Wins}}
! {{abbr|L|Losses}}
! {{abbr|OTL|Overtime losses}}
! {{abbr|SOL|Shootout losses}}
! {{abbr|GF|Goals for}}
! {{abbr|GA|Goals against}}
! {{abbr|Pts|Points}}

|- style="text-align: center;"
|| 1
| align=left|[[Elmira Jackals]] ([[Anaheim Ducks|ANA]]/[[Ottawa Senators|OTT]]) || 72 || 45 || 22 || 2 || 3 || 228 || 204 || '''95'''

|- style="text-align: center;"
|| 2
| align=left|[[Wheeling Nailers]] ([[Montreal Canadiens|MTL]]) || 72 || 37 || 26 || 4 || 5 || 219 || 202 || '''83'''
|}
|}
==== By conference ====
{| class="wikitable"
! Eastern Conference
! GP !! W !! L !! OTL !! SOL !! GF !! GA !! PTS
|-
| [[Elmira Jackals]] || 72 || 45 || 22 || 2 || 3 || 228 || 204 || 95
|}
"""

TABLES = """===Kelly Cup finals===
{| cellspacing="10"
| valign="top" |
{| class="wikitable"
! bgcolor="#DDDDDD" colspan="4" | Kelly Cup Finals (1) Atlantic City vs. (2) Columbia
|-
! Date !! Away !! Home
|-
| May 7 || align="right" | '''Atlantic City 1''' || Columbia 0
|-
| May 9 || align="right" | Columbia 2 || '''3 Atlantic City''' || OT
|- align="center"
| colspan="4" | '''''Atlantic City wins series and [[Kelly Cup]] 2&ndash;0'''''
|}
|}
"""

BLOCKS = """== First round ==
=== American Conference quarterfinals ===
==== (1) Charlotte Checkers vs. (8) Toledo Walleye ====
{{NHLPlayoffs
|team1= Charlotte Checkers
|team2= Toledo Walleye
|date1= April 2
|home1= 1
|score1= 3 &ndash; 1
|won1= 1
|date2= April 3
|home2= 2
|score2= 2 &ndash; 4
|won2= 1
|series= Charlotte wins series 3 &ndash; 1}}
== Conference Finals ==
=== American Conference ===
==== (1) Charlotte Checkers vs. (2) Reading Royals ====
{{NHLPlayoffs
|team1= Charlotte Checkers
|team2= Reading Royals
|series= Reading wins series 4-3}}
"""


class Echl(unittest.TestCase):
    def test_header_cells_with_links_and_a_comment_after_the_heading(self):
        rows, bad = P.parse_standings(P.strip_comments(LINKED_HEAD), v2=True)
        self.assertEqual([r["team"] for r in rows], ["Newfoundland Growlers", "Reading Royals", "Maine Mariners"])
        self.assertEqual((rows[0]["otl"], rows[0]["sol"], rows[0]["pts"], rows[0]["gf"]), (4, 4, 94, 258))
        self.assertEqual(rows[0]["conference"], "Eastern Conference")        # a ';Eastern Conference' line, not a heading
        self.assertEqual(rows[0]["division"], "North Division")
        self.assertEqual([(r["affiliation"], r["affiliation_links"]) for r in rows],
                         [("TOR", "Toronto Maple Leafs"), ("PHI/TOR", "Philadelphia Flyers/Toronto Maple Leafs"), ("independent", None)])

    def test_a_table_in_a_table_with_a_rank_column_and_a_conference_table_left_out(self):
        rows, bad = P.parse_standings(NESTED, v2=True)
        self.assertEqual([(r["team"], r["division"], r["conference"], r["gp"], r["pts"]) for r in rows],
                         [("Elmira Jackals", "Atlantic Division", "Eastern Conference", 72, 95), ("Wheeling Nailers", "Atlantic Division", "Eastern Conference", 72, 83)])
        self.assertEqual(rows[0]["affiliation_links"], "Anaheim Ducks/Ottawa Senators")

    def test_footnote_marks_and_ind_are_not_affiliations(self):
        self.assertEqual(P.affiliation_of("[[Columbia Inferno]] (z)"), (None, None))
        self.assertEqual(P.affiliation_of("[[Utah Grizzlies]] (Ind.)"), ("independent", None))
        self.assertEqual(P.affiliation_of("[[Rapid City Rush]] ({{abbr|Ind.|Independent}})"), ("independent", None))
        self.assertEqual(P.affiliation_of("[[Toledo Storm]] ([[Detroit Red Wings|DET]]/[[San Jose Sharks|SJS)]]"), ("DET/SJS", "Detroit Red Wings/San Jose Sharks"))

    def test_game_tables_give_games_and_series_with_the_round_in_the_title(self):
        series, games, bad = P.table_games(TABLES, 2002)
        self.assertEqual(bad, [])
        self.assertEqual([(s["round"], s["team1"], s["team2"], s["wins1"], s["wins2"]) for s in series], [("Kelly Cup Finals", "Atlantic City", "Columbia", 2, 0)])
        self.assertEqual([(g["date"], g["home"], g["away"], g["home_pts"], g["away_pts"], g["overtime"]) for g in games],
                         [(datetime.date(2003, 5, 7), "Columbia", "Atlantic City", 0, 1, False), (datetime.date(2003, 5, 9), "Atlantic City", "Columbia", 3, 2, True)])

    def test_game_blocks_give_a_series_under_its_round(self):
        series, bad = P.block_series(BLOCKS)
        self.assertEqual(bad, [])
        self.assertEqual([(s["round"], s["group"], s["wins1"], s["wins2"]) for s in series], [("American Conference quarterfinals", "First round", 3, 1), ("Conference Finals", "Conference Finals", 3, 4)])

    def test_rounds_are_tidied_and_staged(self):
        self.assertEqual(P.tidy_round("Divisional Semifinals <br/> April 2–8"), "Division Semifinals")
        self.assertEqual(P.tidy_round("Conference Quarterfinals (Best of 5)"), "Conference Quarterfinals")
        self.assertEqual(P.tidy_round("Kelley Cup Finals"), "Kelly Cup Finals")
        self.assertEqual([P.round_stage(x) for x in ("Division Wild Card", "Conference First Round", "Conference Quarterfinals", "Division Semifinals", "Division Finals", "Conference Finals", "Kelly Cup Finals", "Riley Cup Final", "Riley Cup")], [0, 1, 2, 3, 4, 5, 6, 6, 6])
        self.assertIsNone(P.round_stage("Playoffs"))

    def test_a_bracket_template_is_read_from_its_own_page(self):
        tpl = {"2013 Kelly Cup Playoffs": "<noinclude>doc</noinclude>{{4TeamBracket | RD1=Semis | RD1-team01=A | RD1-score01=4 | RD1-team02=B | RD1-score02=1}}"}
        out = P.expand_named("==Bracket==\n{{2013 Kelly Cup Playoffs}}\n", tpl)
        self.assertIn("4TeamBracket", out)
        self.assertNotIn("doc", out)
        self.assertEqual(P.bracket_series(out)[0], [("Semis", "A", None, 4, "B", None, 1)])

    def test_the_list_of_seasons_names_the_champion(self):
        lst = """{| class="wikitable"
|-
! No. !! Season !! Teams !! Games !! Start !! Finish !! Top !! Champion
|-
|1
|[[1988–89 ECHL season|1988–89]]
|5
|60
|
|April 12
|[[Erie Panthers]] <small>(37–20–3)</small>
|[[Carolina Thunderbirds]]
|}"""
        self.assertEqual(P.listed_champions(lst), {1988: ("Carolina Thunderbirds", "Carolina Thunderbirds")})

    def test_fetch_titles_and_templates(self):
        self.assertEqual(F.season_title("echl", 1988), "1988–89 ECHL season")
        self.assertEqual(F.playoffs_title("echl", 2018), "2019 Kelly Cup playoffs")
        self.assertEqual((F.years("echl")[0], F.years("echl")[-1]), (1988, 2025))
        self.assertEqual(F.bracket_templates("{{2013 Kelly Cup Playoffs}} {{2005 Riley Cup playoffs}} {{x}}"), ["2005 Riley Cup playoffs", "2013 Kelly Cup Playoffs"])


class Ihl(unittest.TestCase):
    def test_title_for_the_century_boundary_and_revival(self):
        self.assertEqual(F.season_title("ihl", 1999), "1999–2000 IHL season")
        self.assertEqual(F.years("ihl2"), [2007, 2008, 2009])

    def test_numbered_slots_and_marked_winner_with_equal_game_counts(self):
        bracket = """{{4TeamBracket
| RD1=Turner-Cup-Semifinals
| RD1-team1=Detroit Bright's Goodyears
| RD1-team3=Windsor
| RD1-score3=1
| RD1-team4=Detroit Auto Club
| RD1-score4='''1*'''
}}"""
        rows, bad = P.bracket_series(bracket, marked_ties=True)
        self.assertEqual(bad, [])
        self.assertEqual(rows, [("Turner-Cup-Semifinals", "Detroit Auto Club", None, 1, "Windsor", None, 1)])

    def test_cup_table_with_shared_finalist(self):
        table = """{| class="wikitable"
! Season !! Champion !! Finalist !! Games
|-
| [[1945–46 IHL season|1946]] || [[Detroit Auto Club]] || rowspan="2" | [[Detroit Bright's Goodyears]] || 2-1
|-
| [[1946–47 IHL season|1947]] || [[Windsor Spitfires (IHL)|Windsor Spitfires]] || 3-0
|}"""
        finals = P.turner_finals(table)
        self.assertEqual(finals[1945][4:], (2, 1))
        self.assertEqual(finals[1946], ("Windsor Spitfires", "Windsor Spitfires (IHL)", "Detroit Bright's Goodyears", "Detroit Bright's Goodyears", 3, 0))

    def test_prose_series_excludes_round_robin_games(self):
        text = """==Turner Cup-Playoffs==
===Quarterfinals===
* '''[[Port Huron Flags]]''' - [[Muskegon Mohawks]] 4:2 on series
===Semifinals===
* '''Des Moines''' - Dayton 4:2
===Final===
* '''Port Huron Flags''' - Des Moines Oak Leafs 4:2 on series
"""
        rows, bad = P.prose_series(text, ihl=True)
        self.assertEqual(bad, [])
        self.assertEqual([(r[0], r[1], r[3], r[5], r[6]) for r in rows],
                         [("Quarterfinals", "Port Huron Flags", "Muskegon Mohawks", 4, 2), ("Final", "Port Huron Flags", "Des Moines Oak Leafs", 4, 2)])

    def test_turner_round_order(self):
        labels = ["Turner Cup-1/8 Finals", "Turner-Cup-Quarterfinals", "Turner Cup-Semifinals", "Turner-Cup-Final"]
        self.assertEqual([P.round_stage(P.tidy_round(label)) for label in labels], [1, 2, 3, 6])


class Ohl(unittest.TestCase):
    def test_oha_groups_and_a_club_without_a_record(self):
        text = """==1933–34==
{| class="wikitable"
|-
! Team !! GP !! W !! L !! T !! Pts !! GF !! GA
|-
|colspan="8"| '''Group 7'''
|-
| [[Oshawa Majors]] || 15 || 12 || 2 || 1 || 25 || 93 || 27
|-
|colspan="8"| '''Group 11B'''
|-
| [[Windsor Wanderers]] ||colspan="7"|''Only Jr. A team in group''
|}
==1934–35==
"""
        rows, _ = P.parse_standings(P.oha_season(text, 1933), v2=True, ohl=True)
        self.assertEqual([(r["team"], r["division"], r["rank"]) for r in rows],
                         [("Oshawa Majors", "Group 7", 1), ("Windsor Wanderers", "Group 11B", None)])

    def test_conference_table_with_division_column(self):
        text = """==Regular season==
===Eastern conference===
{| class="wikitable"
|-
! Rank !! Team !! DIV !! GP !! W !! L !! OTL !! SL !! Pts !! GF !! GA
|-
| 1 || z-[[Barrie Colts]] || Central || 68 || 45 || 16 || 6 || 1 || 97 || 320 || 220
|}"""
        rows, bad = P.parse_standings(text, v2=True, ohl=True)
        self.assertEqual(bad, [])
        self.assertEqual([(r["team"], r["division"], r["conference"], r["sol"]) for r in rows],
                         [("Barrie Colts", "Central Division", "Eastern Conference", 1)])

    def test_aggregate_goals_are_separate_from_games_won(self):
        text = """==Playoffs==
===Group Semifinals===
:'''[[Kitchener Greenshirts|Kitchener Empires]]''' beat [[Galt Terrier Pups]] 5 goals to 4.
::(1-3, 4-1)
"""
        row, = P.ohl_prose_series(text)
        self.assertEqual((row["kind"], row["gw"], row["gl"], row["ww"], row["lw"]), ("total goals", 5, 4, 1, 1))

    def test_points_bracket_can_report_a_tied_game(self):
        text = """==Playoffs==
===J. Ross Robertson Cup===
{{NHLPlayoffs
|team1=Kitchener Rangers
|team2=Sault Ste. Marie Greyhounds
|score1=5–0
|won1=1
|score2=3–3
|won2=
}}
{{NHLPlayoffs
|team1=Kitchener Rangers
|team2=Sault Ste. Marie Greyhounds
|score1=4–1
|won1=1
|series=Kitchener wins series 3–1
}}
"""
        rows, bad = P.block_series(text, ohl=True)
        self.assertEqual(bad, [])
        self.assertEqual((rows[0]["wins1"], rows[0]["wins2"]), (2, 0))

    def test_trophy_years_and_default(self):
        text = """{| class="wikitable"
! Season !! Champion !! Series !! Finalist !! Subsequent results
|-
| [[1934–35 OHA season|1934–35]] || [[Kitchener Greenshirts]] || ''Default'' || [[Oshawa Generals|Oshawa Majors]] ||
|}"""
        self.assertEqual(P.trophy_finals(text)[1934],
                         ("Kitchener Greenshirts", "Kitchener Greenshirts", "Oshawa Majors", "Oshawa Generals", None, None))


class MemorialCup(unittest.TestCase):
    def test_finalists_strip_league_labels(self):
        text = """{| class="wikitable"
! Cup !! Champion !! Score !! Runner-up !! Semifinalist !! Host
|-
| [[1972 Memorial Cup|1972]]
| [[Cornwall Royals]] {{small|(QMJHL)}}
| 2–1
| [[Peterborough Petes]] {{small|(OHA)}}
| [[Edmonton Oil Kings (WCHL)|Edmonton Oil Kings]] {{small|(WCHL)}}
| [[Ottawa]]
|}"""
        entrants, a, b = P.memorial_finalists(text)[1972]
        self.assertEqual((a, b), (2, 1))
        self.assertEqual(entrants[1:], [("Peterborough Petes", "Peterborough Petes"),
                                       ("Edmonton Oil Kings", "Edmonton Oil Kings (WCHL)")])

    def test_score_list_keeps_stage_and_reads_published_formats(self):
        text = """==Scores==
'''Round-robin'''
*May 9 Spokane 5, Val-d'Or 4
*May 10 – Portland – 6, Guelph – 2
'''Final'''
*May 17 Portland 4, Guelph 3 (OT)
"""
        games = P.memorial_games(text)
        self.assertEqual([(r, w[0], l[0], a, b) for r, w, l, a, b in games],
                         [("Round-robin", "Spokane", "Val-d'Or", 5, 4),
                          ("Round-robin", "Portland", "Guelph", 6, 2),
                          ("Final", "Portland", "Guelph", 4, 3)])

    def test_game_boxes_use_the_named_winner_and_skip_league_playoffs(self):
        text = """==Tournament games==
===Championship game===
{{NHLPlayoffs
|team1=[[Erie Otters]]
|team2=[[Windsor Spitfires]]
|score1=3 &ndash; 4
|won1=2
}}
==Road to the Cup==
===OHL playoffs===
{{NHLPlayoffs|team1=Erie|team2=Owen Sound|score1=4–1|won1=1}}
"""
        self.assertEqual(P.memorial_games(text),
                         [("Championship game", ("Windsor Spitfires", "Windsor Spitfires"),
                           ("Erie Otters", "Erie Otters"), 4, 3)])


class QuebecHockeyTest(unittest.TestCase):
    def test_division_and_overall_tables_use_one_club_spelling(self):
        text = """==Standings==
{| class="wikitable"
! Division Telus Centre !! GP !! W !! L !! OTL !! SL !! PTS !! GF !! GA
|-
| [[Quebec Remparts|Québec Remparts]] || 68 || 49 || 16 || 1 || 2 || 101 || 284 || 203
|}
{| class="wikitable"
! Overall !! GP !! W !! L !! OTL !! SL !! PTS !! GF !! GA
|-
| [[Quebec Remparts]] || 68 || 49 || 16 || 1 || 2 || 101 || 284 || 203
|}
"""
        rows, errors = P.qmjhl_standings(text)
        self.assertEqual(errors, [])
        self.assertEqual([(r["team"], r["division"]) for r in rows],
                         [("Quebec Remparts", "Division Telus Centre"), ("Quebec Remparts", "Overall")])

    def test_historical_best_of_nine_series_preserves_five_wins(self):
        text = """==Playoffs==
;Quarterfinals
* Hull Olympiques defeated Shawinigan Cataractes 5 games to 0.
;Finals
* Hull Olympiques defeated Drummondville Voltigeurs 5 games to 0.
"""
        rows = P.ohl_prose_series(text, semicolon_rounds=True)
        self.assertEqual([(r["round"], r["ww"], r["lw"]) for r in rows], [("Quarterfinals", 5, 0), ("Finals", 5, 0)])

    def test_trophy_game_wins_omit_ties(self):
        text = """{| class="wikitable"
! Season !! Champion !! <small>Games won</small> !! Finalist
|-
| [[1971–72 QMJHL season|1971–72]] || [[Cornwall Royals]] (1) || 4–2–1 || Quebec Remparts
|}
"""
        self.assertEqual(P.trophy_finals(text, "Games won")[1971],
                         ("Cornwall Royals", "Cornwall Royals", "Quebec Remparts", None, 4, 2))


class WesternHockeyTest(unittest.TestCase):
    def test_sports_table_puts_overtime_and_shootout_losses_in_the_record(self):
        text = """==Conference standings==
{{#invoke:sports table|main|style=WL OT
|title=Eastern Conference
|team1=WIN|name_WIN=[[Winnipeg Ice]]|group_WIN=East
|win_WIN=53|loss_WIN=10|OTloss_WIN=3|SOloss_1=2|gf_WIN=317|ga_WIN=169
}}
"""
        row, = P.sports_table_standings(text)
        self.assertEqual((row["team"], row["conference"], row["division"], row["rank"]),
                         ("Winnipeg Ice", "Eastern Conference", "East Division", 1))
        self.assertEqual((row["gp"], row["pts"], row["otl"], row["sol"]), (68, 111, 3, 2))
        self.assertTrue(row["conference_order"])

    def test_cup_final_excludes_tied_games_from_the_win_count(self):
        text = """{| class="wikitable"
!Season
!Winning team
!Finalist
!Games
|-
|[[1967–68 WCHL season|1967–68]]
|[[Estevan Bruins]]
|[[Flin Flon Bombers]]
|4–0–1
|}
"""
        self.assertEqual(P.whl_finals(text)[1967],
                         ("Estevan Bruins", "Estevan Bruins", "Flin Flon Bombers", "Flin Flon Bombers", 4, 0))

    def test_tiebreaker_is_a_published_one_game_matchup(self):
        text = """==Regular season==
===Eastern Conference Tiebreaker===
==== Red Deer Rebels vs. Prince Albert Raiders ====
{{NHLPlayoffs|team1=Red Deer Rebels|team2=Prince Albert Raiders|score1=3–5|won1=2}}
"""
        rows, errors = P.block_series(text, whl=True)
        self.assertEqual(errors, [])
        self.assertEqual([(x["round"], x["wins1"], x["wins2"]) for x in rows],
                         [("Eastern Conference Tiebreaker", 0, 1)])

    def test_memorial_game_boxes_preserve_the_printed_semifinal_stage(self):
        text = """==Scores==
{{Ice hockey box|team1=Ottawa|team2=Belleville|score=4–5}}
'''Semi-final'''
{{Ice hockey box|team1=Ottawa|team2=Belleville|score=4–2}}
'''Final'''
{{Ice hockey box|team1=Ottawa|team2=Calgary|score=7–6}}
"""
        self.assertEqual([row[0] for row in P.memorial_games(text)], ["Scores", "Semi-final", "Final"])


class USHL(unittest.TestCase):
    def test_conference_table_without_goals_ignores_goalie_table(self):
        text = """==Regular season==
===Eastern Conference===
{|
! Team !! GP !! W !! L !! OTL !! SOL !! Pts
|-
| [[Youngstown Phantoms]] || 62 || 43 || 14 || 3 || 2 || 91
|}
===Leading goaltenders===
{|
! Player !! Team !! GP !! W !! L !! GA
|-
| A. Goaltender || [[Youngstown Phantoms]] || 30 || 19 || 11 || 82
|}
"""
        rows, bad = P.parse_standings(text, ushl=True)
        self.assertEqual(bad, [])
        row, = rows
        self.assertEqual((row["team"], row["conference"], row["pts"], row["sol"]),
                         ("Youngstown Phantoms", "Eastern Conference", 91, 2))
        self.assertIsNone(row.get("gf"))

    def test_individual_scores_count_wins_per_game(self):
        text = """{{4TeamBracket
|RD1=Quarterfinal (Best-of-3)
|RD1-team1=Omaha|RD1-score1-1=7|RD1-score1-2=0|RD1-score1-3=2
|RD1-team2=Lincoln|RD1-score2-1=1|RD1-score2-2=1*|RD1-score2-3=3
}}"""
        series, bad = P.bracket_series(text, marked_ties=True, game_scores=True)
        self.assertEqual(bad, [])
        self.assertEqual(series, [("Quarterfinal (Best-of-3)", "Omaha", None, 1, "Lincoln", None, 2)])
        self.assertEqual(P.ushl_round(series[0][0]), "Quarterfinals")

    def test_cup_tie_preserves_both_clubs(self):
        text = """=== Anderson Cup Champions ===
{|
! Year !! Club
|-
| [[2004–05 USHL season|2004–05]] || [[Cedar Rapids RoughRiders]]<br /> and Omaha Lancers (tie)
|}
"""
        self.assertEqual(P.ushl_champion_rows(text, "Anderson Cup Champions"),
                         {2004: [("Cedar Rapids RoughRiders", "Cedar Rapids RoughRiders"), ("Omaha Lancers", None)]})

    def test_club_table_distinguishes_goals_from_series_wins(self):
        text = """{|
! Season !! GP !! Finish !! Playoffs
|-
| 1981–82 || 48 || 6th || 3–2 in Clark Cup round-robin<br>(W, 11–5 vs. [[Dubuque Fighting Saints (1980–2001)|Dubuque]])<br>Lost Clark Cup final, 2–3 vs. [[Sioux City Musketeers]]
|}"""
        cell = P.ushl_club_playoffs(text, 1981)
        self.assertEqual(P.ushl_club_series(cell), [("Clark Cup Final", "Sioux City Musketeers", "Sioux City Musketeers", 2, 3)])
        self.assertEqual(P.ushl_club_round_robin(cell), [("Dubuque", "Dubuque Fighting Saints (1980–2001)", 11, 5)])


class Sphl(unittest.TestCase):
    def test_tooltip_headers_in_an_overall_standings_table(self):
        text = """==Regular season==
===Final standings===
{| class="wikitable"
! Team !! {{tooltip|GP|Games played}} !! {{tooltip|W|Wins}} !! {{tooltip|L|Losses}}
! {{tooltip|OTL|Overtime losses}} !! {{tooltip|GF|Goals for}} !! {{tooltip|GA|Goals against}} !! {{tooltip|Pts|Points}}
|-
| [[Knoxville Ice Bears]]<sup>‡</sup> || 52 || 32 || 16 || 4 || 199 || 169 || '''68'''
|}
"""
        rows, errors = P.parse_standings(text, sphl=True)
        self.assertEqual(errors, [])
        row, = rows
        self.assertEqual((row["team"], row["division"], row["conference"], row["rank"], row["gp"], row["pts"]),
                         ("Knoxville Ice Bears", "Overall", None, 1, 52, 68))

    def test_bracket_counts_wins_from_played_games_and_leaves_byes_open(self):
        text = """{{6TeamBracket
| RD1-team1=[[Columbus Cottonmouths]]
| RD1-score1-1=4
| RD1-team2=[[Fayetteville FireAntz]]
| RD1-score2-1=2
| RD1-team3=[[Knoxville Ice Bears]]
| RD2-team1=[[Columbus Cottonmouths]]
| RD2-score1-1=5
| RD2-score1-2=3
| RD2-score1-3=X
| RD2-team2=[[Macon Trax]]
| RD2-score2-1=1
| RD2-score2-2=2
| RD2-score2-3=X
}}"""
        rows, errors = P.bracket_series(text, sphl=True)
        self.assertEqual(errors, [])
        self.assertEqual([(r[0], r[1], r[3], r[4], r[6]) for r in rows],
                         [("Semifinals", "Columbus Cottonmouths", 1, "Fayetteville FireAntz", 0),
                          ("President's Cup Final", "Columbus Cottonmouths", 2, "Macon Trax", 0)])

    def test_season_start_year_and_cancelled_trophy(self):
        text = """==Champions==
===President's Cup===
{| class="wikitable"
! Season !! Winner !! Runner-up
|-
| [[2019–20 SPHL season|2020]] || colspan=2|Not awarded
|-
| [[2020–21 SPHL season|2021]] || [[Pensacola Ice Flyers]] || Macon Mayhem
|}
===William B. Coffey Trophy===
{| class="wikitable"
! Season !! Winner !! Title
|-
| [[2020–21 SPHL season|2020–21]] || [[Macon Mayhem]] || 2
|}
"""
        self.assertEqual(P.sphl_award_winners(text, "President's Cup"),
                         {2020: ("Pensacola Ice Flyers", "Pensacola Ice Flyers")})
        self.assertEqual(P.sphl_award_winners(text, "William B. Coffey Trophy"),
                         {2020: ("Macon Mayhem", "Macon Mayhem")})


class NahlSourceTest(unittest.TestCase):
    def test_season_titles_follow_league_name_changes(self):
        self.assertEqual([F.season_title("nahl", y) for y in (1975, 1984, 1992, 1999)],
                         ["1975–76 GLJHL season", "1984–85 NAJHL season", "1992–93 NAHL season", "1999–2000 NAHL season"])

    def test_clinch_letters_do_not_change_team_or_division(self):
        rows, bad = P.parse_standings("""==Regular season==
===North Division===
{|
! Team !! GP !! W !! L !! OL !! SL !! Pts
|-
| '''xyz''' – [[Team A]] || 56 || 43 || 9 || 2 || 2 || 90
|}
""", nahl=True)
        self.assertEqual(bad, [])
        self.assertEqual([(r["team"], r["division"], r["otl"], r["sol"], r["pts"]) for r in rows],
                         [("Team A", "North Division", 2, 2, 90)])

    def test_bracket_reads_game_wins_single_game_and_round_robin(self):
        text = """{{12TeamBracket-semifinal-RR
|RD1=Division Finals<br>(Best-of-3)
|RD1-team1=[[Club A]] |RD1-score1-1=4 |RD1-score1-2=1 |RD1-score1-3=3*
|RD1-team2=[[Club B]] |RD1-score2-1=1 |RD1-score2-2=2 |RD1-score2-3=2
|RD1-team3=Club C
|RD2=Semifinal<br>(Round Robin)
|RD2-team1=Club A |RD2-score1-2=2 |RD2-score1-3=3
|RD2-team2=Club D |RD2-score2-1=2
|RD2-team3=Club C |RD2-score3-1=1
|RD3=Championship<br>(Best-of-1)
|RD3-team1=Club A |RD3-score1=6
|RD3-team2=Club C |RD3-score2=4
}}"""
        series, bad = P.nahl_bracket_series(text)
        self.assertEqual(bad, [])
        self.assertEqual([(name, a[0], b[0], wa, wb) for name, _, a, b, wa, wb in series],
                         [("Division Finals", "Club A", "Club B", 2, 1),
                          ("Semifinals (Round Robin)", "Club A", "Club D", 0, 0),
                          ("Semifinals (Round Robin)", "Club A", "Club C", 1, 0),
                          ("Robertson Cup Final", "Club A", "Club C", 1, 0)])

    def test_summary_wins_are_not_goal_scores(self):
        series, bad = P.nahl_bracket_series("""{{8TeamBracket
|RD1=Championship<br>(Best-of-3)
|RD1-team1=Club A |RD1-score1=2
|RD1-team2=Club B |RD1-score2=1
}}""")
        self.assertEqual(bad, [])
        self.assertEqual(series[0][-2:], (2, 1))

    def test_empty_infobox_field_does_not_read_the_next_field(self):
        self.assertEqual(P.champion_of("| finals_champ = \n| finals_runner-up = Club A\n"), (None, None))
        self.assertIsNone(P.infobox_value("| season_champs = \n| MVP = A Player\n", "season_champs"))


class FederalTests(unittest.TestCase):
    def test_division_headers_and_split_wins(self):
        text = """== Regular season ==
{| class="wikitable"
! colspan="11" | Continental Division
|-
! Team !! GP !! W !! L !! OW !! SW !! OL !! GF !! GA !! Pts !! %
|-
| [[Columbus River Dragons]] || 56 || 28 || 16 || 4 || 2 || 4 || 192 || 159 || 100 || .617
|-
! colspan="11" | Empire Division
|-
! Team !! GP !! W !! L !! OW !! SW !! OL !! GF !! GA !! Pts !! %
|-
| [[Binghamton Black Bears]] || 56 || 44 || 6 || 3 || 2 || 1 || 289 || 141 || 143 || .851
|}
"""
        rows, bad = P.parse_standings(text, fphl=True)
        self.assertEqual(bad, [])
        self.assertEqual([(r["division"], r["rank"], r["w"], r["rw"], r["sow"], r["pct"]) for r in rows],
                         [("Continental Division", 1, 34, 28, 2, ".617"), ("Empire Division", 1, 49, 44, 2, ".851")])

    def test_first_round_and_single_game_play_in(self):
        text = """== Commissioners Cup playoffs ==
=== Wild Card ===
*[[Blue Ridge Bobcats]] defeated [[Baton Rouge Zydeco]] 5–2
=== First Round ===
* (1) '''[[New Jersey Outlaws]]''' - (6) [[Cape Cod Bluefins]] 3:0
* (2) '''[[Some Club]]''' received a bye to the final.
=== Final ===
* [[Binghamton Black Bears]] defeated [[Carolina Thunderbirds]] 3 games to none
"""
        rows = P.ohl_prose_series(text, fphl=True)
        self.assertEqual([(r["round"], r["ww"], r["lw"]) for r in rows],
                         [("Wild Card", 1, 0), ("First Round", 3, 0), ("Final", 3, 0)])

    def test_league_table_distinguishes_cancelled_and_replacement_cups(self):
        text = """==Championship==
{| class="wikitable"
!Year
!Winner
!Runner-up
!Result
|-
|2020
|colspan=3| Not awarded
|-
|2021{{efn|Called the Ignite Cup.}} || [[Columbus River Dragons]] || Elmira Enforcers ||align=center| 3-0
|}
"""
        self.assertEqual(P.fphl_finals(text),
                         {2020: ("Columbus River Dragons", "Columbus River Dragons", "Elmira Enforcers", None, 3, 0)})

    def test_open_season_alignment_is_separate_from_standings(self):
        text = """==Teams==
{| class="wikitable"
|-
|colspan=5 | '''Eastern Conference'''
|-
|colspan=5 | '''Great Lakes Division'''
|-
! Team !! Home arena !! Capacity !! City !! Joined League
|-
| [[Motor City Rockers]] || [[Yack Arena]] || 3,800 || [[Wyandotte, Michigan]] || 2022
|}
"""
        self.assertEqual(P.parse_standings(text, fphl=True), ([], []))
        self.assertEqual([(r["team"], r["conference"], r["division"]) for r in P.fphl_alignment(text)],
                         [("Motor City Rockers", "Eastern Conference", "Great Lakes Division")])


if __name__ == "__main__":
    unittest.main()
