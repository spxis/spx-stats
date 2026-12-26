import { currentSpeaker } from "@/lib/i18n/currentLocale";
import { DbChip } from "@/components/admin/DbChip";
import type { Metadata } from "next";
import Link from "next/link";
import { z } from "zod";
import { rows } from "@/lib/api/client";
import { BrandShieldExamples } from "@/components/BrandShieldExamples";
import { requireAdmin } from "@/lib/auth/user";
import { getBrands, getLogoFits } from "@/lib/data";
import { sheetLogos } from "@/lib/logoSheet";
import { LogoSheet } from "./LogoSheet";

/**
 * Logo approvals, for an admin: a top line says how many logo fits wait for approval (db/seed/logo_fit.csv, api.logo_fit, status proposed),
 * tabs split them by status, and each logo is a card drawn large on a light and a dark page, plain and with its fit. Proposed fits are drawn
 * here and nowhere else; only approved ones reach the public pages. Admin is checked on the server for every request and anyone else gets a 404.
 */
export const dynamic = "force-dynamic";
export const revalidate = 0;
export const fetchCache = "force-no-store";
export async function generateMetadata(): Promise<Metadata> {
  const { say } = await currentSpeaker();
  return { title: say("panel.logoTitle"), robots: { index: false, follow: false } };
}

const LEAGUES = ["nhl", "nba", "mlb", "nfl", "cfl"];
const SHOW = ["proposed", "approved", "rejected", "plain", "all"] as const;
type Show = (typeof SHOW)[number];
type Query = { league?: string; show?: string; q?: string; page?: string };
const PER_PAGE = 24;

const nameRow = z.object({ league: z.string(), franchise_id: z.number(), name: z.string() });

export default async function AdminLogosPage({ searchParams }: { searchParams: Promise<Query> }) {
  await requireAdmin();
  const { say } = await currentSpeaker();
  const query = await searchParams;
  const [brands, fits, names] = await Promise.all([
    getBrands(),
    getLogoFits(),
    rows("team_index", "select=league,franchise_id,name&order=league,franchise_id", nameRow).catch(() => []),
  ]);
  const all = sheetLogos(brands, new Map(names.map((n) => [`${n.league}|${n.franchise_id}`, n.name])), fits);
  const waiting = all.filter((l) => l.fit?.status === "proposed").length;
  const league = LEAGUES.find((l) => l === query.league);
  const show: Show = SHOW.find((s) => s === query.show) ?? (waiting ? "proposed" : "all");
  const text = (query.q ?? "").trim().slice(0, 100).toLowerCase();
  const inTab = (l: (typeof all)[number], s: Show) => s === "all" || (s === "plain" ? l.fit === null : l.fit?.status === s);
  const list = all.filter(
    (l) =>
      (!league || l.league === league) &&
      inTab(l, show) &&
      (!text || `${l.teams.map((t) => t.name).join(" ")} ${l.file} ${l.fit?.note ?? ""}`.toLowerCase().includes(text)),
  );
  const pages = Math.max(1, Math.ceil(list.length / PER_PAGE));
  const page = Math.min(pages, Math.max(1, Number.parseInt(query.page ?? "1", 10) || 1));
  const shown = list.slice((page - 1) * PER_PAGE, page * PER_PAGE);

  const href = (next: Partial<Query>) => {
    const params = new URLSearchParams();
    for (const [k, v] of Object.entries({ ...query, ...next })) if (v) params.set(k, v);
    const qs = params.toString();
    return qs ? `/admin/logos?${qs}` : "/admin/logos";
  };
  const TAB_LABEL: Record<Show, string> = { proposed: say("panel.waitingYou"), approved: say("panel.approved"), rejected: say("panel.rejected"), plain: say("panel.noFit"), all: say("panel.all") };

  return (
    <>
      <section className="head fade">
        <h1>{say("panel.logoTitle")} <DbChip db="production" /></h1>
        <div className={`lc-banner ${waiting ? "lc-banner-wait" : "lc-banner-ok"}`} role="status">
          <div>
            <b>{waiting ? say("panel.logoWaiting", { count: waiting }) : say("panel.logoNone")}</b>
            <p>{waiting ? say("panel.logoCheck") : say("panel.logoDone")}</p>
          </div>
          {waiting && show !== "proposed" ? <Link prefetch={false} className="signin-btn lc-jump" href={href({ show: "proposed", page: undefined })}>{say("panel.showLogos")}</Link> : null}
        </div>
        <details className="lc-help">
          <summary>{say("panel.how")}</summary>
          <p>
            {say("panel.logoHelp")}
          </p>
        </details>
        <nav className="tk-chips lc-tabs" aria-label={say("panel.tabs")}>
          {SHOW.map((s) => (
            <Link prefetch={false} key={s} className={show === s ? "on" : undefined} href={href({ show: s, page: undefined })}>
              {TAB_LABEL[s]} <span>{all.filter((l) => (!league || l.league === league) && inTab(l, s)).length}</span>
            </Link>
          ))}
        </nav>
        <nav className="tk-chips lc-tabs" aria-label={say("panel.leagueFilter")}>
          <Link prefetch={false} className={league ? undefined : "on"} href={href({ league: undefined, page: undefined })}>{say("panel.allLeagues")}</Link>
          {LEAGUES.map((l) => (
            <Link prefetch={false} key={l} className={league === l ? "on" : undefined} href={href({ league: l, page: undefined })}>{l.toUpperCase()}</Link>
          ))}
        </nav>
        <form className="tk-filters" method="get" action="/admin/logos">
          {league ? <input type="hidden" name="league" value={league} /> : null}
          <input type="hidden" name="show" value={show} />
          <input type="search" name="q" defaultValue={text} placeholder={say("panel.searchTeam")} aria-label={say("panel.searchLogos")} />
          <button type="submit" className="signin-btn">{say("panel.search")}</button>
          {league || text ? <Link prefetch={false} href={href({ league: undefined, q: undefined, page: undefined })}>{say("panel.clear")}</Link> : null}
        </form>
        {fits.length === 0 ? <p className="note">{say("panel.noFits")}</p> : null}
      </section>
      <section className="section">
        {shown.length === 0 ? <p className="note">{say("panel.noLogos")}</p> : <LogoSheet say={say} logos={shown} />}
        {pages > 1 ? (
          <nav className="lc-pager" aria-label={say("panel.pages")}>
            {page > 1 ? <Link prefetch={false} href={href({ page: String(page - 1) })}>{say("panel.previous")}</Link> : null}
            <span>{say("panel.logoPage", { page, pages, count: list.length })}</span>
            {page < pages ? <Link prefetch={false} href={href({ page: String(page + 1) })}>{say("panel.next")}</Link> : null}
          </nav>
        ) : null}
      </section>
      <section className="section">
        <details className="lc-help">
          <summary>{say("panel.shield")}</summary>
          <BrandShieldExamples labels={{ logoTeam: say("panel.logoTeam"), abbrTeam: say("panel.abbrTeam"), logoNavy: say("panel.logoNavy"), abbrNavy: say("panel.abbrNavy") }} />
        </details>
      </section>
    </>
  );
}
