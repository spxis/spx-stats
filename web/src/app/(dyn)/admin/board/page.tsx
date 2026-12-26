import { boardLabel } from "@/lib/board/labels";
import type { Ticket } from "@johnmorrisdotca/sumilabu-client";
import { TICKET_KINDS, TICKET_PRIORITIES } from "@johnmorrisdotca/sumilabu-client";
import type { Metadata } from "next";
import Link from "next/link";
import { DbChip } from "@/components/admin/DbChip";
import { LocalTime } from "@/components/LocalTime";
import { Pager } from "@/components/Pager";
import { requireAdmin } from "@/lib/auth/user";
import { boardFailure, connectBoard, readTicket } from "@/lib/board/server";
import { BOARD_TABS, TICKETS_SHOWN, boardActor, boardFilters, boardHref, inTab, isTicketId, matches, tabTickets, ticketState, type BoardQuery } from "@/lib/board/tickets";
import { currentSpeaker } from "@/lib/i18n/currentLocale";
import { NewTicketForm, RefreshButton } from "./BoardForms";
import { TicketPanel, notesShown } from "./TicketPanel";
import "./board.css";

/**
 * The ticket board for admins. Admin is checked on the server for every request and anyone else gets a 404. The board key is read
 * in server code only. Never cached and never polled: the board is read when the page is asked for.
 */
export const dynamic = "force-dynamic";
export const revalidate = 0;
export const fetchCache = "force-no-store";
export async function generateMetadata(): Promise<Metadata> {
  const { say } = await currentSpeaker();
  return { title: say("panel.board"), robots: { index: false, follow: false } };
}


export default async function AdminBoardPage({ searchParams }: { searchParams: Promise<BoardQuery> }) {
  const user = await requireAdmin();
  const { say, fmt } = await currentSpeaker();
  const heading = <h1>{say("panel.board")} <DbChip db="board" /></h1>;
  const query = await searchParams;
  const filters = boardFilters(query);
  const creating = query.ticket === "new";
  const ticketId = !creating && isTicketId(query.ticket) ? query.ticket : undefined;

  // null: there is no key, so the board is not connected
  let all: Ticket[] | string | null = null;
  let opened: Awaited<ReturnType<typeof readTicket>> | string | undefined;
  try {
    const board = connectBoard();
    if (board) {
      [all, opened] = await Promise.all([
        board.list().catch((error) => boardFailure(error, "read")),
        ticketId ? readTicket(board, ticketId).catch((error) => boardFailure(error, "read")) : undefined,
      ]);
    }
  } catch (error) {
    all = boardFailure(error, "read");
  }
  if (all === null) {
    return (
      <section className="head fade">
        {heading}
        <p className="note" role="status">{say("panel.unconnected")}</p>
      </section>
    );
  }

  const you = boardActor(user.name);
  const found = typeof all === "string" ? [] : all.filter((t) => matches(t, filters));
  const rows = tabTickets(found, filters.tab);
  const pages = Math.max(1, Math.ceil(rows.length / TICKETS_SHOWN));
  const page = Math.min(filters.page, pages);
  const here = { ...filters, page };
  const shownNotes = notesShown(query.notes);
  const filtered = Boolean(filters.q || filters.kind || filters.priority);

  return (
    <>
      <section className="head fade">
        {heading}
        <p className="lede">{say("panel.boardLede")}</p>
        <nav className="tk-chips" aria-label={say("panel.tickets")}>
          {BOARD_TABS.map((tab) => (
            <Link prefetch={false} key={tab} className={filters.tab === tab ? "on" : undefined} aria-current={filters.tab === tab ? "page" : undefined} href={boardHref({ ...filters, tab, page: 1 })}>
              {boardLabel(say, tab)}{typeof all === "string" ? null : <span>{found.filter((t) => inTab(t, tab)).length}</span>}
            </Link>
          ))}
        </nav>
        {/* keyed so that a tab or Clear draws the boxes again with the address's values */}
        <form key={boardHref(filters)} className="tk-filters" method="get" action="/admin/board">
          {filters.tab === "waiting" ? null : <input type="hidden" name="tab" value={filters.tab} />}
          <input type="search" name="q" defaultValue={filters.q} placeholder={say("panel.searchId")} aria-label={say("panel.searchTickets")} autoComplete="off" />
          <select name="kind" defaultValue={filters.kind ?? ""} aria-label={say("panel.kind")}>
            <option value="">{say("panel.anyKind")}</option>
            {TICKET_KINDS.map((k) => <option key={k} value={k}>{boardLabel(say, k)}</option>)}
          </select>
          <select name="priority" defaultValue={filters.priority ?? ""} aria-label={say("panel.priority")}>
            <option value="">{say("panel.anyPriority")}</option>
            {TICKET_PRIORITIES.map((p) => <option key={p} value={p}>{boardLabel(say, p)}</option>)}
            <option value="none">{say("panel.ungraded")}</option>
          </select>
          <button type="submit" className="signin-btn bd-quiet">{say("panel.search")}</button>
          {filtered ? <Link prefetch={false} href={boardHref({ tab: filters.tab })}>{say("panel.clear")}</Link> : null}
        </form>
        <div className="bd-actions">
          <RefreshButton />
          <Link prefetch={false} className="signin-btn bd-new" href={boardHref(here, "new")}>{say("panel.newTicket")}</Link>
        </div>
      </section>
      <div className="bd">
        <section className="bd-list" aria-label={boardLabel(say, filters.tab)}>
          {typeof all === "string" ? <p className="bd-error" role="alert">{all}</p> : rows.length === 0 ? (
            <p className="note">{filtered ? say("panel.noTickets") : say("panel.empty")}</p>
          ) : (
            <>
              <ul>
                {rows.slice((page - 1) * TICKETS_SHOWN, page * TICKETS_SHOWN).map((t) => {
                  const id = t.shortId ?? t.id;
                  const state = ticketState(t);
                  return (
                    <li key={t.id}>
                      <Link prefetch={false} href={boardHref(here, id)} aria-current={ticketId === id || ticketId === t.id ? "true" : undefined}>
                        <span className="bd-top"><span className="bd-id">{id}</span><span className={`tk-badge ${state.tone}`}>{boardLabel(say, state.tone)}</span></span>
                        <span className="bd-name">{t.title}</span>
                        <span className="note">
                          {[boardLabel(say, t.kind), t.priority && say("panel.field", { label: say("panel.priority"), value: boardLabel(say, t.priority) }), t.effort && say("panel.field", { label: say("panel.effort"), value: boardLabel(say, t.effort) }), t.claimedBy && t.status !== "done" && say(state.tone === "stale" ? "panel.expired" : "panel.holder", { who: t.claimedBy })].filter(Boolean).join(" · ")}
                          {" · "}{say("panel.changed")}{" "}<LocalTime iso={t.movedAt} />
                        </span>
                      </Link>
                    </li>
                  );
                })}
              </ul>
              <Pager page={page} pages={pages} href={(n) => boardHref({ ...filters, page: n })} label={say("panel.ticketPages")} say={say} fmt={fmt} />
            </>
          )}
        </section>
        <section className="bd-panel" id="ticket" aria-label={say("panel.ticket")}>
          {creating ? (
            <>
              <h2 className="bd-title">{say("panel.newTicket")}</h2>
              <NewTicketForm you={you} />
              <p><Link prefetch={false} href={boardHref(here)}>{say("panel.cancel")}</Link></p>
            </>
          ) : opened === undefined ? <p className="note">{say("panel.chooseTicket")}</p>
            : opened === null ? <p className="note">{say("panel.missingTicket")}</p>
            : typeof opened === "string" ? <p className="bd-error" role="alert">{opened}</p>
            : <TicketPanel say={say} opened={opened} shown={shownNotes} earlierHref={boardHref(here, ticketId, shownNotes + 100)} />}
        </section>
      </div>
    </>
  );
}
