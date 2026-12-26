"use client";

import { useSpeaker } from "@/components/i18n/LocaleProvider";
import { useActionState } from "react";
import { ConfirmAction } from "@/components/ConfirmAction";
import { Stamped } from "@/components/LocalTime";
import { requestDrift, requestUpdate, type DecideState } from "./actions";
import { ScopePicker } from "./ScopePicker";

/**
 * say("panel.request") (Settings) or say("panel.check") (Drift): queues one request for the runner, after a confirmation. Disabled,
 * with the reason, while one is open or just ended.
 */
export function RequestButton({ kind = "scores", blocked }: { kind?: "scores" | "drift"; blocked: string | null }) {
  const { say } = useSpeaker();
  const [state, action, pending] = useActionState<DecideState, FormData>(kind === "drift" ? requestDrift : requestUpdate, null);
  return (
    <form action={action} className="dr-actions">
      <ConfirmAction kind={kind} className="signin-btn" disabled={pending || blocked !== null || state?.ok === true} details={kind === "scores" ? <ScopePicker /> : undefined}>
        {pending ? say("panel.working") : kind === "drift" ? say("panel.check") : say("panel.request")}
      </ConfirmAction>
      {blocked ? <p className="note"><Stamped text={blocked} /></p> : null}
      {state ? <p className={state.ok ? "note" : "dr-alert"} role={state.ok ? "status" : "alert"}><Stamped text={state.message} /></p> : null}
    </form>
  );
}
