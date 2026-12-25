/*
 * The German names of the positions, by league and code (lib/positions.ts reads them): the database's list has English, French and Japanese
 * columns only. Where German sport uses the English word, it is kept. Unreviewed (web/I18N_TODO.md).
 */
export const POSITIONS_DE: Readonly<Record<string, Readonly<Record<string, string>>>> = {
  nhl: {
    C: "Center", LW: "Linker Flügel", RW: "Rechter Flügel", F: "Stürmer", D: "Verteidiger", G: "Torwart",
  },
  nba: {
    PG: "Point Guard", SG: "Shooting Guard", SF: "Small Forward", PF: "Power Forward", C: "Center", G: "Guard", F: "Forward", "G-F": "Guard-Forward", "F-C": "Forward-Center",
  },
  mlb: {
    P: "Pitcher", C: "Catcher", "1B": "First Baseman", "2B": "Second Baseman", "3B": "Third Baseman", SS: "Shortstop", IF: "Infielder", LF: "Left Fielder", CF: "Center Fielder", RF: "Right Fielder", OF: "Outfielder", DH: "Designated Hitter", TWP: "Two-Way-Spieler",
  },
  nfl: {
    QB: "Quarterback", RB: "Running Back", FB: "Fullback", WR: "Wide Receiver", TE: "Tight End", OL: "Offensive Lineman", T: "Offensive Tackle", G: "Guard", C: "Center", DL: "Defensive Lineman", DE: "Defensive End", DT: "Defensive Tackle", NT: "Nose Tackle", LB: "Linebacker", DB: "Defensive Back", CB: "Cornerback", S: "Safety", K: "Kicker", P: "Punter", KR: "Kick Returner", PR: "Punt Returner", LN: "Lineman", LS: "Long Snapper",
  },
  cfl: {
    QB: "Quarterback", RB: "Running Back", FB: "Fullback", WR: "Wide Receiver", TE: "Tight End", OL: "Offensive Lineman", T: "Offensive Tackle", G: "Guard", C: "Center", DL: "Defensive Lineman", DE: "Defensive End", DT: "Defensive Tackle", NT: "Nose Tackle", LB: "Linebacker", DB: "Defensive Back", CB: "Cornerback", S: "Safety", K: "Kicker", P: "Punter", KR: "Kick Returner", PR: "Punt Returner", LN: "Lineman", LS: "Long Snapper", SB: "Slotback",
  },
  soccer: {
    GK: "Torwart", DF: "Abwehrspieler", CB: "Innenverteidiger", LB: "Linker Verteidiger", RB: "Rechter Verteidiger", MF: "Mittelfeldspieler", DM: "Defensiver Mittelfeldspieler", CM: "Zentraler Mittelfeldspieler", LM: "Linker Mittelfeldspieler", RM: "Rechter Mittelfeldspieler", AM: "Offensiver Mittelfeldspieler", FW: "Stürmer", CF: "Mittelstürmer", LF: "Linker Stürmer", RF: "Rechter Stürmer", LW: "Linksaußen", RW: "Rechtsaußen", SS: "Hängende Spitze",
  },
};
