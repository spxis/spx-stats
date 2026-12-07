import unittest

from ajhl import club_series, cup_name, listed_finals, record_rows, saints_results, tables
from centennial import centennial_entrants, centennial_finalists
from season import Clubs
from parse import bracket_series, parse_standings


class AlbertaHockey(unittest.TestCase):
    def test_club_history_keeps_combined_loss_column(self):
        text = """{{Alternating rows table|class=wikitable}}
|-
! Season !! GP !! W !! L !! T/OTL !! Pts !! Regular season !! Post-season
|-
| 2003–04 || 60 || 43 || 13 || 4 || 90 || 1st South || Won semifinal against [[Foes]] (4:2)
{{end}}"""
        year, stats, finish, playoffs = next(record_rows(text))
        self.assertEqual((year, stats["combined_losses"], finish), (2003, 4, "1st South"))
        clubs = Clubs([{"team": name, "link": name} for name in ("Club", "Foes")])
        match = next(club_series(playoffs, "Club", clubs, "enwiki:Club@1"))
        self.assertEqual((match["winner"], match["loser"], match["ww"], match["lw"]), ("Club", "Foes", 4, 2))

    def test_division_without_goal_columns(self):
        text = """== Regular season ==
{{alternating rows table|class=wikitable}}
|+ {{font color|#FFFFFF|North division}}
! Rank !! Team !! GP !! W !! L !! OTL !! SOL !! Pts
|-
| 1 || [[Whitecourt Wolverines]] || 54 || 36 || 12 || 3 || 3 || 78
{{end}}"""
        [result], warnings = parse_standings(tables(text), ohl=True, goals_required=False)
        self.assertFalse(warnings)
        self.assertEqual((result["division"], result["pts"], result["sol"]), ("North division", 78, 3))

    def test_byes_do_not_join_teams_from_different_slots(self):
        text = """{{8TeamBracket
| RD1-team01 = Buyes | RD1-score01 =
| RD1-team03 = Canucks | RD1-score03 = 4
| RD1-team04 = Eagles | RD1-score04 = 0
}}"""
        self.assertEqual(bracket_series(text, marked_ties=True)[0],
                         [("Round 1", "Canucks", None, 4, "Eagles", None, 0)])

    def test_championship_names_change_by_year_of_playoffs(self):
        self.assertEqual(cup_name(1963), "AJHL Championship")
        self.assertEqual(cup_name(1964), "Carling O'Keefe Cup")
        self.assertEqual(cup_name(2007), "Enerflex Cup")
        self.assertEqual(cup_name(2017), "Inter Pipeline Cup")
        league = {"text": """|+ League champions by year
| 2008 || [[Camrose Kodiaks|Camrose]] || [[Fort McMurray Oil Barons]]
| 2020 || colspan=2|''Not awarded''
== National championships ==
"""}
        self.assertEqual(list(listed_finals(league)), [(2007, "Camrose", "Fort McMurray Oil Barons")])

    def test_saints_history_preserves_game_wins(self):
        text = """=== Playoff record ===
*1981 ''Won League''
:'''St. Albert Saints''' defeated [[Red Deer Rustlers]] ''3-games-to-none''
== Other ==
"""
        year, match = next(saints_results(text))
        self.assertEqual((year, match["winner"], match["ww"], match["lw"]),
                         (1980, "St. Albert Saints", 3, 0))

    def test_national_qualifiers_exclude_roll_of_league_champions(self):
        text = '''== Round robin ==
{{5TeamRR
| team-1 = Calgary Canucks
| team-2 = Grande Prairie Storm
}}
== Roll of League Champions ==
{{#invoke:sports table|main|team1=F|name_F=Fort Saskatchewan Traders}}
'''
        self.assertEqual(list(centennial_entrants(text)), ["Calgary Canucks", "Grande Prairie Storm"])

    def test_national_finalists_can_list_the_winner_second(self):
        winner = "'''" + "[[Red Deer Rustlers]]" + "'''"
        row = f"|[[1971 Centennial Cup|1971]] ||[[Charlottetown Islanders]] ||{winner} || 2–4 ||[[Charlottetown]]"
        self.assertEqual(centennial_finalists(row), {1970: ("Red Deer Rustlers", "Charlottetown Islanders")})


if __name__ == "__main__":
    unittest.main()
