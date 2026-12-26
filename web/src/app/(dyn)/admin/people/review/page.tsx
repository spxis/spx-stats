import type { Speaker } from "@/lib/i18n/i18n";
import { DbChip } from "@/components/admin/DbChip";
import type { Metadata } from "next";
import Link from "next/link";
import { SortTable } from "@/components/SortTable";
import { PERSON_REVIEW, type ReviewPair, type ReviewSide } from "@/data/personReview";
import { requireAdmin } from "@/lib/auth/user";
import { currentSpeaker } from "@/lib/i18n/currentLocale";
import { playerPath } from "@/lib/playerPath";
import { parseSort, type SortColumn, type SortRow } from "@/lib/sort";

/**
 * People records that might be one person, for an admin to decide. The list is a snapshot in the code
 * (db/seed/person_review.csv, made by db/review/person_review.sql), never read from the database, so
 * nothing about it is public: admin is checked on the server for every request and anyone else gets a 404.
 * Each name links to the player page the site already shows.
 */
export const dynamic = "force-dynamic";
export const revalidate = 0;
export const fetchCache = "force-no-store";
export async function generateMetadata(): Promise<Metadata> {
  const { say } = await currentSpeaker();
  return { title: say("panel.reviewTitle"), robots: { index: false, follow: false } };
}

const leanText = (say: Speaker["say"], lean: ReviewPair["lean"]) => say(lean === "unknown" ? "panel.unknown" : lean === "possibly one person" ? "panel.possibly" : "panel.probably");
const LEANS: ReviewPair["lean"][] = ["possibly one person", "unknown", "probably two people"];
const columns = (say: Speaker["say"]): SortColumn[] => [
  { key: "lean", label: say("panel.looks") },
  { key: "a", label: say("panel.recordA") },
  { key: "b", label: say("panel.recordB") },
  { key: "why", label: say("panel.uncertain") },
];
const KEYS = ["lean", "a", "b", "why"];

type Query = { lean?: string; q?: string; sort?: string };

function years(say: Speaker["say"], s: ReviewSide): string {
  if (s.from === null) return say("panel.noSeasons");
  return s.from === s.to || s.to === null ? String(s.from) : `${s.from}–${s.to}`;
}

function Side({ say, s }: { say: Speaker["say"]; s: ReviewSide }) {
  return (
    <div>
      <Link href={playerPath(s.league, s.id, s.name)}>{s.name}</Link> <span className="note">#{s.id}, {s.kind}, {s.league.toUpperCase()}</span>
      <div className="note">{years(say, s)}{s.born ? ", " + say("panel.born", { year: s.born }) : ""}</div>
      {s.clubs ? <div className="note">{s.clubs}</div> : null}
      <div className="note">{s.sources}</div>
    </div>
  );
}

function rowOf(say: Speaker["say"], p: ReviewPair, i: number): SortRow {
  return {
    id: `${p.a.id}-${p.b.id}`,
    sort: { lean: LEANS.indexOf(p.lean), a: p.a.name.toLowerCase(), b: p.b.name.toLowerCase(), why: i },
    cells: { lean: leanText(say, p.lean), a: <Side say={say} s={p.a} />, b: <Side say={say} s={p.b} />, why: <span className="note">{p.why}</span> },
  };
}

export default async function AdminPeopleReviewPage({ searchParams }: { searchParams: Promise<Query> }) {
  await requireAdmin();
  const { say } = await currentSpeaker();
  const query = await searchParams;
  const lean = LEANS.find((l) => l === query.lean);
  const text = (query.q ?? "").trim().slice(0, 100);
  const words = text.toLowerCase().split(/\s+/).filter(Boolean);
  const matches = (p: ReviewPair, ignoreLean: boolean) =>
    (ignoreLean || !lean || p.lean === lean) &&
    words.every((w) => `${p.a.name} ${p.b.name} ${p.a.id} ${p.b.id} ${p.a.sources} ${p.b.sources} ${p.why}`.toLowerCase().includes(w));
  const shown = PERSON_REVIEW.filter((p) => matches(p, false));
  const sort = parseSort(query.sort, KEYS, "lean.asc");

  const href = (next: Partial<Query>) => {
    const params = new URLSearchParams();
    for (const [k, v] of Object.entries({ ...query, ...next })) if (v) params.set(k, v);
    const qs = params.toString();
    return qs ? `/admin/people/review?${qs}` : "/admin/people/review";
  };

  return (
    <>
      <section className="head fade">
        <h1>{say("peopleAdmin.reviewTitle")} <DbChip db="snapshot" /></h1>
        <p className="lede">{say("peopleAdmin.reviewLede")}</p>
        <nav className="tk-chips" aria-label={say("peopleAdmin.reviewFilter")}>
          <Link prefetch={false} className={lean ? undefined : "on"} href={href({ lean: undefined })}>{say("panel.all")} <span>{PERSON_REVIEW.filter((p) => matches(p, true)).length}</span></Link>
          {LEANS.map((l) => (
            <Link prefetch={false} key={l} className={lean === l ? "on" : undefined} href={href({ lean: l })}>
              {leanText(say, l)} <span>{PERSON_REVIEW.filter((p) => p.lean === l && matches(p, true)).length}</span>
            </Link>
          ))}
        </nav>
        <form className="tk-filters" method="get" action="/admin/people/review">
          {lean ? <input type="hidden" name="lean" value={lean} /> : null}
          {query.sort ? <input type="hidden" name="sort" value={query.sort} /> : null}
          <input type="search" name="q" defaultValue={text} placeholder={say("peopleAdmin.reviewSearch")} aria-label={say("peopleAdmin.reviewSearch")} />
          <button type="submit" className="signin-btn">{say("peopleAdmin.submit")}</button>
          {lean || text ? <Link prefetch={false} href="/admin/people/review">{say("peopleAdmin.clear")}</Link> : null}
        </form>
        <p className="note">{say("peopleAdmin.reviewShowing", { shown: shown.length, total: PERSON_REVIEW.length })}</p>
      </section>
      <section className="section">
        {shown.length === 0 ? (
          <p className="note">{say("peopleAdmin.reviewNone")}</p>
        ) : (
          <div className="scroll"><SortTable columns={columns(say)} rows={shown.map((p, i) => rowOf(say, p, i))} def="lean.asc" initial={sort} label={say("peopleAdmin.reviewTable")} /></div>
        )}
      </section>
    </>
  );
}
