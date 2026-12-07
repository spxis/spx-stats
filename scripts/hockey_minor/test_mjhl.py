"""Offline examples from English Wikipedia's Manitoba junior hockey tables."""
import unittest

import mjhl as M


class ManitobaTest(unittest.TestCase):
    def test_early_and_cancelled_championships(self):
        text = """== Turnbull Cup Champions ==
{| class="wikitable"
! Year !! Champion !! Runner-up
|-
| 1918 || '''Selkirk Fishermen''' || Fort Rouge Wanderers
|-
| [[2019–20 MJHL season|2020]] || colspan=2 | ''No champion''
|}
== Post MJHL Playoffs ==
"""
        self.assertEqual(M.league_finals(text), {
            1917: ("Selkirk Fishermen", "Fort Rouge Wanderers"), 2019: ("", ""),
        })

    def test_repeated_headers_keep_each_division_rank(self):
        text = """== Standings ==
{|
! Addison Division !! GP !! W !! L !! Pts
|-
| [[Selkirk Steelers]] || 62 || 44 || 18 || 88
|-
! Sherwood Division !! GP !! W !! L !! Pts
|-
| [[Portage Terriers]] || 62 || 42 || 20 || 84
|}
"""
        rows, issues = M.regular_tables(text)
        self.assertFalse(issues)
        self.assertEqual([(row["division"], row["rank"], row["w"]) for row in rows],
                         [("Addison Division", 1, 44), ("Sherwood Division", 1, 42)])

    def test_playoff_result_keeps_scoring_basis(self):
        self.assertEqual(M.playoff_prose(":West Kildonan lost '''St. Boniface''' ''9-points-to-7 points''"),
                         ("St. Boniface", "West Kildonan", 9, 7, "point"))
        self.assertEqual(M.playoff_prose(":'''Portage''' defeated St. James ''4-games-to-none''"),
                         ("Portage", "St. James", 4, 0, "game"))

    def test_regional_results_stay_out_of_the_league_bracket(self):
        text = """==Playoffs==
'''''Turnbull Cup Championship'''''
:'''Brandon''' defeated Fort Frances ''10-points-to-2''
'''''Western [[Memorial Cup]] Semi-Final'''''
:'''Brandon''' defeated Port Arthur ''4-games-to-3''
==Awards==
"""
        self.assertEqual(list(M.season_playoffs(text, "Turnbull Cup Final")),
                         [("Turnbull Cup Final", "Brandon", "Fort Frances", 10, 2, "point", None, None)])

    def test_national_field_excludes_the_roll_of_league_champions(self):
        clubs = {
            "Portage Terriers": {"article": "Portage Terriers", "aliases": ""},
            "Winkler Flyers": {"article": "Winkler Flyers", "aliases": ""},
        }
        text = """==The playoffs==
===Round Robin===
{{#invoke:sports table|main|style=WL
| team1 = PT
| name_PT = [[Portage Terriers]]
}}
==Roll of league champions==
:'''[[MJHL]]''': [[Winkler Flyers]]
"""
        self.assertEqual(M.cup_entrants(text, clubs), {"Portage Terriers"})
