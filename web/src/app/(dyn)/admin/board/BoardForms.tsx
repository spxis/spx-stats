"use client";

import { boardLabel } from "@/lib/board/labels";

import { TICKET_KINDS, TICKET_LIMITS, TICKET_PRIORITIES, type TicketStatus } from "@johnmorrisdotca/sumilabu-client";
import { useSpeaker } from "@/components/i18n/LocaleProvider";
import { useRouter } from "next/navigation";
import { useActionState, useState, useTransition } from "react";
import { ConfirmAction } from "@/components/ConfirmAction";
import { addNote, fileTicket, moveTicket, type BoardState } from "./actions";

function Said({ state }: { state: BoardState }) {
  return state ? <p className={state.ok ? "note" : "bd-error"} role={state.ok ? "status" : "alert"}>{state.message}</p> : null;
}

export function RefreshButton() {
  const { say } = useSpeaker();
  const router = useRouter();
  const [pending, start] = useTransition();
  return <button type="button" className="signin-btn bd-quiet" disabled={pending} onClick={() => start(() => router.refresh())}>{pending ? say("panel.refreshing") : say("panel.refresh")}</button>;
}

export function NewTicketForm({ you }: { you: string }) {
  const { say } = useSpeaker();
  const [state, action, pending] = useActionState(fileTicket, null);
  const [kind, setKind] = useState<(typeof TICKET_KINDS)[number]>("feature");
  const [priority, setPriority] = useState("");
  const [title, setTitle] = useState("");
  const [detail, setDetail] = useState("");
  return (
    <form action={action} className="ticketform">
      <label>{say("panel.kind")}
        <select name="kind" value={kind} onChange={(e) => setKind(e.target.value as typeof kind)}>
          {TICKET_KINDS.map((k) => <option key={k} value={k}>{boardLabel(say, k)}</option>)}
        </select>
      </label>
      <label>{say("panel.title")}<input name="title" required minLength={TICKET_LIMITS.titleMin} maxLength={TICKET_LIMITS.title} autoComplete="off" value={title} onChange={(e) => setTitle(e.target.value)} /></label>
      <label>{say("panel.detail")}<textarea name="detail" rows={6} maxLength={TICKET_LIMITS.detail} value={detail} onChange={(e) => setDetail(e.target.value)} /></label>
      <label>{say("panel.priority")}
        <select name="priority" value={priority} onChange={(e) => setPriority(e.target.value)}>
          <option value="">{say("panel.none")}</option>
          {TICKET_PRIORITIES.map((p) => <option key={p} value={p}>{boardLabel(say, p)}</option>)}
        </select>
      </label>
      <ConfirmAction
        kind="ticket"
        className="signin-btn"
        disabled={pending}
        details={
          <div className="cf-summary">
            <p className="note">{[boardLabel(say, kind), priority && say("panel.field", { label: say("panel.priority"), value: boardLabel(say, priority) }), say("panel.askedByName", { who: you })].filter(Boolean).join(" · ")}</p>
            {detail.trim() ? <p className="bd-words">{detail.trim()}</p> : null}
          </div>
        }
      >
        {pending ? say("panel.adding") : say("panel.addTicket")}
      </ConfirmAction>
      <Said state={state} />
    </form>
  );
}

type Choice = "note" | "done" | "dropped" | "open";

/** Every change is two steps: choose, then confirm in the dialog. */
export function TicketActions({ id, status }: { id: string; status: TicketStatus }) {
  const { say } = useSpeaker();
  const [choice, setChoice] = useState<Choice | null>(null);
  const open = status === "open" || status === "inProgress";
  const again = status === "dropped" ? say("panel.reopen") : say("panel.putBack");
  if (choice) return <Change key={choice} id={id} choice={choice} again={again} cancel={() => setChoice(null)} />;
  const pick = (next: Choice, label: string) => <button type="button" className="signin-btn bd-quiet" onClick={() => setChoice(next)}>{label}</button>;
  return (
    <div className="bd-actions">
      {pick("note", say("panel.addNote"))}
      {open ? pick("done", say("panel.markDone")) : null}
      {open ? pick("dropped", say("panel.drop")) : null}
      {status === "inProgress" || status === "dropped" ? pick("open", again) : null}
    </div>
  );
}

function Change({ id, choice, again, cancel }: { id: string; choice: Choice; again: string; cancel: () => void }) {
  const { say } = useSpeaker();
  const [state, action, pending] = useActionState(choice === "note" ? addNote : moveTicket, null);
  const [text, setText] = useState("");
  const kind = choice === "note" ? "ticketNote" : choice === "done" ? "ticketDone" : choice === "dropped" ? "ticketDrop" : again === say("panel.reopen") ? "ticketReopen" : "ticketPutBack";
  const verb = { note: say("panel.addNote"), done: say("panel.markDone"), dropped: say("panel.dropIt"), open: again }[choice];
  return (
    <form action={action} className="ticketform">
      <input type="hidden" name="id" value={id} />
      {choice === "note" ? null : <input type="hidden" name="to" value={choice} />}
      {choice === "note" ? (
        <label>{say("panel.note")}<textarea name="body" rows={4} required maxLength={TICKET_LIMITS.note} value={text} onChange={(e) => setText(e.target.value)} /></label>
      ) : null}
      {choice === "done" ? (
        <label>{say("panel.shipped")}<input name="version" required maxLength={TICKET_LIMITS.releasedIn} autoComplete="off" placeholder={say("panel.version")} value={text} onChange={(e) => setText(e.target.value)} /></label>
      ) : null}
      <div className="bd-actions">
        <ConfirmAction
          kind={kind}
          number={id}
          className="signin-btn"
          disabled={pending}
          details={choice === "note" ? <div className="cf-summary"><p className="bd-words">{text.trim()}</p></div> : undefined}
        >
          {pending ? say("panel.saving") : verb}
        </ConfirmAction>
        <button type="button" className="signin-btn bd-quiet" disabled={pending} onClick={cancel}>{say("panel.cancel")}</button>
      </div>
      <Said state={state} />
    </form>
  );
}
