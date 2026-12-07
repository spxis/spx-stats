import sys
from pathlib import Path
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sjhl


class SjhlTests(unittest.TestCase):
    clubs = [dict(name='Nipawin Hawks', article='Nipawin Hawks'),
             dict(name='Flin Flon Bombers', article='Flin Flon Bombers')]

    def test_alternating_division_table_and_missing_goals(self):
        wiki = '''== Regular season standings ==
{{alternating rows table|class=wikitable}}
|+ style="background:#fff"|{{colour|#FFFFFF|Nutrien Division}}
! Team !! {{abbr|GP|Games played}} !! W !! L !! OTL !! SOL !! Pts
|-
| xy-[[Nipawin Hawks]] || 58 || 30 || 24 || 3 || 1 || 64
{{end}}
== National championship ==
'''
        self.assertEqual(sjhl.table_standings(wiki, 2019, self.clubs), [
            ('Nipawin Hawks', 'Nutrien Division', 1,
             dict(gp=58, w=30, l=24, otl=3, sol=1, pts=64))])

    def test_first_place_in_division_does_not_imply_first_in_league(self):
        self.assertEqual(sjhl.finish('1st North<br/>5th of 12 SJHL'), {'North Division': 1, 'Overall': 5})
        self.assertEqual(sjhl.finish('1st in division'), {})

    def test_dual_heading_club_table(self):
        wiki = '''{|
! Season !! GP !! W !! L !! Final Ranking !! Playoffs
|-
! Division !! League
|-
! 1992–93
| 64 || 45 || 19 || 2nd North || 4th of 12 || Lost quarterfinal
|}'''
        self.assertEqual(list(sjhl.club_standings(wiki, {1992: 'Flin Flon Bombers'})), [
            (1992, 'Flin Flon Bombers', dict(gp=64, w=45, l=19),
             {'North Division': 2, 'Overall': 4}, 'Lost quarterfinal')])

    def test_cancelled_bracket_retains_tied_matchup(self):
        wiki = '''== Playoffs ==
{{8TeamBracket
| RD1=Quarterfinals
| RD1-team1=Nipawin
| RD1-score1=2
| RD1-team2=Flin Flon
| RD1-score2=2
}}
'''
        self.assertEqual(list(sjhl.bracket(wiki, 2019, self.clubs)), [
            ('Quarterfinals', 'Nipawin Hawks', 'Flin Flon Bombers', 2, 2)])

    def test_run_stops_at_interleague_cup_and_keeps_score(self):
        wiki = '''*1993 ''Won league, won regional cup''
:''' + "'''Flin Flon Bombers''' defeated [[Nipawin Hawks]] ''4-games-to-none''\n" + '''
:[[ANAVET Cup]]: Flin Flon Bombers defeated Nipawin Hawks 4–2
'''
        own = {1992: 'Flin Flon Bombers'}
        self.assertEqual(list(sjhl.club_list_series(wiki.replace('\n\n:', '\n:'), own, {1992: self.clubs})),
                         [(1992, ('Final', 'Flin Flon Bombers', 'Nipawin Hawks', 4, 0))])

    def test_year_prefixed_national_tournament_stops_club_playoff_run(self):
        wiki = "\n".join([
            "*2001 ''Won league''",
            ":Nipawin Hawks defeated [[Flin Flon Bombers]] ''4-games-to-1''",
            ":Second in [[2001 Royal Bank Cup]] round robin",
            ":Flin Flon Bombers defeated [[Nipawin Hawks]] ''4–0'' in semifinal",
        ])
        self.assertEqual(list(sjhl.club_list_series(wiki, {2000: 'Nipawin Hawks'}, {2000: self.clubs})),
                         [(2000, ('Final', 'Nipawin Hawks', 'Flin Flon Bombers', 4, 1))])

    def test_named_matchup_without_score_stays_unknown(self):
        actual = list(sjhl.club_cell_series('Won league finals against [[Nipawin Hawks]]', 'Flin Flon Bombers', 1992, self.clubs))
        self.assertEqual(actual, [('Final', 'Flin Flon Bombers', 'Nipawin Hawks', None, None)])

    def test_qualifying_series_keeps_published_wins(self):
        cell = 'Lost qualifying round against [[Flin Flon Bombers]] (3:0)'
        self.assertEqual(list(sjhl.club_cell_series(cell, 'Nipawin Hawks', 2012, self.clubs)), [
            ('Preliminary', 'Flin Flon Bombers', 'Nipawin Hawks', 3, 0)])

    def test_late_three_round_bracket_uses_quarters_semis_final(self):
        wiki = '''== Post-season ==
{{8TeamBracket
| RD3=
| RD3-team1=Flin Flon
| RD3-score1=4
| RD3-team2=Nipawin
| RD3-score2=1
}}
'''
        self.assertEqual(list(sjhl.bracket(wiki, 2025, self.clubs)), [
            ('Final', 'Flin Flon Bombers', 'Nipawin Hawks', 4, 1)])


if __name__ == '__main__':
    unittest.main()
