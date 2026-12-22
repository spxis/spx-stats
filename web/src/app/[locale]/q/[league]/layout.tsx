import { notFound } from "next/navigation";
import { NcaafCredit } from "@/components/NcaafCredit";
import { SportMark } from "@/components/SportMark";
import { TeamData } from "@/components/TeamData";
import { getSummary } from "@/lib/data";
import { isMoreHockey, RELATED_LEAGUES, type LeagueCode } from "@/lib/leagues";
import { unreleased } from "@/lib/moreHockey";

/**
 * Every page of a league carries its mark (the header swoosh's centre takes the league's colour, components/SportMark.tsx) and the team addresses and logo fits of
 * that league and its relatives, a rival league's clubs being today's franchises (components/TeamData.tsx); a page that draws other leagues' teams too wraps itself with those.
 */
export default async function LeagueLayout({ children, params }: { children: React.ReactNode; params: Promise<{ league: string }> }) {
  const { league } = await params;
  // (a failed read is left to the page, which says it could not load)
  if (isMoreHockey(league)) {
    const summary = await getSummary().catch(() => null);
    if (summary && unreleased(league, summary.seasons)) notFound();
  }
  return <SportMark sport={league}><TeamData leagues={[league, ...(RELATED_LEAGUES[league as LeagueCode] ?? [])]}>{children}</TeamData>{league === "ncaaf" ? <NcaafCredit /> : null}</SportMark>;
}
