import type { Speaker } from "../i18n/i18n";

const statusKey = {
  pending: "panel.pending", approved: "panel.approved", rejected: "panel.rejected", running: "panel.running",
  done: "panel.done", failed: "panel.failed", rolled_back: "panel.rolledBack", queued: "panel.queued",
  nothing: "panel.nothing", same: "panel.same", differs: "panel.differs",
} as const;

export function statusLabel(say: Speaker["say"], status: string) {
  const key = statusKey[status as keyof typeof statusKey];
  return key ? say(key) : status;
}
