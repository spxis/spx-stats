import Link from "next/link";
import { CopyId } from "@/components/auth/CopyId";
import { LocalTime } from "@/components/LocalTime";
import type { readTicket } from "@/lib/board/server";
import { holdLabel } from "@/lib/board/holdLabel";
import { KIND_LABEL, NOTES_SHOWN, ticketState } from "@/lib/board/tickets";
import { TicketActions } from "./BoardForms";
import { PlainText } from "./PlainText";

export function TicketPanel({ opened: { ticket, notes }, shown, earlierHref }: {
  opened: NonNullable<Awaited<ReturnType<typeof readTicket>>>;
  shown: number;
  earlierHref: string;
}) {
  const state = ticketState(ticket);
  const id = ticket.shortId ?? ticket.id;
  const earlier = notes.length - shown;
  return (
    <>
      <CopyId id={id} />
      <h2 className="bd-title">{ticket.title}</h2>
      <p className="bd-actions">
        <span className={`tk-badge ${state.tone}`}>{state.label}</span>
        <span className={`tk-badge kind-${ticket.kind}`}>{KIND_LABEL[ticket.kind]}</span>
        {ticket.priority ? <span className={`tk-badge pri-${ticket.priority}`}>Priority: {ticket.priority}</span> : null}
        {ticket.effort ? <span className="tk-badge">Effort: {ticket.effort}</span> : null}
      </p>
      <dl className="bd-facts">
        <dt>Held by</dt><dd>{ticket.claimedBy && ticket.status !== "done" ? holdLabel(ticket) : "Nobody"}</dd>
        <dt>Asked by</dt><dd>{ticket.askedBy ?? "Not recorded"}</dd>
        <dt>Added</dt><dd><LocalTime iso={ticket.createdAt} /></dd>
        <dt>Last changed</dt><dd><LocalTime iso={ticket.movedAt} /></dd>
        {ticket.releasedIn ? <><dt>Shipped in</dt><dd>{ticket.releasedIn}</dd></> : null}
      </dl>
      {ticket.detail ? <PlainText>{ticket.detail}</PlainText> : <p className="note">No detail.</p>}
      <h3 className="bd-notes-head">Notes ({notes.length})</h3>
      {earlier > 0 ? <p><Link prefetch={false} href={earlierHref}>Show earlier notes ({earlier} more)</Link></p> : null}
      {notes.length === 0 ? <p className="note">No notes yet.</p> : (
        <ul className="bd-notes">
          {notes.slice(-shown).map((note) => (
            <li key={note.id}>
              <p className="note">{note.by ?? "Unknown"}, <LocalTime iso={note.createdAt} /></p>
              <PlainText>{note.body}</PlainText>
            </li>
          ))}
        </ul>
      )}
      {/* a change that landed puts the choices back */}
      <TicketActions key={`${ticket.id}:${ticket.movedAt}:${notes.length}`} id={id} status={ticket.status} />
    </>
  );
}

export const notesShown = (asked: string | undefined) => Math.max(NOTES_SHOWN, Number.parseInt(asked ?? "", 10) || 0);
