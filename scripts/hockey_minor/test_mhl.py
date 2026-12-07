import unittest

import mhl


class MaritimeTests(unittest.TestCase):
    def test_final_table_marks_winner_in_either_column(self):
        text = """== League champions ==
{|
|-
|colspan="4"|Kent Cup Champions
|-
|2007 || [[Summerside]] || '''[[Truro]]''' || 2–4
|-
|2008 || '''[[Yarmouth]]''' || [[Woodstock]] || 4–2
|-
|2020 || colspan=3 | ''Cancelled due to COVID-19''
|}
== Next ==
"""
        self.assertEqual(mhl.league_finals(text), {
            2006: ("Kent Cup", "Truro", "Summerside", 4, 2),
            2007: ("Kent Cup", "Yarmouth", "Woodstock", 4, 2),
            2019: ("Kent Cup", "", "", None, None),
        })

    def test_division_heading_is_a_data_cell_and_clinch_prefix_is_accepted(self):
        text = """== Regular season standings ==
{|
|-
| style="width: 12em" | '''Eastlink North Division'''
! GP !! W !! L !! OTL !! SL !! Pts. !! Pct.
|-
| xyz-[[Summerside Western Capitals]] || 52 || 40 || 9 || 2 || 1 || 83 || .7981
|}
"""
        rows, bad = mhl.regular_tables(text)
        self.assertFalse(bad)
        self.assertEqual([(row["division"], row["pts"], row["sol"], row["pct"]) for row in rows],
                         [("Eastlink North Division", 83, 1, ".7981")])
        clubs = mhl.clubs_by_year(mhl.club_eras(), 2021)
        self.assertEqual(mhl.team(clubs, rows[0]["team"], rows[0]["link"]), "Summerside Western Capitals")

    def test_national_bracket_and_club_loss_orientation(self):
        text = """== National championship ==
{{8TeamBracket|RD1-team1=Truro|RD1-team2=Edmundston|RD1-score1=3|RD1-score2=1}}
"""
        self.assertEqual(list(mhl.season_series(text, 2025)), [])
        self.assertEqual(list(mhl.history_series("Lost Div. Finals 2-0 ([[Fredericton Red Wings]])", False)),
                         [((5, "Semifinal"), 0, 2, "Fredericton Red Wings", "Fredericton Red Wings")])
