import type { Metadata } from "next";
import Link from "@/components/Link";
import { notFound, permanentRedirect } from "next/navigation";
import { cache } from "react";
import { AccentStyle } from "@/components/AccentStyle";
import { GameSurface, type DrawnGame } from "@/components/GameSurface";
import { SeriesCard } from "@/components/SeasonPlayoffs";
import { SeriesCharts, type ChartWords } from "@/components/SeriesCharts";
import { SeriesStyle } from "@/components/SeriesStyle";
import { Showdown, type ShowdownSide } from "@/components/Showdown";
import { SortTable } from "@/components/SortTable";
import { TeamLabel } from "@/components/TeamLabel";
import { TeamLogo } from "@/components/TeamLogo";
import { BadgeCup } from "@/components/TrophyMark";
import { Badge } from "@/components/ui";
import type { GameRow, StandingRow } from "@/lib/api/types";
import { brandFor, logoFor } from "@/lib/brand";
import { titleHolders } from "@/lib/champions";
import { getAbbrs, getBrands, getSummary } from "@/lib/data";
import { abbrFor } from "@/lib/abbr";
import { atUtc, fmt3 } from "@/lib/format";
import { gamePath } from "@/lib/gamePath";
import { pairPath, pairSeasonPath } from "@/lib/h2h";
import { currentSpeaker } from "@/lib/i18n/currentLocale";
import type { Speaker } from "@/lib/i18n/i18n";
import { isLeague, LG, seasonLabel } from "@/lib/leagues";
import { pageMeta } from "@/lib/meta";
import { recordText } from "@/lib/record";
import { datePath, deriveSeries, nickname, playedYear, rankIn, roundPath, roundTitle as nameOfRound, scoreText, seriesPath, type Series } from "@/lib/series";
import { datedRound, describeRounds, scoreWords } from "@/lib/roundNames";
import { seriesLooks } from "@/lib/seriesLooks";
import { inOrder, placeOf, seriesOrder } from "@/lib/sides";
import { loadPastMeetings, type PastMeeting } from "@/lib/playoffs";
import { getPairGames } from "@/lib/h2hData";
import { getPlayoffGames, getSeasonStandings } from "@/lib/seriesData";
import { parseSeasonSeg, seasonPath } from "@/lib/slug";
import { recShare, tableOf } from "@/lib/sort";
import { getPaths, pairOf } from "@/lib/teamSlugs";
import "@/components/series.css";
import "@/components/game.css";
import { guard, guardMeta } from "@/lib/loadGuard";
import { readerPath } from "@/lib/i18n/currentLocale";

// Kept and revalidated every day, once per language (lib/routing.ts); its data comes from the day-long cache.

/** Which of the per-sport sentences: what is scored is part of the sentence, so each sport has its own. */
const sportOf = (lg: string) => (lg === "nhl" ? "nhl" : lg === "mlb" ? "mlb" : "other");

/** The season's series, the one asked for, and what the page puts beside it. */
const load = cache(async (lg: string, y: number, a: number, b: number, meeting: number) => {
  const [playoffs, regular, standings, brands, abbrs] = await Promise.all([getPlayoffGames(lg, y), getPairGames(lg, y, a, b, "regular"), getSeasonStandings(lg, y).catch(() => null), getBrands(), getAbbrs(lg)]);
  const all = deriveSeries(lg, y, playoffs);
  const series = all.find((s) => s.meeting === meeting && s.sides.some((t) => t.f === a) && s.sides.some((t) => t.f === b)) ?? null;
  return { all, series, regular, standings, brands, abbrs };
});

function roundOf(lg: string, y: number, all: Series[], s: Series, say: Speaker["say"], robin: string) {
  const { round, names, final } = describeRounds(lg, y, all, say);
  const i = all.indexOf(s);
  const name = nameOfRound(names, round[i], robin);
  return { title: name || say("series.page.playoffs"), dated: name ? datedRound(lg, y, playedYear(s), name, round[i] === final, say) : say("series.page.playoffs"), number: round[i], rounds: names.length };
}

// Nothing is drawn at build time: each address is drawn on its first visit, then kept and revalidated like the rest.
export const revalidate = 2592000;
export const generateStaticParams = () => [];

export const generateMetadata = guardMeta(async ({ params }: PageProps<"/[locale]/s/[league]/[year]/series/[pair]">): Promise<Metadata> => {
  const { league, year, pair } = await params;
  const ys = isLeague(league) ? parseSeasonSeg(league, year) : null;
  if (!isLeague(league) || !ys) return {};
  const y = ys.y;
  const p = await pairOf(league, y, pair);
  if (!p) return {};
  const [d, sp, paths] = await Promise.all([load(league, y, p.a, p.b, p.meeting), currentSpeaker(), getPaths()]);
  if (!d.series) return { robots: { index: false } };
  const say = sp.say;
  const s = d.series, [a, b] = s.sides;
  const { title: round, dated } = roundOf(league, y, d.all, s, say, sp.say("playoffs.robin"));
  const season = seasonLabel(league, y);
  return pageMeta({
    title: say("series.page.metaTitle", { a: a.name, b: b.name, round: dated }),
    description: s.live
      ? say(a.wins === b.wins ? "series.page.metaLevel" : "series.page.metaLive", { a: a.name, b: b.name, x: a.wins, y: b.wins, season, round })
      : s.winner == null
        ? say("series.page.metaMet", { a: a.name, b: b.name, season, round })
        : say("series.page.metaBeat", { a: a.name, b: b.name, score: scoreWords(s, say), season, round }),
    path: seriesPath(paths, league, y, s),
    locale: sp.locale,
  });
});

const tally = (rec: StandingRow | undefined) => (rec && rec.w != null ? recordText({ w: rec.w, l: rec.l ?? 0, t: rec.t, otl: rec.otl }) : null);
const perGame = (v: number | null | undefined, gp: number | null | undefined) => (v != null && gp ? v / gp : null);

interface Metric { label: string; a: number | null; b: number | null; text: (v: number) => string; low?: boolean; ta?: string | null; tb?: string | null }

/** The two teams' regular seasons as rows of paired bars. */
function metrics(say: Speaker["say"], sport: ReturnType<typeof sportOf>, ra: StandingRow | undefined, rb: StandingRow | undefined): Metric[] {
  const g1 = (v: number) => v.toFixed(2);
  const out: Metric[] = [];
  if (ra?.pct != null && rb?.pct != null) out.push({ label: say("series.cmp.share"), a: ra.pct, b: rb.pct, text: fmt3, ta: tally(ra), tb: tally(rb) });
  if (ra?.pts != null && rb?.pts != null) out.push({ label: say("series.cmp.points"), a: ra.pts, b: rb.pts, text: (v) => String(v) });
  const fa = perGame(ra?.pf, ra?.gp), fb = perGame(rb?.pf, rb?.gp);
  const aa = perGame(ra?.pa, ra?.gp), ab = perGame(rb?.pa, rb?.gp);
  if (fa != null && fb != null) out.push({ label: say(`series.cmp.for.${sport}`), a: fa, b: fb, text: g1 });
  if (aa != null && ab != null) out.push({ label: say(`series.cmp.against.${sport}`), a: aa, b: ab, text: g1, low: true });
  for (const [k, label] of [["home", say("series.cmp.home")], ["road", say("series.cmp.road")]] as const) {
    const x = recShare(ra?.[k]), y = recShare(rb?.[k]);
    if (x != null && y != null) out.push({ label, a: x, b: y, text: fmt3, ta: ra?.[k], tb: rb?.[k] });
  }
  return out;
}

function CompareRow({ m }: { m: Metric }) {
  const top = Math.max(m.a ?? 0, m.b ?? 0) || 1;
  const better = m.a === m.b ? null : (m.a! > m.b!) !== !!m.low ? 0 : 1;
  const half = (i: 0 | 1, v: number | null, t: string | null | undefined) => (
    <span className={`half ${i === 0 ? "a" : "b"}${better === i ? " best" : ""}`}>
      <span className="val">{v != null ? m.text(v) : "—"}{t ? <small>{t}</small> : null}</span>
      <span className="track"><i style={{ width: `${v != null ? Math.max(3, (100 * v) / top) : 0}%`, background: i === 0 ? "var(--ca)" : "var(--cb)" }} /></span>
    </span>
  );
  return (
    <div className="cmprow">
      {half(0, m.a, m.ta)}
      <span className="lab">{m.label}</span>
      {half(1, m.b, m.tb)}
    </div>
  );
}

/** The chart words a client component needs, still holding their {placeholders}. */
const chartWords = (say: Speaker["say"], sport: ReturnType<typeof sportOf>): ChartWords => ({
  perGame: say(`series.charts.perGame.${sport}`), margin: say("series.charts.margin"), soFar: say(`series.charts.soFar.${sport}`), won: say("series.charts.won"),
  ariaScored: say(`series.chart.aria.scored.${sport}`), ariaMargin: say("series.chart.aria.margin"), ariaTotal: say(`series.chart.aria.total.${sport}`), ariaWon: say("series.chart.aria.won"),
  none: say("series.chart.none"), tipGame: say("series.chart.tipGame"), tipGameOt: say("series.chart.tipGameOt"), tied: say("series.chart.tied"),
  by: say("series.chart.by"), after: say("series.chart.after"),
});

export default guard(async function SeriesPage({ params }: PageProps<"/[locale]/s/[league]/[year]/series/[pair]">) {
  const { league: lg, year, pair } = await params;
  const ys = isLeague(lg) ? parseSeasonSeg(lg, year) : null;
  if (!isLeague(lg) || !ys) notFound();
  const y = ys.y;
  const p = await pairOf(lg, y, pair);
  if (!p) notFound();
  const [d, summary, sp, paths] = await Promise.all([load(lg, y, p.a, p.b, p.meeting), getSummary(), currentSpeaker(), getPaths()]);
  if (!d.series) notFound();
  const s = d.series;
  // One address per decided series: the winner first, the teams by that season's names. A series in progress has no winner yet, so it answers at either order
  // (redirecting for good while the lead changes hands would leave a visitor's browser with the wrong address).
  if (!s.live && seriesPath(paths, lg, y, s) !== `/${lg}/${year}/series/${pair}`) permanentRedirect(await readerPath(seriesPath(paths, lg, y, s)));

  const say = sp.say, { fmt, dt } = sp;
  const { title: roundTitle, dated: roundDated, number, rounds } = roundOf(lg, y, d.all, s, say, sp.say("playoffs.robin"));
  const lastRound = d.all.filter((x) => roundOf(lg, y, d.all, x, say, "").number === rounds).length;
  const [A, B] = s.sides;
  const na = nickname(A.name), nb = nickname(B.name);
  const season = seasonLabel(lg, y);
  // The words keep the winner first ("A beat B"); what is drawn side by side (the banner, the deciding game's surface, the bars and the charts, with their colours) follows
  // the site's one rule for left and right (lib/sides.ts): the team that had home advantage in the first game on the left, a one-game series the visitor on the left.
  const order = seriesOrder(s);
  const [left, right] = inOrder(order, s.sides);
  const place = (i: 0 | 1) => placeOf(order, i);
  const [la, lb] = seriesLooks(lg, brandFor(d.brands, left.f, y), brandFor(d.brands, right.f, y));
  const sport = sportOf(lg);
  const single = s.games.length === 1;
  const champion = titleHolders(summary.seasons, lg).byYear.get(y)?.champion_franchise;
  const crowned = number === rounds && lastRound === 1 && s.winner === 0 && champion === A.f;
  const standings = d.standings ?? [];
  const ra = standings.find((r) => r.franchise_id === A.f), rb = standings.find((r) => r.franchise_id === B.f);
  const rankText = (f: number) => {
    const r = rankIn(standings, f);
    return r ? say("series.side.rank", { place: fmt(r.place), total: fmt(r.of), league: LG[lg] }) : null;
  };

  const settled = s.winner != null;
  const played = s.games.filter((g) => g.played).length;
  const n = s.games.length;
  const level = A.wins === B.wins;
  const verdict =
    s.live ? say(level ? "series.games.tied" : "series.games.lead", { team: na, a: fmt(A.wins), b: fmt(B.wins) })
    : !settled ? say("series.verdict.unsettled")
      : s.basis === "goals" ? say("series.verdict.total", { team: na })
        : single ? say("series.verdict.one", { team: na })
          : B.wins === 0 ? say("series.verdict.sweep", { team: na }) : say("series.verdict.inN", { team: na, count: fmt(n) });
  const lede = s.live
    ? say(level ? "series.page.ledeLevel" : "series.page.ledeLive", { a: A.name, b: B.name, x: fmt(A.wins), y: fmt(B.wins), season, round: roundTitle, date: dt.full(atUtc(s.next!)) })
    : !settled
    ? say("series.page.ledeUnsettled", { a: A.name, b: B.name, season, round: roundTitle })
    : single
      ? say("series.page.ledeOne", { a: A.name, b: B.name, score: scoreText(s), season, round: roundTitle, date: dt.full(atUtc(s.end)) })
      : say("series.page.ledeMany", { a: A.name, b: B.name, words: scoreWords(s, say), season, round: roundTitle, from: dt.monthDayShort(atUtc(s.start)), to: dt.full(atUtc(s.end)) });

  const chartGames = s.games.filter((g) => g.played).map((g) => ({ n: g.n, date: g.date, score: inOrder(order, g.score), winner: g.winner == null ? null : place(g.winner), ot: g.ot, run: inOrder(order, g.run) }));
  const extra = say(lg === "mlb" ? "series.extras" : "series.ot");
  const sources = [...new Set(s.games.map((g) => g.source))];

  // The game the series was settled in (or, while it is on, the latest played), drawn on its surface.
  const last = s.games.filter((g) => g.played && g.score[0] != null && g.score[1] != null).at(-1);
  const drawnGame: DrawnGame | null = last ? {
    id: last.id, date: last.date, phase: "playoffs", final: number === rounds && lastRound === 1, overtime: last.ot,
    home: { f: s.sides[last.home].f, name: s.sides[last.home].name, score: last.score[last.home] },
    away: { f: s.sides[last.home === 0 ? 1 : 0].f, name: s.sides[last.home === 0 ? 1 : 0].name, score: last.score[last.home === 0 ? 1 : 0] },
  } : null;
  const surfaceHead = single ? sp.say("gs.headGame") : settled && !s.live ? sp.say("gs.headDeciding") : sp.say("gs.headLatest");

  // Regular-season meetings of the two clubs.
  const meets = d.regular.filter((g) => g.status === "final" && g.home_score != null && g.away_score != null);
  const winsIn = (f: number) => meets.filter((g) => (g.home_f === f && g.home_score! > g.away_score!) || (g.away_f === f && g.away_score! > g.home_score!)).length;
  const forIn = (f: number) => meets.reduce((t, g) => t + (g.home_f === f ? g.home_score! : g.away_f === f ? g.away_score! : 0), 0);
  const meetTable = tableOf(meets, [
    { key: "date", label: say("series.h2h.date"), cls: "seasoncell", get: (g: GameRow) => g.game_date, cell: (g: GameRow) => <Link href={datePath(lg, y, g.game_date, "regular")} prefetch={false}>{dt.dayName(atUtc(g.game_date))}</Link> },
    { key: "away", label: say("series.h2h.away"), cls: "team", get: (g: GameRow) => g.away, cell: (g: GameRow) => <span className={g.away_score! > g.home_score! ? "won" : undefined}><TeamLabel lg={lg} f={g.away_f} name={g.away} year={y} logo={logoFor(d.brands, g.away_f, y)} /></span> },
    { key: "score", label: say("series.h2h.score"), num: true, get: (g: GameRow) => g.away_score! - g.home_score!, cell: (g: GameRow) => `${g.away_score}–${g.home_score}${g.overtime ? ` ${extra}` : ""}` },
    { key: "home", label: say("series.h2h.home"), cls: "team", get: (g: GameRow) => g.home, cell: (g: GameRow) => <span className={g.home_score! > g.away_score! ? "won" : undefined}><TeamLabel lg={lg} f={g.home_f} name={g.home} year={y} logo={logoFor(d.brands, g.home_f, y)} /></span> },
  ], (g) => g.game_id);

  // Each team's other series of the playoffs, in the order played.
  const desc = describeRounds(lg, y, d.all, say);
  const road = (f: number) => d.all.filter((x) => x !== s && x.sides.some((t) => t.f === f)).map((x) => {
    const r = desc.round[d.all.indexOf(x)], name = nameOfRound(desc.names, r, sp.say("playoffs.robin"));
    return { x, name: datedRound(lg, y, playedYear(x), name, r === desc.final, say) };
  });

  const past = await loadPastMeetings(lg, A.f, B.f, y, say, sp.say("playoffs.robin")).catch(() => null);
  const pastWon = (f: number) => (past ?? []).filter((m) => m.s.winner != null && m.s.sides[0].f === f).length;
  const pastGames = (f: number) => (past ?? []).reduce((n, m) => n + (m.s.sides.find((t) => t.f === f)?.wins ?? 0), 0);
  const lastMeet = past?.[0];
  const lastWinner = lastMeet?.s.winner != null ? lastMeet.s.sides[0] : null;
  const pastTable = tableOf(past ?? [], [
    { key: "season", label: sp.say("past.season"), cls: "seasoncell", get: (m: PastMeeting) => m.year, cell: (m: PastMeeting) => <Link href={seriesPath(paths, lg, m.year, m.s)} prefetch={false}>{seasonLabel(lg, m.year)}</Link> },
    { key: "round", label: sp.say("past.round"), cls: "team", get: (m: PastMeeting) => m.n, cell: (m: PastMeeting) => <Link href={roundPath(lg, m.year, m.n)} prefetch={false}>{m.round}</Link> },
    { key: "winner", label: sp.say("past.winner"), cls: "team", get: (m: PastMeeting) => (m.s.winner == null ? "" : m.s.sides[0].name), cell: (m: PastMeeting) => (m.s.winner == null ? (m.s.live ? sp.say("past.inProgress") : "–") : <span className="won"><TeamLabel lg={lg} f={m.s.sides[0].f} name={m.s.sides[0].name} year={m.year} logo={logoFor(d.brands, m.s.sides[0].f, m.year)} /></span>) },
    { key: "result", label: sp.say("past.result"), num: true, get: (m: PastMeeting) => m.s.sides[0].wins - m.s.sides[1].wins, cell: (m: PastMeeting) => <Link href={seriesPath(paths, lg, m.year, m.s)} prefetch={false}>{scoreText(m.s)}</Link> },
  ], (m) => `${m.year}-${m.s.meeting}`);
  const mets = metrics(say, sport, order[0] === 0 ? ra : rb, order[0] === 0 ? rb : ra);
  const side = (i: 0 | 1): ShowdownSide => {
    const t = s.sides[i], r = i === 0 ? ra : rb, rk = rankText(t.f);
    const logo = logoFor(d.brands, t.f, y);
    const won = s.winner === i;
    return {
      crest: logo ? <TeamLogo url={logo} size={88} shape="circle" /> : <span className="crest"><span className="mono">{abbrFor(d.abbrs, t.f, y, t.name)}</span></span>,
      name: <Link href={paths.teamSeason(lg, t.f, y)} prefetch={false} title={say("series.side.gamesTitle", { team: t.name, season })}>{t.name}</Link>,
      tag: won ? (crowned ? <><BadgeCup league={lg} />{say("series.side.champions", { season })}</> : say("series.side.won")) : null,
      meta: [
        r && tally(r) ? say("series.side.record", { record: tally(r)! }) + (r.pts != null ? say("series.side.pts", { pts: fmt(r.pts) }) : "") : d.standings == null ? sp.say("load.failed") : say("series.side.noRecord"),
        ...(rk ? [rk] : []),
      ],
      links: [
        <Link key="season" href={paths.teamSeason(lg, t.f, y)} prefetch={false}>{say("series.side.games", { season })}</Link>,
        <Link key="all" href={paths.team(lg, t.f)} prefetch={false}>{say("series.side.allSeasons")}</Link>,
      ],
      lost: s.winner != null && !won,
    };
  };
  const shown = (i: 0 | 1) => (single ? s.games[0].score[i] ?? "–" : s.basis === "goals" ? s.sides[i].scored : s.sides[i].wins);
  const [shownLeft, shownRight] = [shown(order[0]), shown(order[1])];

  return (
    <>
      <AccentStyle league={lg} />
      <SeriesStyle a={la} b={lb} />
      <section className="head fade">
        <span className="eyebrow">
          <Link href={`/${lg}`}>{LG[lg]}</Link>{" · "}<Link href={seasonPath(lg, y)}>{say("series.page.seasonLink", { season })}</Link>{" · "}<Link href={`${seasonPath(lg, y)}#playoffs`}>{say("series.page.playoffs")}</Link>
        </span>
        <h1>{roundDated}</h1>
        <p className="lede">{lede}</p>
      </section>

      <Showdown
        label={say("series.page.aria", { a: left.name, b: right.name })} a={side(order[0])} b={side(order[1])} winner={s.winner == null ? null : place(s.winner)}
        score={[shownLeft, shownRight]} scoreLabel={say("series.score.aria", { a: shownLeft, b: shownRight })}
        verdict={<>{s.winner != null ? <TeamLogo url={logoFor(d.brands, s.sides[s.winner].f, y)} size={36} shape="circle" /> : null}{verdict}</>}
        notes={[s.live ? say("series.verdict.noteLive", { bestOf: fmt(s.bestOf), played: fmt(played) }) : s.basis === "goals" ? say("series.verdict.noteTotal") : single ? say("series.verdict.noteOne") : s.ties ? say("series.verdict.noteGamesTied", { count: fmt(n), ties: fmt(s.ties) }) : say("series.verdict.noteGames", { count: fmt(n) })]}
      />

      {drawnGame && last ? (
        <section className="section">
          <h2>{surfaceHead}</h2>
          <GameSurface lg={lg} year={y} game={drawnGame} brands={d.brands} abbrs={d.abbrs} leftF={left.f}
            competition={single ? roundTitle : `${roundTitle} · ${say("series.games.gameN", { n: fmt(last.n) })}`} />
        </section>
      ) : null}

      <section className="section">
        <h2>{say("series.games.title")}</h2>
        <p className="note">{say("series.games.note")}</p>
        <ol className="gamestrip">
          {s.games.map((g) => {
            const awayIdx: 0 | 1 = g.home === 0 ? 1 : 0;
            const run = g.run;
            const hi = Math.max(...run), lo = Math.min(...run);
            const lead = !g.played
              ? run[0] === run[1]
                ? say("series.games.seriesTied", { a: fmt(run[0]), b: fmt(run[1]) })
                : say("series.games.seriesLead", { team: run[0] > run[1] ? na : nb, a: fmt(hi), b: fmt(lo) })
              : run[0] === run[1]
                ? say("series.games.tied", { a: fmt(run[0]), b: fmt(run[1]) })
                : say(g.n === n && settled ? "series.games.win" : "series.games.lead", { team: run[0] > run[1] ? na : nb, a: fmt(hi), b: fmt(lo) });
            const row = (i: 0 | 1) => (
              <span className={`grow${g.winner === i ? " won" : ""}`} key={i}>
                <i className="pip" style={{ background: place(i) === 0 ? "var(--ca)" : "var(--cb)" }} />
                <span className="nm" title={s.sides[i].name}>{i === 0 ? na : nb}</span>
                <b>{g.score[i] ?? "–"}</b>
              </span>
            );
            return (
              <li key={g.id} className={`gtile${g.played ? "" : " ahead"}${g.ifNeeded ? " ifneeded" : ""}`} style={{ "--tc": g.winner == null ? "var(--rule)" : place(g.winner) === 0 ? "var(--ca)" : "var(--cb)" } as React.CSSProperties}>
                <span className="ghead">
                  <b><Link href={gamePath(lg, y, g.id, s.sides[awayIdx].name, s.sides[g.home].name)} prefetch={false} title={sp.say("gm.viewGameTitle", { away: s.sides[awayIdx].name, home: s.sides[g.home].name })}>{single ? say("series.games.theGame") : say("series.games.gameN", { n: fmt(g.n) })}</Link></b>
                  {g.ot ? <span className="badge">{extra}</span> : null}
                  {g.ifNeeded ? <span className="badge">{say("series.games.ifNeeded")}</span> : null}
                  <Link href={datePath(lg, y, g.date, "playoffs")} prefetch={false} title={say("series.games.dayTitle")}>{dt.monthDayShort(atUtc(g.date))}</Link>
                </span>
                {row(awayIdx)}
                {row(g.home)}
                <span className="gnote"><span className="at">{say("series.games.atHome", { team: s.sides[g.home].name })}</span>{!single ? <span className="run">{lead}</span> : null}</span>
              </li>
            );
          })}
        </ol>
        <p className="note">{say("series.games.foot")} {sources.length ? <>{say("series.games.source")} {sources.map((src) => <Badge key={src} src={src} />)}</> : null}</p>
      </section>

      {s.games.some((g) => g.score[0] != null) ? (
        <section className="section">
          <h2>{say("series.charts.title")}</h2>
          <SeriesCharts games={chartGames} names={[nickname(left.name), nickname(right.name)]} words={chartWords(say, sport)} />
        </section>
      ) : null}

      <section className="section">
        <h2>{sp.say("past.title")}</h2>
        <p className="note"><Link href={pairSeasonPath(pairPath(paths, lg, A.f, B.f).path, season)} prefetch={false}>{sp.say("h2h.seriesLink", { a: na, b: nb })}</Link></p>
        {past == null ? <p className="note">{sp.say("load.failed")}</p> : past.length ? (
          <>
            <p className="note">
              {pastWon(A.f) === pastWon(B.f)
                ? sp.say("past.tied", { a: na, b: nb, x: fmt(pastWon(A.f)), y: fmt(pastWon(B.f)) })
                : sp.say("past.lead", { team: pastWon(A.f) > pastWon(B.f) ? na : nb, x: fmt(Math.max(pastWon(A.f), pastWon(B.f))), y: fmt(Math.min(pastWon(A.f), pastWon(B.f))) })}
              {" "}{sp.say("past.games", { a: na, b: nb, x: fmt(pastGames(A.f)), y: fmt(pastGames(B.f)) })}
              {" "}{lastMeet && lastWinner ? sp.say("past.last", { team: nickname(lastWinner.name), season: seasonLabel(lg, lastMeet.year) }) : lastMeet ? sp.say("past.lastOpen", { season: seasonLabel(lg, lastMeet.year) }) : null}
            </p>
            <div className="tablebox"><SortTable {...pastTable} param="sort_past" def="season.desc" /></div>
          </>
        ) : <p className="note">{sp.say("past.none", { a: na, b: nb, season })}</p>}
      </section>

      {mets.length ? (
        <section className="section">
          <h2>{say("series.cmp.title")}</h2>
          <p className="note">{say("series.cmp.note", { season })}</p>
          <div className="cmp">
            <div className="cmphead"><b style={{ color: "var(--ca)" }}>{nickname(left.name)}</b><span /><b style={{ color: "var(--cb)" }}>{nickname(right.name)}</b></div>
            {mets.map((m) => <CompareRow key={m.label} m={m} />)}
          </div>
        </section>
      ) : null}

      <section className="section">
        <h2>{say("series.h2h.title")}</h2>
        {meets.length ? (
          <>
            <p className="note">{sp.plural(`series.h2h.note.${sport}`, meets.length, {
              a: na, b: nb, aw: fmt(winsIn(A.f)), bw: fmt(winsIn(B.f)), af: fmt(forIn(A.f)), bf: fmt(forIn(B.f)),
            })}</p>
            <div className="tablebox"><SortTable {...meetTable} param="sort_meet" def="date.asc" /></div>
          </>
        ) : <p className="note">{say("series.h2h.none", { season })}</p>}
      </section>

      {[A, B].some((t) => road(t.f).length) ? (
        <section className="section">
          <h2>{say("series.road.title")}</h2>
          <p className="note">{say("series.road.note")}</p>
          <div className="roads">
            {order.map((i) => {
              const list = road(s.sides[i].f);
              return list.length ? (
                <div key={i} className="road">
                  <h3 style={{ color: place(i) === 0 ? "var(--ca)" : "var(--cb)" }}>{i === 0 ? na : nb}</h3>
                  {list.map(({ x, name }) => (
                    <div key={`${x.sides[0].f}-${x.sides[1].f}-${x.meeting}`}><span className="rn">{name}{" · "}{dt.monthDayShort(atUtc(x.start))}{x.end !== x.start ? `–${dt.monthDayShort(atUtc(x.end))}` : ""}</span><SeriesCard paths={paths} lg={lg} s={x} brands={d.brands} year={y} say={say} /></div>
                  ))}
                </div>
              ) : null;
            })}
          </div>
        </section>
      ) : null}
    </>
  );
});
