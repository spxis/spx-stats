import { isHeld, type Ticket } from "@johnmorrisdotca/sumilabu-client";

/** Who has it, in words; a lapsed hold is said to be stale, not waiting. */
export function holdLabel(t: Ticket, nowMs = Date.now()): string {
  if (!t.claimedBy) return "waiting";
  return isHeld(t, nowMs) ? `held by ${t.claimedBy}` : `stale hold: ${t.claimedBy}`;
}
