"use client";

import { useSpeaker } from "@/components/i18n/LocaleProvider";
import { useActionState } from "react";
import { ConfirmAction } from "@/components/ConfirmAction";
import { setAutoPause, type DecideState } from "./actions";

/** The global switch for every automatic approval: say("panel.holdAll") with a reason, and Resume. Each asks for confirmation. */
export function AutoSwitch({ paused }: { paused: boolean }) {
  const { say } = useSpeaker();
  const [state, action, pending] = useActionState<DecideState, FormData>(setAutoPause, null);
  return (
    <form action={action} className="dr-actions">
      {paused ? (
        <ConfirmAction kind="resume" name="decision" value="resume" className="signin-btn" disabled={pending}>{pending ? say("panel.working") : say("panel.resume")}</ConfirmAction>
      ) : (
        <>
          <input type="text" name="reason" required maxLength={300} placeholder={say("panel.reason")} aria-label={say("panel.holdReason")} />
          <ConfirmAction kind="pause" name="decision" value="pause" className="signin-btn dr-reject" disabled={pending}>{pending ? say("panel.working") : say("panel.holdAll")}</ConfirmAction>
        </>
      )}
      {state ? <p className={state.ok ? "note" : "dr-alert"} role={state.ok ? "status" : "alert"}>{state.message}</p> : null}
    </form>
  );
}
