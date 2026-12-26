"use server";

import { TICKET_KINDS, TICKET_LIMITS, TICKET_PRIORITIES, noteProblems, ticketProblems, type Board, type Refusal } from "@johnmorrisdotca/sumilabu-client";
import { revalidatePath } from "next/cache";
import { headers } from "next/headers";
import { redirect } from "next/navigation";
import { sameOrigin } from "@/lib/auth/origin";
import { requireAdminWrite } from "@/lib/auth/user";
import { boardFailure, connectBoard } from "@/lib/board/server";
import { boardActor, boardHref, isTicketId } from "@/lib/board/tickets";
import { actionSpeaker } from "@/lib/i18n/actionSpeaker";
import { isConfirmed } from "@/lib/confirm";

export type BoardState = { ok: boolean; message: string } | null;

const fail = (message: string): BoardState => ({ ok: false, message });
/** A form sends CRLF, which would count a line break twice. */
const words = (form: FormData, name: string) => {
  const value = form.get(name);
  return typeof value === "string" ? value.replace(/\r\n/g, "\n").trim() : "";
};

/** Every action asks again who is writing (anyone else gets the 404), from where, and whether it was confirmed. */
async function writer(form: FormData): Promise<{ refused: string } | { board: Board; actor: string }> {
  const user = await requireAdminWrite();
  const { say } = await actionSpeaker();
  if (!sameOrigin(await headers())) return { refused: say("ops.msg.origin") };
  if (!isConfirmed(form)) return { refused: say("ops.msg.notConfirmed") };
  try {
    const board = connectBoard();
    return board ? { board, actor: boardActor(user.name) } : { refused: say("panel.unconnected") };
  } catch (error) {
    return { refused: boardFailure(error, "written") };
  }
}

const refusal = ({ problems }: Refusal) => fail(problems.join(" "));

export async function fileTicket(_previous: BoardState, form: FormData): Promise<BoardState> {
  const who = await writer(form);
  const { say } = await actionSpeaker();
  if ("refused" in who) return fail(who.refused);
  const { board, actor } = who;
  const title = words(form, "title");
  const detail = words(form, "detail");
  const kind = TICKET_KINDS.find((k) => k === form.get("kind"));
  const priority = TICKET_PRIORITIES.find((p) => p === form.get("priority"));
  const problems = ticketProblems({ title, detail, askedBy: actor });
  if (!kind) problems.push(say("panel.chooseKind"));
  if (problems.length > 0 || !kind) return fail(problems.join(" "));

  let id: string;
  try {
    const made = await board.create({ title, detail: detail || null, kind, askedBy: actor }, actor);
    if (!made.ok) return refusal(made);
    id = made.ticket.shortId ?? made.ticket.id;
    // the ticket is filed by now: a failed grade must not invite filing it twice
    if (priority) await board.update(id, { priority }, actor).catch((error) => boardFailure(error, "written"));
  } catch (error) {
    return fail(boardFailure(error, "written"));
  }
  revalidatePath("/admin/board");
  redirect(boardHref({}, id));
}

export async function addNote(_previous: BoardState, form: FormData): Promise<BoardState> {
  const who = await writer(form);
  const { say } = await actionSpeaker();
  if ("refused" in who) return fail(who.refused);
  const id = form.get("id");
  const body = words(form, "body");
  if (!isTicketId(id)) return fail(say("panel.missingTicket"));
  const problems = noteProblems(body);
  if (problems.length > 0) return fail(problems.join(" "));
  try {
    const added = await who.board.addNote(id, body, who.actor);
    if (!added.ok) return refusal(added);
  } catch (error) {
    return fail(boardFailure(error, "written"));
  }
  revalidatePath("/admin/board");
  return { ok: true, message: say("panel.noteAdded") };
}

export async function moveTicket(_previous: BoardState, form: FormData): Promise<BoardState> {
  const who = await writer(form);
  const { say } = await actionSpeaker();
  if ("refused" in who) return fail(who.refused);
  const id = form.get("id");
  const to = (["done", "dropped", "open"] as const).find((t) => t === form.get("to"));
  const version = words(form, "version");
  if (!isTicketId(id) || !to) return fail(say("panel.badMove"));
  if (to === "done" && (!version || version.length > TICKET_LIMITS.releasedIn)) {
    return fail(`Say what it shipped in, in at most ${TICKET_LIMITS.releasedIn} characters.`);
  }
  try {
    const moved = to === "done" ? await who.board.ship(id, { version }, who.actor) : await who.board.update(id, { status: to }, who.actor);
    if (!moved.ok) return refusal(moved);
  } catch (error) {
    return fail(boardFailure(error, "written"));
  }
  revalidatePath("/admin/board");
  return { ok: true, message: say("panel.saved") };
}
