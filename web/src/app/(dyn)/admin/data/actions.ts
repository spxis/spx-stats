"use server";

import { updateTag } from "next/cache";
import { headers } from "next/headers";
import { sameOrigin } from "@/lib/auth/origin";
import { actionSpeaker } from "@/lib/i18n/actionSpeaker";
import type { Speaker } from "@/lib/i18n/i18n";
import { isConfirmed } from "@/lib/confirm";
import { requireAdminWrite } from "@/lib/auth/user";
import { ReleaseError, decideRelease, holdRelease, pauseAutoApprovals, releaseDashboard, releaseStatus, requestDriftCheck, requestLive, requestScoreUpdate, resumeAutoApprovals } from "@/lib/releases/client";
import { refusalText } from "@/lib/liveAdmin";
import { parseLiveRequest, rawFromForm } from "@/lib/liveRequest";
import { todayUtc } from "@/lib/scores";
import { statusLabel } from "@/lib/releases/statusLabel";
import { alreadyDecided, requestBlock } from "@/lib/releases/rules";

export type DecideState = { ok: boolean; message: string } | null;

const success = (say: Speaker["say"], number: string, approve: boolean): DecideState => ({
  ok: true,
  message: say(approve ? "panel.approveDone" : "panel.rejectDone", { number }),
});

/**
 * Approve or reject one waiting release. Admin is checked on the server (anyone else gets a 404), a request whose
 * Origin is not this site is refused, and the id and the decision are validated again. The only thing this can do
 * is move a pending release to approved or rejected, through the database's narrow function.
 * Repeating a decision that already took effect (a double tap, a retry after a timeout) is reported as success.
 */
export async function decide(_previous: DecideState, form: FormData): Promise<DecideState> {
  const user = await requireAdminWrite();
  const { say } = await actionSpeaker();
  if (!sameOrigin(await headers())) return { ok: false, message: say("ops.msg.origin") };
  if (!isConfirmed(form)) return { ok: false, message: say("ops.msg.notConfirmed") };

  const rawId = form.get("id");
  const decision = form.get("decision");
  const id = typeof rawId === "string" && /^[0-9]{1,15}$/.test(rawId) ? Number(rawId) : 0;
  if (id < 1 || (decision !== "approve" && decision !== "reject")) return { ok: false, message: say("ops.msg.invalid") };
  const approve = decision === "approve";

  let refused = false;
  try {
    await decideRelease(id, approve, user.email);
  } catch {
    refused = true;
  }

  let current: { number: string; status: string } | null = null;
  try {
    current = await releaseStatus(id);
  } catch {
    if (refused) return { ok: false, message: say("panel.dbUnknownRelease") };
  }

  updateTag("admin-bar");
  if (!refused) return success(say, current?.number ?? String(id), approve);
  if (!current) return { ok: false, message: say("panel.notFound", { number: id }) };
  if (alreadyDecided(current.status, approve)) return success(say, current.number, approve);
  if (current.status === "pending") return { ok: false, message: say("panel.decisionFailed", { number: current.number }) };
  return { ok: false, message: say("panel.decisionClosed", { number: current.number, status: statusLabel(say, current.status) }) };
}

/**
 * Put a waiting auto-approvable release back for the owner. Same checks as decide: admin, Origin, a valid id. The database
 * only allows it for an eligible daily_scores release that has not started, and a repeat is reported as success.
 */
export async function hold(_previous: DecideState, form: FormData): Promise<DecideState> {
  const user = await requireAdminWrite();
  const { say } = await actionSpeaker();
  if (!sameOrigin(await headers())) return { ok: false, message: say("ops.msg.origin") };
  if (!isConfirmed(form)) return { ok: false, message: say("ops.msg.notConfirmed") };
  const rawId = form.get("id");
  const id = typeof rawId === "string" && /^[0-9]{1,15}$/.test(rawId) ? Number(rawId) : 0;
  if (id < 1) return { ok: false, message: say("ops.msg.invalid") };

  let refused = false;
  try {
    await holdRelease(id, user.email);
  } catch {
    refused = true;
  }
  let current: { number: string; status: string } | null = null;
  try {
    current = await releaseStatus(id);
  } catch {
    if (refused) return { ok: false, message: say("panel.dbUnknownRelease") };
  }
  const number = current?.number ?? String(id);
  updateTag("admin-bar");
  if (!refused) return { ok: true, message: say("panel.heldDone", { number }) };
  return { ok: false, message: current ? say("panel.heldAlready", { number, status: statusLabel(say, current.status) }) : say("panel.holdFailed", { number }) };
}

/** Pause or resume every automatic approval. Admin and Origin are checked; a pause needs a short reason. */
export async function setAutoPause(_previous: DecideState, form: FormData): Promise<DecideState> {
  const user = await requireAdminWrite();
  const { say } = await actionSpeaker();
  if (!sameOrigin(await headers())) return { ok: false, message: say("ops.msg.origin") };
  if (!isConfirmed(form)) return { ok: false, message: say("ops.msg.notConfirmed") };
  const decision = form.get("decision");
  try {
    if (decision === "pause") {
      const reason = String(form.get("reason") ?? "").trim();
      if (reason.length < 1 || reason.length > 300) return { ok: false, message: say("panel.reasonLength") };
      await pauseAutoApprovals(user.email, reason);
      updateTag("admin-bar");
      return { ok: true, message: say("panel.pausedDone") };
    }
    if (decision === "resume") {
      await resumeAutoApprovals(user.email);
      updateTag("admin-bar");
      return { ok: true, message: say("panel.resumedDone") };
    }
  } catch {
    return { ok: false, message: say("panel.dbRefused") };
  }
  return { ok: false, message: say("ops.msg.invalid") };
}

/**
 * Ask for a scores update. Admin and Origin are checked first. The database function only adds one queued row (one open
 * request at a time, about 10 minutes between requests); the runner on the NAS does the work. When it refuses, the reason is
 * worked out again from the current requests so the message is specific.
 */
export async function requestUpdate(_previous: DecideState, form: FormData): Promise<DecideState> {
  const user = await requireAdminWrite();
  const { say } = await actionSpeaker();
  if (!sameOrigin(await headers())) return { ok: false, message: say("ops.msg.origin") };
  if (!isConfirmed(form)) return { ok: false, message: say("ops.msg.notConfirmed") };
  const raw = rawFromForm(form, todayUtc());
  if (raw !== null) {
    const parsed = parseLiveRequest(raw, todayUtc(), say);
    if (!parsed.ok) return { ok: false, message: parsed.error };
    try {
      await requestLive(user.email, parsed.value);
    } catch (e) {
      return { ok: false, message: e instanceof ReleaseError && e.detail !== undefined ? refusalText(e.detail, say) : say("panel.dbRefused") };
    }
    updateTag("admin-bar");
    return { ok: true, message: parsed.value.settle ? say("panel.requestedBoth") : say("panel.requestedLive") };
  }
  try {
    await requestScoreUpdate(user.email);
  } catch {
    try {
      const data = await releaseDashboard();
      const why = requestBlock(data.requests, data.server_now ? Date.parse(data.server_now) : undefined, data.request_cooldown_minutes, "scores", say);
      if (why) return { ok: false, message: why };
    } catch {
      return { ok: false, message: say("panel.dbUnknown") };
    }
    return { ok: false, message: say("panel.dbRefused") };
  }
  updateTag("admin-bar");
  return { ok: true, message: say("panel.requested") };
}

/** "Check now" on the Drift tab: queues one drift check for the runner. Same checks and the same one-at-a-time rule as requestUpdate. */
export async function requestDrift(_previous: DecideState, form: FormData): Promise<DecideState> {
  const user = await requireAdminWrite();
  const { say } = await actionSpeaker();
  if (!sameOrigin(await headers())) return { ok: false, message: say("ops.msg.origin") };
  if (!isConfirmed(form)) return { ok: false, message: say("ops.msg.notConfirmed") };
  try {
    await requestDriftCheck(user.email);
  } catch {
    try {
      const data = await releaseDashboard();
      const why = requestBlock(data.requests, data.server_now ? Date.parse(data.server_now) : undefined, data.request_cooldown_minutes, "drift", say);
      if (why) return { ok: false, message: why };
    } catch {
      return { ok: false, message: say("panel.dbUnknown") };
    }
    return { ok: false, message: say("panel.dbRefused") };
  }
  updateTag("admin-bar");
  return { ok: true, message: say("panel.requestedDrift") };
}
