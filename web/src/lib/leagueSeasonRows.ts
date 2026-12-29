import { leagueInfo, seasonLabel } from "./leagues.ts";
import { leagueSat } from "./noSeason.ts";
import { seasonPath } from "./slug.ts";

/**
 * One season of a league as the league page's season chips, heat strip and bar chart need it, as short plain data: the three of them read this one list
 * (components/LeagueSeasonRows.tsx), so the page carries each season once. Blank fields are left out.
 */
export interface LeagueSeasonRow {
  /** The year. */
  y: number;
  /** Games held and games with a result. */
  g: number;
  f: number;
  /** The share of the season's games that have a result, against a typical season (to three places; 0.98 and over means the whole season). */
  s: number;
  /** The champion's name. */
  c?: string;
  /** The season has clubs (without games it is a season with no schedule yet, not one with awards only). */
  t?: 1;
  /** The league did not play that year. */
  n?: 1;
}

/** A share that counts as the whole season (the chip is drawn full). */
export const FULL_SHARE = 0.98;

/** The league's own seasons, oldest first. A season can run into the next year or have a break between games. */
export async function currentSeason(
  league: string, list: readonly { year: number; games: number; champion: string | null }[], today: string,
  around: (year: number) => Promise<{ date: string; before: string; next: string } | null>,
) {
  if (leagueInfo(league)?.closed) return;
  const year = Number(today.slice(0, 4));
  for (const season of [...list].reverse()) {
    if (season.year < year - 1) break;
    if (season.year > year || !season.games || season.champion) continue;
    const games = await around(season.year);
    if (!games) continue;
    const path = seasonPath(league, season.year);
    const phase = games.next === "r" || games.next === "p" ? games.next : "";
    // On a break the calendar still has this month, unless the next phase starts later.
    const month = (phase && phase !== games.before ? games.date : today).slice(0, 7);
    return { label: seasonLabel(league, season.year), path, schedule: `${path}?month=${month}&phase=${phase}#games` };
  }
}

/** The rows of a league's seasons, oldest first, from the summary rows with their share (lib/coverage.ts). */
export function leagueSeasonRows(list: readonly { year: number; games: number; finals: number; share: number; champion: string | null; teams: number }[]): LeagueSeasonRow[] {
  return list.map((x) => {
    let s = Math.round(x.share * 1000) / 1000;
    if (x.share < FULL_SHARE && s >= FULL_SHARE) s = 0.979;
    const r: LeagueSeasonRow = { y: x.year, g: x.games, f: x.finals, s };
    if (x.champion) r.c = x.champion;
    if (x.teams) r.t = 1;
    if (leagueSat(x)) r.n = 1;
    return r;
  });
}

/** The label of each season is the league's own way of writing a year ("2024-25" or "2024"). */
export const rowLabel = (league: string, r: LeagueSeasonRow): string => seasonLabel(league, r.y);

/** The seasons the bar chart draws: those with games, and the years the league sat out (drawn as a dashed box). */
export const leagueSeasonBars = (league: string, rows: readonly LeagueSeasonRow[]) =>
  rows.filter((r) => r.g > 0 || r.n).map((r) => ({ year: r.y, label: rowLabel(league, r), games: r.g, finals: r.f, champion: r.c ?? null, none: !!r.n }));
