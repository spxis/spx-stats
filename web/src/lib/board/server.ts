import "server-only";
import { BoardError, boardFromEnv, type Board } from "@johnmorrisdotca/sumilabu-client";

export const NOT_CONNECTED = "The board is not connected on this server yet.";

/** Null when there is no key. The key is read here, on the server, and goes nowhere else. */
export const connectBoard = () => boardFromEnv("spx-stats", { timeoutMs: 10_000 });

/** Words for a board that failed, refused the key or did not answer. */
export function boardFailure(error: unknown, doing: "read" | "written"): string {
  // the message names the service's address, so it goes to the server's log and not to the page
  console.error(error instanceof Error ? error.message : error);
  const reason = error instanceof BoardError ? (error.status === 0 ? " (no answer)" : ` (status ${error.status})`) : "";
  return `The board could not be ${doing} just now${reason}.`;
}

export async function readTicket(board: Board, id: string) {
  const [ticket, notes] = await Promise.all([board.get(id), board.notes(id)]);
  return ticket && notes ? { ticket, notes } : null;
}
