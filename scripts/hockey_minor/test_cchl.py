import unittest

import cchl


class CchlParseTests(unittest.TestCase):
    def test_combined_standings_in_two_division_bands(self):
        text = """== Final standings ==
{|
|-
| colspan="5" | '''Robinson Division'''
|-
! Team !! Centre !! W–L–OTL–SOL !! GF–GA !! Points
|-
| [[Cornwall Colts]] || Cornwall || 20–5–2–1 || 110–61 || '''43'''
|-
| colspan="5" | '''Yzerman Division'''
|-
! Team !! Centre !! W–L–OTL–SOL !! GF–GA !! Points
|-
| [[Pembroke Lumber Kings]] || Pembroke || 21–3–4–0 || 118–57 || '''46'''
|}
"""
        first, second = cchl.standings(text)
        self.assertEqual(first[2:4], ("Robinson Division", 1))
        self.assertEqual(first[4], dict(gp=28, w=20, l=5, otl=2, sol=1, gf=110, ga=61, pts=43))
        self.assertEqual(second[2:4], ("Yzerman Division", 1))

    def test_league_table_with_no_goals_columns(self):
        row, = cchl.standings("""== Regular season ==
{|
! {{color|white|Rank}} !! {{color|white|Team}} !! {{color|white|{{abbr|GP|Games played}}}} !! W !! L !! Points
|-
| 1 || [[Rockland Nationals]] || 55 || 52 || 3 || 104
|}
""")
        self.assertEqual(row[2:], ("Overall", 1, dict(gp=55, w=52, l=3, pts=104)))

    def test_club_playoff_scores_are_winner_first(self):
        results = "<small>Lost quarterfinals, 1–4 ([[Ottawa Jr. Senators|Ottawa]])</small>"
        self.assertEqual(list(cchl.club_series(results)), [
            (False, "quarterfinals", "Ottawa Jr. Senators", "Ottawa Jr. Senators", (4, 1)),
        ])

    def test_placing_first_in_division_does_not_win_the_league(self):
        self.assertEqual(cchl.ranks("1st of 6 in Robinson<br>2nd of 12 in CCHL"), {
            "Robinson Division": 1, "Overall": 2,
        })
        self.assertEqual(cchl.ranks("1st in division"), {})

    def test_historical_aliases_are_dated(self):
        eras = cchl.ranges()
        self.assertEqual(cchl.club_name(cchl.clubs_in(eras, 1972), "Ottawa M&W Rangers"), "Gloucester Rangers")
        self.assertIsNone(cchl.club_name(cchl.clubs_in(eras, 1978), "Rockland Nationals (1973–1977)"))
        self.assertEqual(cchl.club_name(cchl.clubs_in(eras, 1968), "Hull Beavers"), "Hull Castors")

    def test_unawarded_title_is_not_a_champion(self):
        self.assertEqual(list(cchl.league_finals("""== League championships ==
{|
! Year !! Champion !! Runner-up
|-
|2020 ||colspan=2|Season cancelled
|-
|2022 || '''Ottawa Jr. Senators''' || Hawkesbury Hawks
|}
""")), [(2021, "'''Ottawa Jr. Senators'''", "Hawkesbury Hawks")])


if __name__ == "__main__":
    unittest.main()
