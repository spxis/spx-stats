import unittest

import ojhl


class OjhlParseTests(unittest.TestCase):
    def test_compact_standings_keep_groups_and_shootout_losses(self):
        rows = ojhl.standings("""== Standings ==
{| class="wikitable"
|-
! colspan="4" | North-West Conference
|-
| colspan="4" | '''North Division'''
|-
! Team !! Centre !! W–L–OTL–SOL !! Points
|-
| xyz-[[Newmarket Hurricanes]] || [[Newmarket, Ontario]] || 40-7-0-3 || 83
|}
""")
        self.assertEqual(len(rows), 1)
        row = rows[0]
        self.assertEqual((row["team"], row["gp"], row["w"], row["otl"], row["sol"]),
                         ("Newmarket Hurricanes", 50, 40, 0, 3))
        self.assertEqual((row["conference"], row["division"], row["rank"]),
                         ("North-West Conference", "North Division", 1))
        self.assertTrue(row["overall_winner"])

    def test_conference_standings_without_goals(self):
        rows = ojhl.standings("""== Regular season ==
=== East Conference ===
{| class="wikitable"
|-
! Rank !! Team !! GP !! W !! L !! T !! OTL !! PTS
|-
| 1 || [[Trenton Golden Hawks]] || 56 || 47 || 6 || 2 || 1 || 97
|}
""")
        self.assertEqual((rows[0]["conference"], rows[0]["division"], rows[0]["pts"]),
                         ("East Conference", "Overall", 97))
        self.assertNotIn("gf", rows[0])

    def test_league_playoff_ends_before_provincial_playdown(self):
        series, bad = ojhl.playoff_results("""==1992–93 CJAHL Playoffs==
'''''Final'''''
:'''[[Barrie Colts]]''' defeated [[Brampton Capitals]] ''4-games-to-none''
==OHA Sutherland Cup Junior B Championship==
'''''Final'''''
:'''[[Barrie Colts]]''' defeated [[Kitchener Dutchmen]] ''4-games-to-none''
""")
        self.assertEqual(bad, [])
        self.assertEqual(series, [("Final", "Barrie Colts", "Barrie Colts",
                                   "Brampton Capitals", "Brampton Capitals", 4, 0, "games won")])

    def test_split_leagues_use_distinct_finals(self):
        self.assertEqual(ojhl.round_label("League Final", "ojhlcchl", 2009), "CCHL Championship Final")
        self.assertEqual(ojhl.round_label("Final", "ojhl", 2009), "OJAHL Championship Final")
        self.assertEqual(ojhl.round_label("Buckland Cup", "ojhl", 2012), "Frank L. Buckland Trophy Final")

    def test_club_history_matches_playoff_format(self):
        values = list(ojhl.history_series(
            "Won Conf. Quarters 4–0 ([[Lindsay Muskies|Muskies]])<br>"
            "Lost Conf. Semifinals 4–2 ([[Newmarket Hurricanes (2025)|Hurricanes]])",
            "Trenton Golden Hawks",
        ))
        self.assertEqual(values[0], ("Conference Quarterfinals", "Trenton Golden Hawks", None,
                                     None, "Lindsay Muskies", 4, 0, "games won"))
        self.assertEqual(values[1][1:7], (None, "Newmarket Hurricanes (2025)", "Trenton Golden Hawks", None, 4, 2))

    def test_club_history_matches_scores_after_opponent(self):
        values = list(ojhl.history_series(
            "Won first round against [[North York Rangers|North York]] (4:0)", "Toronto Jr. Canadiens",
        ))
        self.assertEqual(values, [("first round", "Toronto Jr. Canadiens", None,
                                   None, "North York Rangers", 4, 0, "games won")])


if __name__ == "__main__":
    unittest.main()
