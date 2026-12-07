import unittest

import bchl as B


class BCHLTests(unittest.TestCase):
    def test_compact_record_and_group(self):
        text = """==Standings==
{| class="wikitable"
|-
| colspan="4" |'''Coastal Conference'''
|-
| colspan="4" |'''Mainland Division'''
|-
! Team !! Centre !! W–L–T-OTL !! Points
|-
| '''[[Surrey Eagles]]''' || Surrey || 35-13-3-5 || '''78'''
|}
"""
        row, = B.standings(text, 2012)
        self.assertEqual((row["division"], row["conference"], row["rank"]), ("Mainland Division", "Coastal Conference", 1))
        self.assertEqual(tuple(row[k] for k in ("gp", "w", "l", "t", "otl", "pts")), (56, 35, 13, 3, 5, 78))

    def test_alternating_rows_and_clinch_marks(self):
        text = """==Standings==
{{alternating rows table|class=wikitable sortable}}
|+ style="background:#FFFFFF; border-bottom:#FEB942 5px solid|Interior Conference
|-
! TEAM NAMES !! {{abbr|GP|Games played}} !! W !! L !! T/O/S !! {{abbr|[[Ice hockey|PTS]]|Points}}
|-
| align=left | xyz – [[Penticton Vees (junior A)|Penticton Vees]] || 54 || 43 || 8 || 3 || '''89'''
{{end}}
"""
        row, = B.standings(text, 2021)
        self.assertEqual((row["team"], row["conference"], row["pts"], row["otl"]), ("Penticton Vees", "Interior Conference", 89, 3))
        self.assertTrue(row["regular_champion"])
        self.assertNotIn("sol", row)

    def test_club_playoffs_use_games_in_team_order(self):
        cell = "<small>Won Div. Semifinals, 4–2 ([[Surrey Eagles|Eagles]])<br>Lost in Final, 2–4 ([[Vernon Vipers]])</small>"
        self.assertEqual(list(B.historical_series(cell)), [
            ("Div. Semifinals", "Eagles", "Surrey Eagles", 4, 2, True, False),
            ("in Final", "Vernon Vipers", "Vernon Vipers", 2, 4, False, False),
        ])
        self.assertEqual(list(B.historical_series("Won round robin, 5–2 ([[Surrey Eagles]])")), [])

    def test_national_single_game_and_series(self):
        text = """{| class="wikitable"
|-
! Year !! Eastern Finalist !! Western Finalist !! Scores (best-of-7) !! Primary location
|-
| [[1983 Centennial Cup|1983]] || '''[[North York Rangers (1967–1984)|North York Rangers]]''' || [[Abbotsford Flyers]] || 4–0 (4–2, 3–2, 3–1, 3–0) || North York
|-
! Year !! Champion !! Runner-up !! Score !! Location
|-
| [[1986 Centennial Cup|1986]] || '''[[Penticton Vees (junior A)|Penticton Knights]]''' || [[Cole Harbour Colts]] || 7–4 || Cole Harbour
|}
"""
        self.assertEqual([(r[0], r[1], *r[-2:]) for r in B.national_finals(text)], [
            (1982, "North York Rangers", 4, 0), (1985, "Penticton Knights", 1, 0),
        ])

    def test_national_qualification_is_distinct_from_league_winner(self):
        text = """==The Playoffs==
===Round Robin===
{{#invoke:Sports table|main|team1=PEN|name_PEN=[[Penticton Vees (junior A)|Penticton Vees]]}}
==Roll of League Champions==
*'''[[Vernon Vipers]]'''
"""
        self.assertEqual(list(B.national_entrants(text)), [("Penticton Vees", "Penticton Vees (junior A)")])


if __name__ == "__main__":
    unittest.main()
