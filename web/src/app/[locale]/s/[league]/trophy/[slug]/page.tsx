import type { Metadata } from "next";
import Link from "@/components/Link";
import { notFound } from "next/navigation";
import { AccentStyle } from "@/components/AccentStyle";
import { TrophyBoards, orderTrophies } from "@/components/TrophyBlocks";
import { TrophyWinners } from "@/components/TrophyWinners";
import { factsOf, trophiesPath, trophyHead, trophyLines, trophyPath, TROPHY_HEAD } from "@/lib/awardTrophy";
import { logoFor } from "@/lib/brand";
import { trophyArt, trophyBigSvg } from "@/lib/cups";
import { getBrands } from "@/lib/data";
import { archiveNote, trophyNote } from "@/lib/archiveNotes";
import { currentSpeaker } from "@/lib/i18n/currentLocale";
import { leagueLabel } from "@/lib/leagueFamilies";
import { seasonLabel } from "@/lib/leagues";
import { guard, guardMeta } from "@/lib/loadGuard";
import { pageMeta } from "@/lib/meta";
import { getPlayerPaths } from "@/lib/playerLinks";
import { seasonPath } from "@/lib/slug";
import { getTrophy, trophyLeagueTitle } from "@/lib/trophyData";
import "@/components/trophies.css";

export const revalidate = 86400;

// Nothing is drawn at build time: each address is drawn on its first visit, then kept and revalidated like the rest.
export const generateStaticParams = () => [];

type Props = PageProps<"/[locale]/s/[league]/trophy/[slug]">;

/** One trophy: its drawing, what it honours, when it was first given, who won it each season (a person or a team, linked), who won it most and its longest runs. */
export const generateMetadata = guardMeta(async ({ params }: Props): Promise<Metadata> => {
  const { league, slug } = await params;
  const got = await getTrophy(league, slug);
  if (!got) return {};
  const sp = await currentSpeaker();
  const { say, plural, locale } = sp;
  const label = leagueLabel(got.info.league, say);
  const facts = factsOf(got.rows);
  const first = facts.first != null ? say("trophies.firstAwarded", { season: seasonLabel(got.info.league, facts.first) }) : "";
  return pageMeta({
    title: `${got.info.name} · ${label}`,
    description: [got.info.description && archiveNote(sp, got.info.description), first, plural("count.winners", facts.given)].filter(Boolean).join(" "),
    path: trophyPath(got.info.code), locale,
  });
});

export default guard(async function TrophyPage({ params }: Props) {
  const { league, slug } = await params;
  const got = await getTrophy(league, slug);
  if (!got) notFound();
  const { info, rows, list } = got;
  const lg = info.league;
  const sp = await currentSpeaker();
  const { say, plural } = sp;
  const label = leagueLabel(lg, say);
  const [brands, player] = await Promise.all([getBrands(), getPlayerPaths()]);
  const art = trophyArt(info.code, info.kind);
  const facts = factsOf(rows);
  const all = trophyLines(rows, { note: (text) => trophyNote(sp, text), player: (id, name) => player(id, name, lg), logo: (f, y) => logoFor(brands, f, y) });
  const head = trophyHead(all, TROPHY_HEAD);
  const team = info.kind !== "person_award";
  const others = orderTrophies(list.filter((t) => t.league === lg && t.code !== info.code));
  const holder = rows.length ? rows.filter((r) => r.year === facts.last) : [];
  return (
    <>
      <AccentStyle league={lg as Parameters<typeof AccentStyle>[0]["league"]} />
      <section className="head fade">
        <span className="eyebrow"><Link href={`/${lg}`}>{label}</Link> · <Link href={trophiesPath(lg)}>{trophyLeagueTitle(lg, say)}</Link></span>
        <h1>{info.name}</h1>
        {info.description ? <p className="lede">{archiveNote(sp, info.description)}</p> : null}
        <div className="trophyhero">
          <figure className="bigtrophy" role="img" aria-label={info.name} dangerouslySetInnerHTML={{ __html: trophyBigSvg(art, info.name) }} />
          <dl className="trophyfacts" aria-label={say("trophies.facts")}>
            <div><dt>{say("trophies.factKind")}</dt><dd>{say(`trophies.kind.${info.kind}` as "trophies.kind.person_award")}</dd></div>
            {facts.first != null ? <div><dt>{say("trophies.factFirst")}</dt><dd><Link href={seasonPath(lg, facts.first)} prefetch={false}>{seasonLabel(lg, facts.first)}</Link></dd></div> : null}
            {facts.last != null ? <div><dt>{say("trophies.factLast")}</dt><dd>{seasonLabel(lg, facts.last)}{holder.length === 1 && holder[0].winner ? <span className="note"> · {holder[0].winner}</span> : null}</dd></div> : null}
            {facts.given ? <div><dt>{say("trophies.factGiven")}</dt><dd>{plural("count.winners", facts.given)}</dd></div> : null}
          </dl>
        </div>
        {art.named ? null : <p className="note">{say("trophies.standIn")}</p>}
      </section>
      <section className="section" aria-labelledby="tw-title">
        <h2 id="tw-title">{say("trophies.winnersTitle")}</h2>
        {all.lines.length ? (
          <>
            <p className="note">{say("trophies.winnersNote", { winners: plural("count.winners", all.lines.length) })}</p>
            <div className="tablebox">
              <TrophyWinners lg={lg} code={info.code} team={team} hasTeam={all.lines.some((l) => l.t)} hasNote={all.lines.some((l) => l.n)} head={head.lines} logos={head.logos} total={all.lines.length} />
            </div>
          </>
        ) : <p className="note">{say("trophies.noWinners")}</p>}
      </section>
      <TrophyBoards rows={rows} trophy={info} />
      {others.length ? (
        <section className="section" aria-labelledby="tw-others">
          <h2 id="tw-others">{say("trophies.otherOf", { league: label })}</h2>
          <ul className="trophychips">
            {others.map((t) => <li key={t.code}><Link href={trophyPath(t.code)} prefetch={false}>{t.name}</Link></li>)}
          </ul>
          <p className="note"><Link href={trophiesPath(lg)}>{say("trophies.back", { league: label })}</Link></p>
        </section>
      ) : null}
    </>
  );
});
