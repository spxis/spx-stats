import type { Metadata } from "next";
import Link from "@/components/Link";
import { notFound } from "next/navigation";
import { AccentStyle } from "@/components/AccentStyle";
import { TrophyBoards, TrophyCards } from "@/components/TrophyBlocks";
import { trophiesPath } from "@/lib/awardTrophy";
import { currentSpeaker } from "@/lib/i18n/currentLocale";
import { leagueLabel } from "@/lib/leagueFamilies";
import { isLeague, leagueInfo } from "@/lib/leagues";
import { guard, guardMeta } from "@/lib/loadGuard";
import { pageMeta } from "@/lib/meta";
import { getLeagueTrophyRows, getTrophyList, trophyLeagueTitle } from "@/lib/trophyData";

export const revalidate = 86400;

// Nothing is drawn at build time: each address is drawn on its first visit, then kept and revalidated like the rest.
export const generateStaticParams = () => [];

type Props = PageProps<"/[locale]/s/[league]/trophies">;

/** Every trophy of one league as cards, and who won the most in it: the league's side of the site-wide /trophies. */
export const generateMetadata = guardMeta(async ({ params }: Props): Promise<Metadata> => {
  const { league } = await params;
  const info = isLeague(league) ? leagueInfo(league) : null;
  if (!info) return {};
  const { say, plural, locale } = await currentSpeaker();
  const [list, rows] = await Promise.all([getTrophyList(), getLeagueTrophyRows(league)]);
  const counts = { trophies: plural("count.trophies", list.filter((t) => t.league === league).length), winners: plural("count.winners", rows.length) };
  return pageMeta({
    title: trophyLeagueTitle(league, say),
    description: league === "ncaaf" ? say("trophies.collegeMetaDesc", counts) : say("trophies.leagueMetaDesc", { league: leagueLabel(league, say), ...counts }),
    path: trophiesPath(league), locale,
  });
});

export default guard(async function LeagueTrophiesPage({ params }: Props) {
  const { league: lg } = await params;
  if (!isLeague(lg)) notFound();
  const info = leagueInfo(lg)!;
  const { say, plural, locale } = await currentSpeaker();
  const label = leagueLabel(lg, say);
  const name = locale === "en" ? info.name : label;
  const [list, rows] = await Promise.all([getTrophyList(), getLeagueTrophyRows(lg)]);
  const mine = list.filter((t) => t.league === lg);
  if (!mine.length) notFound();
  const counts = { trophies: plural("count.trophies", mine.length), winners: plural("count.winners", rows.length) };
  return (
    <>
      <AccentStyle league={lg} />
      <section className="head fade">
        <span className="eyebrow"><Link href={`/${lg}`}>{label}</Link></span>
        <h1>{trophyLeagueTitle(lg, say)}</h1>
        <p className="lede">{lg === "ncaaf" ? say("trophies.collegeLede", counts) : say("trophies.leagueLede", { league: name, ...counts })}</p>
        <p className="note"><Link href={`/${lg}`}>{say("team.backToTeam", { name })}</Link> · <Link href={trophiesPath()}>{say("trophies.allLink")}</Link></p>
      </section>
      <section className="section">
        <TrophyCards infos={mine} rows={rows} />
      </section>
      <TrophyBoards rows={rows} />
    </>
  );
});
