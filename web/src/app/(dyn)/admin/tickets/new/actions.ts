"use server";

import { headers } from "next/headers";
import { TICKET_KINDS, TICKET_PRIORITIES, boardFromEnv, ticketProblems } from "@johnmorrisdotca/sumilabu-client";
import { sameOrigin } from "@/lib/auth/origin";
import { NOT_CONFIRMED, isConfirmed } from "@/lib/confirm";
import { requireAdminWrite } from "@/lib/auth/user";

export type FileState = { ok: boolean; message: string } | null;

/**
 * Files a ticket on the board. Re-checks admin on the server (anyone else gets a 404), refuses a request
 * whose Origin is not this site, and validates every field again. The board token stays on the server.
 */
export async function fileTicket(_previous: FileState, form: FormData): Promise<FileState> {
  const user = await requireAdminWrite();
  if (!sameOrigin(await headers())) return { ok: false, message: "Request refused: it did not come from this site." };
  if (!isConfirmed(form)) return { ok: false, message: NOT_CONFIRMED };

  const text = (name: string) => {
    const value = form.get(name);
    return typeof value === "string" ? value : "";
  };
  const title = text("title").trim();
  const detail = text("detail").trim();
  const kind = TICKET_KINDS.find((k) => k === text("kind"));
  const priority = TICKET_PRIORITIES.find((p) => p === text("priority"));
  const askedBy = (user.name ?? "admin").replace(/[^\x20-\x7e]/g, "").trim().slice(0, 60) || "admin";

  const problems = ticketProblems({ title, detail, askedBy });
  if (!kind) problems.push("Pick a kind.");
  if (problems.length > 0 || !kind) return { ok: false, message: problems.join(" ") };

  try {
    const board = boardFromEnv("spx-stats");
    if (!board) throw new Error("no board key");
    const made = await board.create({ title, detail: detail || null, kind, askedBy }, askedBy);
    if (!made.ok) return { ok: false, message: made.problems.join(" ") };
    if (priority) await board.update(made.ticket.id, { priority }, null);
    return { ok: true, message: `Filed: ${made.ticket.title}` };
  } catch {
    return { ok: false, message: "The board did not accept the ticket. Try again in a moment." };
  }
}
