import { parseChampionNote, type ParsedNote } from "./series.ts";

/**
 * One season of a league's champions table as plain data (no server code: the league page, the route that serves the older seasons and the table in the
 * browser agree on it). A blank field is left out. The table draws its cells from this (components/ChampionsTable.tsx): the page sends the newest seasons
 * and the rest come from the league's `rows/champions` address when "Show all" is pressed or the table is sorted another way.
 */
export interface ChampLine {
  /** The season's year (its label and address come from the league). */
  y: number;
  /** The champion's name, its franchise and its logo that season (a place in the table's list of logos: a club keeps one for decades, and its address is long). */
  team?: string;
  f?: number;
  lo?: number;
  /** The source of the champion (a code, drawn as a badge). */
  src?: string;
  /** The final as a plain note: one that does not read "Won the final 4 games to 3 against X" uses the reader’s translation where available. */
  note?: string;
  /** The final as links: the reader's sentence with {score} and {team} standing, the score, the address of its series page and the opponent (name, franchise, logo). */
  fin?: { t: string; s: string; h: string; o: string; of: number; ol?: number };
}

/** A league's champions, newest first, and the logos they point into. */
export interface ChampList { lines: ChampLine[]; logos: string[] }

/** How many of the newest seasons the league page itself carries. The rest are fetched when the reader asks for them (or sorts the table another way). */
export const CHAMP_HEAD = 12;

/** The address of the older seasons of a league's champions as JSON, and of the full list as a page of its own, from the league's code. */
export const champRestPath = (league: string): string => `/${league}/rows/champions`;
export const champPagePath = (league: string): string => `/${league}/champions`;

/** The text a final reads as: what the column sorts by and what a reader without the links sees. */
export const champNoteText = (c: ChampLine): string => (c.fin ? finalSentence(c.fin.t, c.fin.s, c.fin.o) : c.note ?? "");

const finalSentence = (t: string, score: string, team: string) => t.replace("{score}", score).replace("{team}", team);

/** What the builder needs to know about one champion season. */
export interface ChampSeason { year: number; champion: string | null; champion_franchise: number | null; champion_note: string | null; champion_source: string | null }
/** What the builder asks of the server: a club's logo that season, and a final found among the playoff games (null where the games do not hold it). */
export interface ChampLookup {
  /** The reader's sentence for a parsed note, with {score} and {team} standing, and the score (lib/roundNames.ts champWords). */
  plain?: (text: string) => string;
  words: (p: ParsedNote) => { t: string; s: string };
  logo: (franchise: number | null | undefined, year: number) => string | null | undefined;
  final: (year: number, champ: number, opponent: string) => { opp: number; href: string } | null;
}

/** The champions as plain data, in the order given (newest first), with the logo list their `lo` fields point into. */
export function buildChampLines(seasons: readonly ChampSeason[], look: ChampLookup): ChampList {
  const logos: string[] = [];
  const place = (logo: string | null | undefined): number | undefined => {
    if (!logo) return undefined;
    let i = logos.indexOf(logo);
    if (i < 0) i = logos.push(logo) - 1;
    return i;
  };
  const lines = seasons.map((x): ChampLine => {
    const l: ChampLine = { y: x.year };
    if (x.champion) l.team = x.champion;
    if (x.champion_franchise != null) {
      l.f = x.champion_franchise;
      const lo = place(look.logo(x.champion_franchise, x.year));
      if (lo != null) l.lo = lo;
    }
    if (x.champion_source) l.src = x.champion_source;
    const text = x.champion_note ?? "";
    const p = parseChampionNote(text);
    const found = p && x.champion_franchise != null ? look.final(x.year, x.champion_franchise, p.opp) : null;
    const words = p ? look.words(p) : null;
    if (p && words && found) {
      const ol = place(look.logo(found.opp, x.year));
      l.fin = { t: words.t, s: words.s, h: found.href, o: p.opp, of: found.opp, ...(ol != null ? { ol } : {}) };
    } else if (p && words) l.note = finalSentence(words.t, words.s, p.opp);
    else if (text) l.note = look.plain?.(text) ?? text;
    return l;
  });
  return { lines, logos };
}

/**
 * The first `head` lines and the logos they use. Logos are numbered in the order the lines meet them, so the lines of the head use the first of the list:
 * the page carries only those, the route that serves the rest carries them all.
 */
export function champHead(list: ChampList, head: number): ChampList {
  const lines = list.lines.slice(0, head);
  let used = 0;
  for (const l of lines) used = Math.max(used, (l.lo ?? -1) + 1, (l.fin?.ol ?? -1) + 1);
  return { lines, logos: list.logos.slice(0, used) };
}
