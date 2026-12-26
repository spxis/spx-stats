import { statusLabel } from "@/lib/releases/statusLabel";
import { currentSpeaker } from "@/lib/i18n/currentLocale";
import type { Metadata } from "next";
import { cookies } from "next/headers";
import Link from "next/link";
import { redirect } from "next/navigation";
import { ConfirmSummary } from "@/components/ConfirmSummary";
import { DbChip, type DbKey } from "@/components/admin/DbChip";
import { Rich } from "@/components/i18n/Rich";
import type { Speaker } from "@/lib/i18n/i18n";
import { LocalTime, Stamped } from "@/components/LocalTime";
import { SortTable } from "@/components/SortTable";
import { requireAdmin } from "@/lib/auth/user";
import { describeRow } from "@/lib/liveRequest";
import { ReleaseError, apiHealth, releaseDashboard, type Dashboard, type Release, type ScoreRequest } from "@/lib/releases/client";
import { TAB_COOKIE, autoApproveAt, bytesLabel, driftState, healthLine, isAutoApproved, matchesAutoFilter, parseTab, releaseTarget, requestBlock, type Tab } from "@/lib/releases/rules";
import { parseSort, type SortColumn, type SortRow } from "@/lib/sort";
import { AutoSwitch } from "./AutoSwitch";
import { DecisionCard } from "./DecisionCard";
import { RequestButton } from "./RequestButton";
import { TabMemory } from "./TabMemory";

/**
 * Data releases for admins: what is waiting for approval, what ran, whether DS1 and production agree, how much space
 * production uses, and the settings (the auto-approval switch and scores update requests). Four tabs (drawn by the admin shell, app/(dyn)/admin/AdminTabs.tsx), chosen with ?tab= and
 * remembered per viewer. Admin is checked on the server for every request and anyone else gets a 404. Never cached.
 */
export const dynamic = "force-dynamic";
export const revalidate = 0;
export const fetchCache = "force-no-store";
export async function generateMetadata(): Promise<Metadata> {
  const { say } = await currentSpeaker();
  return { title: say("panel.dataTitle"), robots: { index: false, follow: false } };
}

type Query = Record<string, string | string[] | undefined>;

const dash = <span className="note">–</span>;
/** A time in the reader's own zone and language (the server draws UTC, the browser swaps it; the tooltip holds the UTC value). */
const when = (iso: string | null | undefined) => (iso && !Number.isNaN(Date.parse(iso)) ? <LocalTime iso={iso} /> : dash);
const tone = (status: string) => (status === "done" ? "done" : status === "failed" ? "stale" : status === "running" || status === "approved" || status === "queued" ? "live" : "");

type Show = "collapsed" | "all" | "auto" | "manual";

function columnsFor(say: Speaker["say"]) {
  const PREVIEW_COLUMNS: SortColumn[] = [
    { key: "table", label: say("panel.table") },
    { key: "add", label: say("panel.add"), num: true },
    { key: "change", label: say("panel.change"), num: true },
    { key: "remove", label: say("panel.remove"), num: true },
    { key: "size", label: say("panel.sizeChange"), num: true },
    { key: "rows", label: say("panel.rowsNow"), num: true },
  ];
  const STEP_COLUMNS: SortColumn[] = [
    { key: "table", label: say("panel.table") },
    { key: "before", label: say("panel.rowsBefore"), num: true },
    { key: "after", label: say("panel.rowsAfter"), num: true },
  ];
  const RECENT_COLUMNS: SortColumn[] = [
    { key: "number", label: say("panel.release"), cls: "nowrap" },
    { key: "title", label: say("panel.what") },
    { key: "status", label: say("panel.status") },
    { key: "who", label: say("panel.who") },
    { key: "when", label: say("panel.when"), cls: "nowrap" },
    { key: "add", label: say("panel.added"), num: true },
    { key: "change", label: say("panel.changed"), num: true },
    { key: "remove", label: say("panel.removed"), num: true },
    { key: "ticket", label: say("panel.ticket") },
  ];
  const SYNC_COLUMNS: SortColumn[] = [
    { key: "table", label: say("panel.table") },
    { key: "state", label: say("panel.state") },
    { key: "ds1", label: say("panel.ds1Rows"), num: true },
    { key: "prod", label: say("panel.prodRows"), num: true },
    { key: "checked", label: say("panel.checked"), cls: "nowrap" },
    { key: "detail", label: say("panel.detail") },
  ];
  const SPACE_COLUMNS: SortColumn[] = [
    { key: "table", label: say("panel.table") },
    { key: "size", label: say("panel.size"), num: true },
  ];
  const REQUEST_COLUMNS: SortColumn[] = [
    { key: "id", label: "#", num: true },
    { key: "what", label: say("panel.what") },
    { key: "who", label: say("panel.askedBy") },
    { key: "asked", label: say("panel.asked"), cls: "nowrap" },
    { key: "status", label: say("panel.status") },
    { key: "summary", label: say("panel.summary") },
    { key: "release", label: say("panel.release"), cls: "nowrap" },
  ];

  const SHOWS: { key: Show; label: string }[] = [
    { key: "collapsed", label: say("panel.collapsed") },
    { key: "all", label: say("panel.allReleases") },
    { key: "auto", label: say("panel.autoOnly") },
    { key: "manual", label: say("panel.manualOnly") },
  ];

  return { PREVIEW_COLUMNS, STEP_COLUMNS, RECENT_COLUMNS, SYNC_COLUMNS, SPACE_COLUMNS, REQUEST_COLUMNS, SHOWS };
}

const first = (v: string | string[] | undefined) => (Array.isArray(v) ? v[0] : v);
const parseShow = (v: string | string[] | undefined): Show => {
  const x = first(v);
  return x === "all" || x === "auto" || x === "manual" ? x : "collapsed";
};

const keys = (c: SortColumn[]) => c.map((x) => x.key);
const num = (fmt: Speaker["fmt"], n: number | null | undefined) => (n == null ? dash : fmt(n));

function previewRows({ say, fmt }: Speaker, r: Release): { columns: SortColumn[]; rows: SortRow[] } {
  const { PREVIEW_COLUMNS, STEP_COLUMNS } = columnsFor(say);
  const pv = r.preview;
  if (r.kind === "ds1_step" && pv) {
    const names = Object.keys(pv.after ?? {});
    return {
      columns: STEP_COLUMNS,
      rows: names.map((n) => ({
        id: n,
        sort: { table: n, before: pv.before?.[n] ?? null, after: pv.after?.[n] ?? null },
        cells: { table: <code>{n}</code>, before: num(fmt, pv.before?.[n]), after: num(fmt, pv.after?.[n]) },
      })),
    };
  }
  return {
    columns: PREVIEW_COLUMNS,
    rows: Object.entries(pv?.tables ?? {}).map(([n, t]) => ({
      id: n,
      sort: { table: n, add: t.add, change: t.change, remove: t.remove, size: t.bytes_delta, rows: t.prod_rows },
      cells: {
        table: <code>{n}</code>, add: num(fmt, t.add), change: num(fmt, t.change), remove: num(fmt, t.remove),
        size: bytesLabel(t.bytes_delta, fmt), rows: num(fmt, t.prod_rows),
      },
    })),
  };
}

/** Where a release writes: DS1 for a DS1 step, Turso for a Turso publish, production for the rest. */
const writesTo = (r: Release): DbKey => releaseTarget(r);

const kindLabel = (say: Speaker["say"], kind: string) => (kind === "ds1_step" ? say("panel.step") : kind === "daily_scores" ? say("panel.daily") : kind);

function AutoNote({ sp, r, paused }: { sp: Speaker; r: Release; paused: boolean }) {
  const { say, plural } = sp;
  const a = r.preview?.auto;
  if (!a || (r.kind !== "daily_scores" && a.eligible)) return null;
  if (r.held_at) return <p className="note"><Rich text={say("panel.held", { who: r.held_by ?? "" })} parts={{ at: when(r.held_at) }} /></p>;
  if (a.eligible) {
    return (
      <p className="note">
        {say("panel.eligible", { games: plural("count.games", a.games ?? 0) })}{" "}
        {paused ? say("panel.paused") : <><Rich text={say("panel.automatic")} parts={{ at: when(autoApproveAt(r.created_at, a.hold_minutes)) }} /></>}
      </p>
    );
  }
  return (
    <>
      <p className="note">{say("panel.manual")}</p>
      <ul className="note">{a.reasons.map((x) => <li key={x}>{x}</li>)}</ul>
    </>
  );
}

/** The tables an approval changes, for the confirmation dialog. */
function approvalSummary({ fmt }: Speaker, r: Release) {
  const pv = r.preview;
  if (r.kind === "ds1_step" && pv) {
    const rows = Object.keys(pv.after ?? {}).map((n) => ({ table: n, before: pv.before?.[n] ?? null, after: pv.after?.[n] ?? null }));
    return <ConfirmSummary rows={rows} step file={pv.file ?? undefined} />;
  }
  const entries = Object.entries(pv?.tables ?? {});
  const rows = entries.map(([n, x]) => ({ table: n, add: x.add, change: x.change, remove: x.remove }));
  const bytes = entries.reduce((sum, [, x]) => sum + x.bytes_delta, 0);
  return <ConfirmSummary rows={rows} size={rows.length ? bytesLabel(bytes, fmt) : undefined} />;
}

function PendingCard({ sp, r, query, paused }: { sp: Speaker; r: Release; query: Query; paused: boolean }) {
  const { say } = sp;
  const blockers = r.preview?.blockers ?? [];
  const warnings = r.preview?.warnings ?? [];
  const { columns, rows } = previewRows(sp, r);
  const param = `sort_r${r.id}`;
  return (
    <DecisionCard id={r.id} number={r.number} title={r.title} kind={r.kind} summary={approvalSummary(sp, r)} approveLabel={r.kind === "ds1_step" ? say("panel.approveStep") : say("panel.approve")} blocked={blockers.length > 0}
      holdable={r.kind === "daily_scores" && r.preview?.auto?.eligible === true && !r.held_at && !paused}>
      <div>
        <strong>{r.title}</strong>{" "}
        <span className="tk-badge">{kindLabel(say, r.kind)}</span> <DbChip db={writesTo(r)} />
      </div>
      <p className="note">
        <code>{r.number}</code> · {say("panel.prepared", { who: r.created_by })} · {when(r.created_at)}
        {r.ticket ? <> · {r.ticket}</> : null}
      </p>
      {r.notes ? <p>{r.notes}</p> : null}
      <AutoNote sp={sp} r={r} paused={paused} />
      {writesTo(r) === "turso" ? <p className="note">{say("panel.turso")}</p> : null}
      {r.kind === "ds1_step" && r.preview?.file ? <p className="note"><Rich text={say("panel.ds1")} parts={{ file: <code>{r.preview.file}</code> }} /></p> : null}
      {blockers.length ? (
        <ul className="dr-alert" role="alert">
          {blockers.map((b) => <li key={b}>{b}</li>)}
        </ul>
      ) : null}
      {warnings.length ? <ul className="note">{warnings.map((w) => <li key={w}>{w}</li>)}</ul> : null}
      {rows.length ? (
        <div className="scroll"><SortTable columns={columns} rows={rows} param={param} initial={parseSort(query[param], keys(columns), "table.asc")} def="table.asc" label={say("panel.preview", { number: r.number })} /></div>
      ) : null}
    </DecisionCard>
  );
}

const approvalNote = (say: Speaker["say"], by: string) => by.toLowerCase().startsWith("request:") ? " (" + say("panel.requestedBy", { who: by.slice(8) }) + ")" : isAutoApproved(by) ? " (" + say("panel.auto") + ")" : "";

function recentRow({ say, fmt }: Speaker, r: Release): SortRow {
  const t = r.result?.totals ?? {};
  return {
    id: r.id,
    sort: { number: r.number, title: r.title.toLowerCase(), status: r.status, who: r.approved_by ?? r.created_by, when: r.finished_at ?? r.created_at, add: t.add ?? null, change: t.change ?? null, remove: t.remove ?? null, ticket: r.ticket },
    cells: {
      number: <code>{r.number}</code>,
      title: <><strong>{r.title}</strong> <span className="tk-badge">{kindLabel(say, r.kind)}</span> <DbChip db={writesTo(r)} /></>,
      status: (
        <>
          <span className={`tk-badge ${tone(r.status)}`}>{statusLabel(say, r.status)}</span>
          {r.error ? <div className="note">{r.error.slice(0, 240)}</div> : null}
        </>
      ),
      who: <>{r.created_by}{r.approved_by ? <div className="note">{say("panel.approvedBy", { who: r.approved_by })}{approvalNote(say, r.approved_by)}</div> : null}</>,
      when: when(r.finished_at ?? r.created_at),
      add: num(fmt, t.add), change: num(fmt, t.change), remove: num(fmt, t.remove),
      ticket: r.ticket ?? dash,
    },
  };
}

function requestRow({ say }: Speaker, q: ScoreRequest): SortRow {
  return {
    id: q.id,
    sort: { id: q.id, what: q.kind, who: q.requested_by, asked: q.requested_at, status: q.status, summary: q.summary ?? "", release: q.release_number ?? "" },
    cells: {
      id: String(q.id),
      what: q.kind === "drift" ? say("panel.driftCheck") : q.kind === "live" ? say("panel.liveRefresh", { scope: describeRow(q, say) }) : q.scope || q.league ? say("panel.scoresScope", { scope: describeRow(q, say) }) : say("panel.scores"),
      who: q.requested_by,
      asked: when(q.requested_at),
      status: <span className={`tk-badge ${tone(q.status)}`}>{statusLabel(say, q.status)}</span>,
      summary: q.summary ?? (q.status === "queued" ? say("panel.runner") : q.status === "running" ? say("panel.runningNow") : dash),
      release: q.release_number ? <><code>{q.release_number}</code>{q.release_status ? <div className="note">{q.release_status}</div> : null}</> : dash,
    },
  };
}

function PendingTab({ sp, data, query, paused }: { sp: Speaker; data: Dashboard; query: Query; paused: boolean }) {
  const { say } = sp;
  return (
    <>
      <section className="section">
        <h2>{say("panel.waitingYou")}</h2>
        {data.pending.length === 0 ? <p className="note">{say("panel.nothingWaiting")}</p> : data.pending.map((r) => <PendingCard sp={sp} key={r.id} r={r} query={query} paused={paused} />)}
      </section>
      {data.approved.length ? (
        <section className="section">
          <h2>{say("panel.approvedRunning")}</h2>
          {data.approved.map((r) => (
            <p key={r.id}><code>{r.number}</code> {r.title} <span className={`tk-badge ${tone(r.status)}`}>{statusLabel(say, r.status)}</span> <DbChip db={writesTo(r)} />{r.approved_by && isAutoApproved(r.approved_by) ? <span className="note"> {say("panel.approvedBy", { who: r.approved_by })}</span> : null}</p>
          ))}
        </section>
      ) : null}
    </>
  );
}

function HistoryTab({ sp, data, query }: { sp: Speaker; data: Dashboard; query: Query }) {
  const { say } = sp;
  const { RECENT_COLUMNS, SHOWS } = columnsFor(say);
  const show = parseShow(query.show);
  const sort = parseSort(query.sort, keys(RECENT_COLUMNS), "when.desc");
  const autoSort = parseSort(query.sort_auto, keys(RECENT_COLUMNS), "when.desc");
  const isAuto = (r: Release) => matchesAutoFilter(r.kind, r.approved_by, "auto");
  const main = data.recent.filter((r) => (show === "auto" ? isAuto(r) : show === "all" ? true : !isAuto(r)));
  const folded = show === "collapsed" ? data.recent.filter(isAuto) : [];
  return (
    <section className="section">
      <h2>{say("panel.recent")}</h2>
      <p className="dr-actions" role="group" aria-label={say("panel.filter")}>
        {SHOWS.map((f) => (
          <Link key={f.key} href={f.key === "collapsed" ? "?tab=history" : `?tab=history&show=${f.key}`} className={`tk-badge ${show === f.key ? "live" : ""}`} aria-current={show === f.key ? "true" : undefined}>{f.label}</Link>
        ))}
      </p>
      {main.length === 0 ? <p className="note">{data.recent.length === 0 ? say("panel.noReleases") : say("panel.noMatches")}</p> : (
        <div className="scroll"><SortTable columns={RECENT_COLUMNS} rows={main.map((r) => recentRow(sp, r))} def="when.desc" initial={sort} label={say("panel.recent")} /></div>
      )}
      {folded.length ? (
        <details>
          <summary>{say("panel.autoDaily", { count: folded.length })}</summary>
          <div className="scroll"><SortTable columns={RECENT_COLUMNS} rows={folded.map((r) => recentRow(sp, r))} param="sort_auto" def="when.desc" initial={autoSort} label={say("panel.autoReleases")} /></div>
        </details>
      ) : null}
    </section>
  );
}

const finished = (data: Dashboard) => data.recent.map((r) => ({ number: r.number, tables: r.tables, status: r.status, finished_at: r.finished_at }));

/** What the comparison says, and when it was taken. A "differs" that a later release overtook is called out of date, not a mismatch. */
function DriftNote({ sp, data }: { sp: Speaker; data: Dashboard }) {
  const { say } = sp;
  const drift = driftState(data.sync, finished(data));
  const at = when(drift.lastChecked);
  return (
    <>
      {drift.differs.length > 0 ? (
        <p className="dr-alert" role="alert">
          <Rich text={say("panel.different", { count: drift.differs.length })} parts={{ at }} /> {drift.differs.map((d) => d.table_name).join(", ")}. {say("panel.fix")}
        </p>
      ) : null}
      {drift.outdated.length > 0 ? (
        <p className="note" role="status">
          {say("panel.outdated", { count: drift.outdated.length, tables: drift.outdated.map((d) => d.table_name).join(", "), number: drift.newerRelease ?? "" })}
        </p>
      ) : null}
      {drift.lastChecked === null ? <p className="dr-alert" role="alert">{say("panel.noDrift")}</p> : drift.stale ? <p className="dr-alert" role="alert"><Rich text={say("panel.stale")} parts={{ at }} /></p> : null}
      {drift.differs.length === 0 && drift.outdated.length === 0 && drift.lastChecked !== null && !drift.stale ? <p className="note"><Rich text={say("panel.agreed")} parts={{ at }} /></p> : null}
    </>
  );
}

function DriftTab({ sp, data, query }: { sp: Speaker; data: Dashboard; query: Query }) {
  const { say, fmt } = sp;
  const { SYNC_COLUMNS, SPACE_COLUMNS } = columnsFor(say);
  const blocked = requestBlock(data.requests, data.server_now ? Date.parse(data.server_now) : undefined, data.request_cooldown_minutes, "drift", say);
  const lastDrift = data.requests.find((q) => q.kind === "drift");
  const syncSort = parseSort(query.sort_sync, keys(SYNC_COLUMNS), "state.asc");
  const spaceSort = parseSort(query.sort_space, keys(SPACE_COLUMNS), "size.desc");
  return (
    <>
      <DriftNote sp={sp} data={data} />
      <section className="section">
        <h2>{say("panel.check")} <DbChip db="production" /></h2>
        <p className="note">{say("panel.checkNote", { minutes: data.request_cooldown_minutes })}</p>
        <RequestButton kind="drift" blocked={blocked} />
        {lastDrift ? <p className="note">{say("panel.lastRequest", { id: lastDrift.id, status: statusLabel(say, lastDrift.status), summary: lastDrift.summary ?? say("panel.waitingRunner") })}</p> : null}
      </section>

      <section className="section">
        <h2>{say("panel.sync")} <DbChip db="production" /></h2>
        {data.sync.length === 0 ? <p className="note">{say("panel.noSync")}</p> : (
          <div className="scroll">
            <SortTable
              columns={SYNC_COLUMNS} param="sort_sync" def="state.asc" initial={syncSort} label={say("panel.sync")}
              rows={data.sync.map((s) => ({
                id: s.table_name,
                sort: { table: s.table_name, state: s.state === "differs" ? 0 : 1, ds1: s.ds1_rows, prod: s.prod_rows, checked: s.checked_at, detail: s.detail },
                cells: {
                  table: <code>{s.table_name}</code>,
                  state: <span className={`tk-badge ${s.state === "same" ? "done" : "stale"}`}>{statusLabel(say, s.state)}</span>,
                  ds1: num(fmt, s.ds1_rows), prod: num(fmt, s.prod_rows), checked: when(s.checked_at), detail: s.detail ?? dash,
                },
              }))}
            />
          </div>
        )}
      </section>

      <section className="section">
        <h2>{say("panel.space")} <DbChip db="production" /></h2>
        <p className="note">{say("panel.spaceNote", { size: bytesLabel(data.database_bytes, fmt) })}</p>
        <div className="scroll">
          <SortTable
            columns={SPACE_COLUMNS} param="sort_space" def="size.desc" initial={spaceSort} label={say("panel.spaceTables")}
            rows={data.space.map((s) => ({ id: s.table, sort: { table: s.table, size: s.bytes }, cells: { table: <code>{s.table}</code>, size: bytesLabel(s.bytes, fmt) } }))}
          />
        </div>
      </section>
    </>
  );
}

function SettingsTab({ sp, data, query, paused }: { sp: Speaker; data: Dashboard; query: Query; paused: boolean }) {
  const { say } = sp;
  const { REQUEST_COLUMNS } = columnsFor(say);
  const reqSort = parseSort(query.sort_req, keys(REQUEST_COLUMNS), "id.desc");
  const blocked = requestBlock(data.requests, data.server_now ? Date.parse(data.server_now) : undefined, data.request_cooldown_minutes, "scores", say);
  return (
    <>
      <section className="section">
        <h2>{say("panel.autoApproval")} <DbChip db="production" /></h2>
        {data.auto ? (
          <>
            {paused ? (
              <p className="dr-alert" role="alert">
                <Rich text={say("panel.autoPaused", { who: data.auto?.paused_by ?? "", reason: data.auto?.reason ?? "" })} parts={{ at: when(data.auto?.paused_at) }} />
              </p>
            ) : (
              <p className="note">{say("panel.autoOn")}</p>
            )}
            <AutoSwitch paused={paused} />
          </>
        ) : <p className="note">{say("panel.autoMissing")}</p>}
      </section>

      <section className="section">
        <h2>{say("panel.scores")} <DbChip db="production" /></h2>
        <p className="note">
          {say("panel.updateNote", { minutes: data.request_cooldown_minutes })} {say("panel.leagueNote")} <Link href="/admin/ops#ops-scores">{say("panel.opsScores")}</Link>.
        </p>
        <RequestButton blocked={blocked} />
        {data.requests.length === 0 ? <p className="note">{say("panel.noRequests")}</p> : (
          <div className="scroll"><SortTable columns={REQUEST_COLUMNS} rows={data.requests.map((r) => requestRow(sp, r))} param="sort_req" def="id.desc" initial={reqSort} label={say("panel.requests")} /></div>
        )}
      </section>
    </>
  );
}

function Report({ sp, data, query, tab }: { sp: Speaker; data: Dashboard; query: Query; tab: Tab }) {
  const { say } = sp;
  const drift = driftState(data.sync, finished(data));
  const paused = data.auto?.paused === true;
  return (
    <>
      {paused && tab !== "settings" ? (
        <p className="dr-alert" role="alert">
          <Rich text={say("panel.autoPaused", { who: data.auto?.paused_by ?? "", reason: data.auto?.reason ?? "" })} parts={{ at: when(data.auto?.paused_at) }} /> <Link href="?tab=settings">{say("panel.settings")}</Link>
        </p>
      ) : null}
      {drift.differs.length > 0 && tab !== "drift" ? (
        <p className="dr-alert" role="alert">
          <Rich text={say("panel.different", { count: drift.differs.length })} parts={{ at: when(drift.lastChecked) }} /> <Link href="?tab=drift">{say("panel.drift")}</Link>
        </p>
      ) : null}
      {drift.outdated.length > 0 && drift.differs.length === 0 && tab !== "drift" ? (
        <p className="note" role="status"><Rich text={say("panel.lastComparison", { number: drift.newerRelease ?? "" })} parts={{ at: when(drift.lastChecked) }} /> <Link href="?tab=drift">{say("panel.drift")}</Link></p>
      ) : null}
      <TabMemory tab={tab} />
      {tab === "pending" ? <PendingTab sp={sp} data={data} query={query} paused={paused} /> : null}
      {tab === "history" ? <HistoryTab sp={sp} data={data} query={query} /> : null}
      {tab === "drift" ? <DriftTab sp={sp} data={data} query={query} /> : null}
      {tab === "settings" ? <SettingsTab sp={sp} data={data} query={query} paused={paused} /> : null}
    </>
  );
}

export default async function AdminDataPage({ searchParams }: { searchParams: Promise<Query> }) {
  await requireAdmin();
  const sp = await currentSpeaker();
  const { say } = sp;
  const query = await searchParams;
  const tab = parseTab(query.tab, (await cookies()).get(TAB_COOKIE)?.value);
  if (first(query.tab) !== tab) {
    // the admin shell's tab bar reads the tab from the address: send the remembered one there, keeping the rest of the query
    const params = new URLSearchParams({ tab });
    for (const [k, v] of Object.entries(query)) if (k !== "tab" && v !== undefined) for (const x of Array.isArray(v) ? v : [v]) params.append(k, x);
    redirect(`/admin/data?${params.toString()}`);
  }

  let data: Dashboard | null = null;
  let problem = "";
  const [dashboard, events] = await Promise.all([
    releaseDashboard().then((d) => ({ d }), (error: unknown) => ({ error })),
    apiHealth(),
  ]);
  if ("d" in dashboard) data = dashboard.d;
  else problem = dashboard.error instanceof ReleaseError ? dashboard.error.message : say("panel.dataError");
  const health = events ? healthLine(events, say) : null;

  return (
    <>
      <section className="head fade">
        <h1>{say("panel.dataTitle")}</h1>
        <p className="lede">{say("panel.dataLede")}</p>
        {problem ? <p className="note" role="alert">{problem}</p> : null}
        {health ? (
          <p className={health.kind === "down" ? "dr-alert" : "note"} role={health.kind === "down" ? "alert" : "status"}>
            <strong>{say("panel.apiHealth")}</strong> <Stamped text={health.text} />
          </p>
        ) : null}
      </section>
      {data ? <Report sp={sp} data={data} query={query} tab={tab} /> : null}
    </>
  );
}
