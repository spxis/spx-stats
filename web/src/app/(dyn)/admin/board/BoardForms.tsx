"use client";

import { TICKET_KINDS, TICKET_LIMITS, TICKET_PRIORITIES, type TicketStatus } from "@johnmorrisdotca/sumilabu-client";
import { useRouter } from "next/navigation";
import { useActionState, useState, useTransition } from "react";
import { ConfirmAction } from "@/components/ConfirmAction";
import { KIND_LABEL } from "@/lib/board/tickets";
import { addNote, fileTicket, moveTicket, type BoardState } from "./actions";

function Said({ state }: { state: BoardState }) {
  return state ? <p className={state.ok ? "note" : "bd-error"} role={state.ok ? "status" : "alert"}>{state.message}</p> : null;
}

export function RefreshButton() {
  const router = useRouter();
  const [pending, start] = useTransition();
  return <button type="button" className="signin-btn bd-quiet" disabled={pending} onClick={() => start(() => router.refresh())}>{pending ? "Refreshing…" : "Refresh"}</button>;
}

export function NewTicketForm({ you }: { you: string }) {
  const [state, action, pending] = useActionState(fileTicket, null);
  const [kind, setKind] = useState<(typeof TICKET_KINDS)[number]>("feature");
  const [priority, setPriority] = useState("");
  const [title, setTitle] = useState("");
  const [detail, setDetail] = useState("");
  return (
    <form action={action} className="ticketform">
      <label>Kind
        <select name="kind" value={kind} onChange={(e) => setKind(e.target.value as typeof kind)}>
          {TICKET_KINDS.map((k) => <option key={k} value={k}>{KIND_LABEL[k]}</option>)}
        </select>
      </label>
      <label>Title<input name="title" required minLength={TICKET_LIMITS.titleMin} maxLength={TICKET_LIMITS.title} autoComplete="off" value={title} onChange={(e) => setTitle(e.target.value)} /></label>
      <label>Detail<textarea name="detail" rows={6} maxLength={TICKET_LIMITS.detail} value={detail} onChange={(e) => setDetail(e.target.value)} /></label>
      <label>Priority
        <select name="priority" value={priority} onChange={(e) => setPriority(e.target.value)}>
          <option value="">None</option>
          {TICKET_PRIORITIES.map((p) => <option key={p} value={p}>{p}</option>)}
        </select>
      </label>
      <ConfirmAction
        kind="ticket"
        className="signin-btn"
        disabled={pending}
        details={
          <div className="cf-summary">
            <p className="note">{[KIND_LABEL[kind], priority && `priority ${priority}`, `asked by ${you}`].filter(Boolean).join(" · ")}</p>
            {detail.trim() ? <p className="bd-words">{detail.trim()}</p> : null}
          </div>
        }
      >
        {pending ? "Adding…" : "Add ticket"}
      </ConfirmAction>
      <Said state={state} />
    </form>
  );
}

type Choice = "note" | "done" | "dropped" | "open";

/** Every change is two steps: choose, then confirm in the dialog. */
export function TicketActions({ id, status }: { id: string; status: TicketStatus }) {
  const [choice, setChoice] = useState<Choice | null>(null);
  const open = status === "open" || status === "inProgress";
  const again = status === "dropped" ? "Reopen" : "Put back in Waiting";
  if (choice) return <Change key={choice} id={id} choice={choice} again={again} cancel={() => setChoice(null)} />;
  const pick = (next: Choice, label: string) => <button type="button" className="signin-btn bd-quiet" onClick={() => setChoice(next)}>{label}</button>;
  return (
    <div className="bd-actions">
      {pick("note", "Add note")}
      {open ? pick("done", "Mark done") : null}
      {open ? pick("dropped", "Drop") : null}
      {status === "inProgress" || status === "dropped" ? pick("open", again) : null}
    </div>
  );
}

function Change({ id, choice, again, cancel }: { id: string; choice: Choice; again: string; cancel: () => void }) {
  const [state, action, pending] = useActionState(choice === "note" ? addNote : moveTicket, null);
  const [text, setText] = useState("");
  const kind = choice === "note" ? "ticketNote" : choice === "done" ? "ticketDone" : choice === "dropped" ? "ticketDrop" : again === "Reopen" ? "ticketReopen" : "ticketPutBack";
  const verb = { note: "Add note", done: "Mark done", dropped: "Drop it", open: again }[choice];
  return (
    <form action={action} className="ticketform">
      <input type="hidden" name="id" value={id} />
      {choice === "note" ? null : <input type="hidden" name="to" value={choice} />}
      {choice === "note" ? (
        <label>Note<textarea name="body" rows={4} required maxLength={TICKET_LIMITS.note} value={text} onChange={(e) => setText(e.target.value)} /></label>
      ) : null}
      {choice === "done" ? (
        <label>Shipped in<input name="version" required maxLength={TICKET_LIMITS.releasedIn} autoComplete="off" placeholder="Version, commit or short note" value={text} onChange={(e) => setText(e.target.value)} /></label>
      ) : null}
      <div className="bd-actions">
        <ConfirmAction
          kind={kind}
          number={id}
          className="signin-btn"
          disabled={pending}
          details={choice === "note" ? <div className="cf-summary"><p className="bd-words">{text.trim()}</p></div> : undefined}
        >
          {pending ? "Saving…" : verb}
        </ConfirmAction>
        <button type="button" className="signin-btn bd-quiet" disabled={pending} onClick={cancel}>Cancel</button>
      </div>
      <Said state={state} />
    </form>
  );
}
