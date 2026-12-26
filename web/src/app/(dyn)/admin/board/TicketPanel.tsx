import { boardLabel } from "@/lib/board/labels";
import type { Speaker } from "@/lib/i18n/i18n";
import Link from "next/link";
import { CopyId } from "@/components/auth/CopyId";
import { LocalTime } from "@/components/LocalTime";
import type { readTicket } from "@/lib/board/server";
import { NOTES_SHOWN, ticketState } from "@/lib/board/tickets";
import { TicketActions } from "./BoardForms";
import { PlainText } from "./PlainText";

export function TicketPanel({ say, opened: { ticket, notes }, shown, earlierHref }: {
  say: Speaker["say"];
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
        <span className={`tk-badge ${state.tone}`}>{boardLabel(say, state.tone)}</span>
        <span className={`tk-badge kind-${ticket.kind}`}>{boardLabel(say, ticket.kind)}</span>
        {ticket.priority ? <span className={`tk-badge pri-${ticket.priority}`}>{say("panel.field", { label: say("panel.priority"), value: boardLabel(say, ticket.priority) })}</span> : null}
        {ticket.effort ? <span className="tk-badge">{say("panel.field", { label: say("panel.effort"), value: boardLabel(say, ticket.effort) })}</span> : null}
      </p>
      <dl className="bd-facts">
        <dt>{say("panel.heldBy")}</dt><dd>{ticket.claimedBy && ticket.status !== "done" ? say(state.tone === "stale" ? "panel.expired" : "panel.holder", { who: ticket.claimedBy }) : say("panel.nobody")}</dd>
        <dt>{say("panel.askedBy")}</dt><dd>{ticket.askedBy ?? say("panel.unknownPerson")}</dd>
        <dt>{say("panel.added")}</dt><dd><LocalTime iso={ticket.createdAt} /></dd>
        <dt>{say("panel.lastChanged")}</dt><dd><LocalTime iso={ticket.movedAt} /></dd>
        {ticket.releasedIn ? <><dt>{say("panel.shipped")}</dt><dd>{ticket.releasedIn}</dd></> : null}
      </dl>
      {ticket.detail ? <PlainText>{ticket.detail}</PlainText> : <p className="note">{say("panel.noDetail")}</p>}
      <h3 className="bd-notes-head">{say("panel.notes", { count: notes.length })}</h3>
      {earlier > 0 ? <p><Link prefetch={false} href={earlierHref}>{say("panel.earlier", { count: earlier })}</Link></p> : null}
      {notes.length === 0 ? <p className="note">{say("panel.noNotes")}</p> : (
        <ul className="bd-notes">
          {notes.slice(-shown).map((note) => (
            <li key={note.id}>
              <p className="note">{note.by ?? say("panel.unknown")}, <LocalTime iso={note.createdAt} /></p>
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
