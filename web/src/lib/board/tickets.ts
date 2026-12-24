import { TICKET_KINDS, TICKET_LIMITS, TICKET_PRIORITIES, byQuickWin, isHeld, type Ticket, type TicketKind, type TicketPriority } from "@johnmorrisdotca/sumilabu-client";

/** The ticket board page's tabs, filters and address. No server code here, so a node test can load it. */
export const BOARD_TABS = ["waiting", "in-progress", "done", "all"] as const;
export type BoardTab = (typeof BOARD_TABS)[number];
export const TAB_LABEL: Record<BoardTab, string> = { waiting: "Waiting", "in-progress": "In progress", done: "Done", all: "All" };
export const KIND_LABEL: Record<TicketKind, string> = { feature: "Feature", fix: "Bug fix", chore: "Chore" };
export const TICKETS_SHOWN = 50;
export const NOTES_SHOWN = 50;

export type BoardQuery = { tab?: string; q?: string; kind?: string; priority?: string; page?: string; ticket?: string; notes?: string };
export type BoardFilters = { tab: BoardTab; q: string; kind?: TicketKind; priority?: TicketPriority | "none"; page: number };

export function boardFilters(query: BoardQuery): BoardFilters {
  const page = Number(query.page);
  return {
    tab: BOARD_TABS.find((t) => t === query.tab) ?? "waiting",
    q: (typeof query.q === "string" ? query.q : "").trim().slice(0, 100),
    kind: TICKET_KINDS.find((k) => k === query.kind),
    priority: query.priority === "none" ? "none" : TICKET_PRIORITIES.find((p) => p === query.priority),
    page: Number.isInteger(page) && page > 1 ? page : 1,
  };
}

/** A ticket id goes into the address asked of the board, so no dots or slashes. */
export const isTicketId = (id: unknown): id is string => typeof id === "string" && /^[A-Za-z0-9_-]{1,80}$/.test(id);

export function boardHref(filters: Partial<BoardFilters>, ticket?: string, notes?: number): string {
  const params = new URLSearchParams();
  if (filters.tab && filters.tab !== "waiting") params.set("tab", filters.tab);
  for (const key of ["q", "kind", "priority"] as const) if (filters[key]) params.set(key, filters[key]);
  if (filters.page && filters.page > 1) params.set("page", String(filters.page));
  if (ticket) params.set("ticket", ticket);
  if (notes) params.set("notes", String(notes));
  const query = params.toString();
  return `/admin/board${query ? `?${query}` : ""}${ticket ? "#ticket" : ""}`;
}

/** A hold that has lapsed counts as waiting; a dropped ticket is under All only. */
export function inTab(t: Ticket, tab: BoardTab, nowMs = Date.now()): boolean {
  if (tab === "all") return true;
  if (tab === "done") return t.status === "done";
  const held = t.status === "inProgress" && isHeld(t, nowMs);
  if (tab === "in-progress") return held;
  return t.status === "open" || (t.status === "inProgress" && !held);
}

export function matches(t: Ticket, { q, kind, priority }: BoardFilters): boolean {
  if (kind && t.kind !== kind) return false;
  if (priority && (priority === "none" ? t.priority !== null : t.priority !== priority)) return false;
  const text = `${t.shortId ?? ""} ${t.id} ${t.title} ${t.detail ?? ""} ${t.askedBy ?? ""} ${t.claimedBy ?? ""} ${t.releasedIn ?? ""}`.toLowerCase();
  return q.toLowerCase().split(/\s+/).every((word) => text.includes(word));
}

export function tabTickets(tickets: Ticket[], tab: BoardTab): Ticket[] {
  const rows = tickets.filter((t) => inTab(t, tab));
  return rows.sort(tab === "waiting" || tab === "in-progress" ? byQuickWin : (a, b) => b.movedAt.localeCompare(a.movedAt));
}

export function ticketState(t: Ticket): { label: string; tone: string } {
  if (t.status === "open") return { label: "Waiting", tone: "open" };
  if (t.status === "inProgress") return isHeld(t) ? { label: "In progress", tone: "live" } : { label: "Stale hold", tone: "stale" };
  return t.status === "done" ? { label: "Done", tone: "done" } : { label: "Dropped", tone: "dropped" };
}

/** The name sent to the board: the admin's display name, never an email address. It travels in a header, so Latin only. */
export function boardActor(name: string | null): string {
  const plain = (name ?? "").replace(/[^\x20-\x7e\xa0-\xff]/g, "").trim().slice(0, TICKET_LIMITS.askedBy);
  return plain && !plain.includes("@") ? plain : "SPXN admin";
}
