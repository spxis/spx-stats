import type { MetadataRoute } from "next";
import { getCityData } from "@/lib/cityData";
import { getLeagueCounts } from "@/lib/countryData";
import { trophiesPath, trophyPath } from "@/lib/awardTrophy";
import { getSummary, getTeamIndex, getTeamSeasonIndex } from "@/lib/data";
import { ALL_LEAGUES, isLeague, SITE_URL } from "@/lib/leagues";
import { unreleased } from "@/lib/moreHockey";
import { getAllStar } from "@/lib/allStar";
import { allStarPath, decadeOf, decadePath } from "@/lib/allStarView";
import { getPaths } from "@/lib/teamSlugs";
import { getTrophyList } from "@/lib/trophyData";
import { getVenueSlugs } from "@/lib/venueData";
import { leadersPath } from "@/lib/leaderStats";
import { scoresPath } from "@/lib/scores";
import { withGaps } from "@/lib/coverage";
import { seasonPath } from "@/lib/slug";
import { getMatchPairs, getSoccerTeams, getTournaments } from "@/lib/soccer";
import { h2hPath, pairKey } from "@/lib/soccerH2H";
import { soccerTeamPath, tournamentPath } from "@/lib/soccerPath";
import { getMlsClubs, getMlsSeasons } from "@/lib/mls";
import { MLS_PATH, mlsClubPath, mlsSeasonPath } from "@/lib/mlsPath";

export const revalidate = 86400;

const url = (path: string) => `${SITE_URL}${path}`;

// The sitemap is built at deploy time, so a failed read of the archive leaves that part out instead of failing the build.
export default async function sitemap(): Promise<MetadataRoute.Sitemap> {
  const [summary, teams, teamSeasons, paths, cityData, venues, soccer, soccerTeams, countryData, mlsSeasons, mlsClubs, matchPairs, trophyList, allStar] = await Promise.allSettled([getSummary(), getTeamIndex(), getTeamSeasonIndex(), getPaths(), getCityData(), getVenueSlugs(), getTournaments(), getSoccerTeams(), getLeagueCounts(), getMlsSeasons(), getMlsClubs(), getMatchPairs(), getTrophyList(), getSummary().then(({ seasons }) => Promise.all(ALL_LEAGUES.filter((l) => !unreleased(l.code, seasons)).map(async (l) => ({ league: l.code, events: (await getAllStar(l.code)).events }))))]);
  const all = summary.status === "fulfilled" ? summary.value.seasons : [];
  // A league with no released data is left out, and so is a competition the archive holds that has no pages of its own (the Memorial Cup).
  const leagues = ALL_LEAGUES.filter((l) => !unreleased(l.code, all));
  const seasons = all.filter((s) => isLeague(s.league) && !unreleased(s.league, all));
  const lastModified = summary.status === "fulfilled" ? new Date(summary.value.totals.refreshed_at) : new Date();
  const held = new Set(seasons.filter((s) => s.games > 0).map((s) => `${s.league}|${s.year}`));
  const teamUrls = teams.status === "fulfilled" && paths.status === "fulfilled" ? teams.value.filter((t) => isLeague(t.league)).map((t) => ({ url: url(paths.value.team(t.league, t.franchise_id)), lastModified })) : [];
  // A team's season page exists wherever the season holds games and the team has a record.
  const teamSeasonUrls =
    teamSeasons.status === "fulfilled" && paths.status === "fulfilled"
      ? teamSeasons.value.filter((t) => t.w != null && held.has(`${t.league}|${t.year}`)).map((t) => ({ url: url(paths.value.teamSeason(t.league, t.franchise_id, t.year)), lastModified }))
      : [];
  // A city page exists for each city with a club season in it.
  const cityUrls = cityData.status === "fulfilled" ? [...new Set(cityData.value.stays.map((s) => s.city))].sort().map((c) => ({ url: url(`/city/${c}`), lastModified })) : [];
  // A venue page exists for each home venue of the /venues list.
  const venueUrls = venues.status === "fulfilled" ? [...venues.value].sort().map((s) => ({ url: url(`/venue/${s}`), lastModified })) : [];
  // World Cup pages exist once the archive holds a tournament; a failed read leaves them out.
  // A head-to-head page exists for each pair of national teams that have met in a World Cup, men's or women's (lib/soccerH2H.ts).
  const slugById = soccerTeams.status === "fulfilled" ? new Map(soccerTeams.value.map((t) => [t.team_id, t.slug])) : new Map<string, string>();
  const h2hUrls = matchPairs.status === "fulfilled"
    ? [...new Set(matchPairs.value.map((m) => pairKey(m.home_team_id, m.away_team_id)))].flatMap((k) => {
        const [x, y] = k.split("|").map((id) => slugById.get(id));
        return x && y ? [{ url: url(h2hPath(x, y)), lastModified }] : [];
      })
    : [];
  const soccerUrls = [
    ...(soccer.status === "fulfilled" && soccer.value.length ? ["/soccer", "/worldcup", "/worldcup/teams", ...soccer.value.map((t) => tournamentPath(t.year))].map((p) => ({ url: url(p), lastModified })) : []),
    ...(soccerTeams.status === "fulfilled" ? soccerTeams.value.filter((t) => t.tournaments > 0).map((t) => ({ url: url(soccerTeamPath(t.slug)), lastModified })) : []),
    ...h2hUrls,
  ];
  // A trophy page exists for each award the archive holds, and a league's trophies page for each league that has one (lib/awardTrophy.ts).
  const awards = trophyList.status === "fulfilled" ? trophyList.value.filter((t) => isLeague(t.league)) : [];
  const trophyUrls = awards.length
    ? [trophiesPath(), ...[...new Set(awards.map((t) => t.league))].map((l) => trophiesPath(l)), ...awards.map((t) => trophyPath(t.code))].map((p) => ({ url: url(p), lastModified }))
    : [];
  // MLS pages exist once the archive holds a season.
  const mlsUrls = mlsSeasons.status === "fulfilled" && mlsSeasons.value.length
    ? [MLS_PATH, ...mlsSeasons.value.map((x) => mlsSeasonPath(x.year)), ...(mlsClubs.status === "fulfilled" ? mlsClubs.value.map((c) => mlsClubPath(c.slug)) : [])].map((p) => ({ url: url(p), lastModified }))
    : [];
  // A country page exists for each country with a player on record (migration 068's views; none while they are missing).
  const countryUrls = countryData.status === "fulfilled" && countryData.value ? [...new Set(countryData.value.map((r) => r.country).filter((c) => c !== "ZZ"))].sort().map((c) => ({ url: url(`/country/${c}`), lastModified })) : [];
  const worldUrls = countryData.status === "fulfilled" && countryData.value ? [...new Set(countryData.value.map((r) => r.league))].map((l) => ({ url: url(`/${l}/world`), lastModified })) : [];
  // An All-Star Game list for each league that has one, and a page for each year it was played (the data release brings them; none while the views are missing).
  const allStarUrls = allStar.status === "fulfilled"
    ? allStar.value.filter((x) => x.events.length).flatMap((x) => [allStarPath(x.league), ...[...new Set(x.events.map((e) => decadeOf(e.year)))].map((d) => decadePath(x.league, d)), ...[...new Set(x.events.map((e) => e.year))].map((y) => allStarPath(x.league, y))]).map((p) => ({ url: url(p), lastModified }))
    : [];
  return [
    { url: url("/"), lastModified },
    { url: url("/more-hockey"), lastModified },
    { url: url("/football"), lastModified },
    ...leagues.map((l) => ({ url: url(`/${l.code}`), lastModified })),
    ...leagues.map((l) => ({ url: url(`/${l.code}/alignment`), lastModified })),
    ...leagues.map((l) => ({ url: url(`/${l.code}/all-time`), lastModified })),
    ...leagues.map((l) => ({ url: url(scoresPath(l.code)), lastModified })),
    ...withGaps(seasons).map((s) => ({ url: url(seasonPath(s.league, s.year)), lastModified })),
    ...seasons.filter((s) => s.games > 0).map((s) => ({ url: url(leadersPath(s.league, s.year)), lastModified })),
    ...teamUrls,
    ...teamSeasonUrls,
    ...cityUrls,
    ...venueUrls,
    ...soccerUrls,
    ...mlsUrls,
    ...trophyUrls,
    ...allStarUrls,
    ...countryUrls,
    ...worldUrls,
    ...["/about", "/teams", "/teams/lineage", "/teams/coaches", "/cities", "/venues", "/countries", "/countries/versus", "/countries/firsts", "/players", "/terms", "/privacy","/sources", "/quality", "/logos", "/help-wikipedia", "/releases", "/releases/older"].map((p) => ({ url: url(p), lastModified })),
  ];
}
