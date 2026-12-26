/*
 * The words for a playoff series and a champion's final: rounds and scores, in the reader's language. Server code, apart from lib/series.ts so that a Client
 * Component which only needs that module's arithmetic is not sent every round's name.
 */
import type { Speaker } from "./i18n/i18n.ts";
import type { PhraseKey } from "./i18n/phrases.constants.ts";
import { ECHL_KELLY_SINCE, LG, SUPER_BOWL_SINCE, playoffCup, type LeagueCode } from "./leagues.ts";
import type { RoundKey } from "./playoffFormat.ts";
import { planRounds, roman, type ParsedNote, type Series } from "./series.ts";

/** What a league calls its last round. */
export function finalName(lg: string, year: number, say: Speaker["say"]): string {
  switch (lg) {
    case "nhl": return say("rnd.nhl");
    case "pwhl": return say("rnd.pwhl");
    case "nba": return say("rnd.nba");
    case "wnba": return say("rnd.wnba");
    case "nwsl": return say("rnd.nwsl");
    case "mlb": return say("rnd.mlb");
    case "nfl": return year >= SUPER_BOWL_SINCE ? say("rnd.nfl", { numeral: roman(year - 1965) }) : say("rnd.nflOld");
    case "afl": return say("rnd.afl");
    case "aafc": return say("rnd.aafc");
    case "nha": return say("rnd.nha");
    case "pcha": return say("rnd.pcha");
    case "wchl": return say("rnd.wchl");
    case "wha": return say("rnd.wha");
    case "ahl": return say("rnd.ahl");
    case "echl": return year < ECHL_KELLY_SINCE ? say("rnd.echlOld") : say("rnd.echl");
    case "cfl": return say("rnd.cfl");
    default: {
      const cup = playoffCup(lg, year);
      if (!cup) return say("rnd.other");
      return cup.endsWith("Championship") ? cup : say("rnd.cup", { cup });
    }
  }
}

/** Names of the rounds by position from the end: the final, semifinals, quarterfinals, then Round 1, 2... */
export function roundName(lg: string, year: number, round: number, rounds: number, say: Speaker["say"]): string {
  const fromEnd = rounds - round;
  if (fromEnd === 0) return finalName(lg, year, say);
  if (fromEnd === 1) return say("rnd.semis");
  if (fromEnd === 2) return say("rnd.quarters");
  return say("rnd.n", { n: round });
}

/** Every series with its round (0 for a round robin), the names of the rounds 1..n, and the number of the final (0 when there is none yet). */
export function describeRounds(lg: string, year: number, list: readonly Series[], say: Speaker["say"]): { round: number[]; names: string[]; final: number; keys: RoundKey[] | null } {
  const { round, keys, final, single } = planRounds(lg, year, list);
  const count = Math.max(0, ...round);
  const names = Array.from({ length: count }, (_, i) => {
    const key = keys?.[i];
    if (key) return key === "final" ? finalName(lg, year, say) : say(ROUND_WORD[key]);
    return single ? roundName(lg, year, i + 1, count, say) : say("rnd.n", { n: i + 1 });
  });
  return { round, names, final, keys };
}

/** The phrase that names each round of the format table. */
const ROUND_WORD: Record<Exclude<RoundKey, "final">, PhraseKey> = {
  first: "rnd.first", second: "rnd.second", prelim: "rnd.prelim", qual: "rnd.qual", quarters: "rnd.quarters", semis: "rnd.semis",
  divSemis: "rnd.divSemis", divFinals: "rnd.divFinals", confQuarters: "rnd.confQuarters", confSemis: "rnd.confSemis",
  confFinal: "rnd.confFinal", confFinals: "rnd.confFinals", scSemis: "rnd.scSemis", tiebreak: "rnd.tiebreak", wcGame: "rnd.wcGame",
  wcSeries: "rnd.wcSeries", ds: "rnd.ds", lcs: "rnd.lcs", wildcard: "rnd.wildcard", divisional: "rnd.divisional",
  confChamp: "rnd.confChamp", cflSemi: "rnd.cflSemi", cflFinal: "rnd.cflFinal",
};

/** A round's name with the year it was played: "2023 Stanley Cup Final", "Super Bowl LIII (2019)", "2023 NHL Semifinals". */
export function datedRound(lg: string, year: number, played: number, name: string, isFinal: boolean, say: Speaker["say"]): string {
  if (isFinal && lg === "nfl" && year >= SUPER_BOWL_SINCE) return say("rnd.nflDated", { numeral: roman(year - 1965), year: played });
  return isFinal ? say("rnd.dated", { year: played, name }) : say("rnd.datedLeague", { year: played, league: LG[lg as LeagueCode] ?? lg.toUpperCase(), name });
}

/** A short label for a series: "4 games to 3", or the single game's score. */
export function scoreWords(s: Series, say: Speaker["say"]): string {
  const [a, b] = s.sides;
  if (s.basis === "goals") return say("series.score.onTotal", { a: a.scored, b: b.scored });
  if (s.games.length === 1 && s.games[0].score[0] != null) return `${s.games[0].score[0]}–${s.games[0].score[1]}`;
  return say("series.score.gamesTo", { a: a.wins, b: b.wins });
}

/**
 * A parsed champion's note in the reader's language: the sentence with {score} and {team} standing, and the score. English keeps the note's own
 * score; the other languages write a count of games their way.
 */
export function champWords(p: ParsedNote, { locale, say }: Pick<Speaker, "locale" | "say">): { t: string; s: string } {
  const kind = /title game/i.test(p.lead) ? "title" : /championship/i.test(p.lead) ? "championship" : "final";
  const games = locale === "en" ? null : /^(\d+) games? to (\d+)$/i.exec(p.score);
  return { t: say(`champs.won.${kind}`), s: games ? say("series.score.gamesTo", { a: Number(games[1]), b: Number(games[2]) }) : p.score.replace(/\s*-\s*/, "–") };
}
