"use client";

import { useSpeaker } from "@/components/i18n/LocaleProvider";
import { useState, type ComponentType } from "react";
import { useAccount } from "@/components/auth/Account";
import { describe, isMainLeague, showLiveControls } from "@/lib/liveScope";
import { inLiveWindow } from "@/lib/liveScores";
import { type Job, beginJob, clearJob, itemFor, useJob } from "@/lib/liveJob";
import type { RefreshTarget } from "./LiveRefreshDialog";

/**
 * The admin-only say("panel.refresh") controls of a scoreboard: the bar (this day's games, the main five, all sports) and one button per game. A scoreboard is
 * a kept page drawn once for everyone, so nothing is drawn for a visitor: each piece asks the account (learned in the browser from /api/me) and
 * returns nothing unless it is an admin's. The dialog behind the buttons is loaded only when one is pressed. A press records one request through
 * /api/admin/live; the runner next to DS1 fetches (the cost is written down in liveAdmin.ts).
 */
type DialogProps = { target: RefreshTarget; onQueued: (id: number) => void; onClose: () => void };

const today = () => new Date().toISOString().slice(0, 10);

function useRefresh() {
  const { say } = useSpeaker();
  const [target, setTarget] = useState<RefreshTarget | null>(null);
  const [Dialog, setDialog] = useState<ComponentType<DialogProps> | null>(null);
  const open = (t: RefreshTarget) => {
    setTarget(t);
    void import("./LiveRefreshDialog").then((m) => setDialog(() => m.default));   // fetched on the first press, never for a visitor
  };
  const dialog = target && Dialog ? <Dialog target={target} onClose={() => setTarget(null)} onQueued={(id) => beginJob(id, describe(target, say))} /> : null;
  return { open, dialog };
}

const outcomeText = (say: ReturnType<typeof useSpeaker>["say"], value: string) => {
  const keys = { updated: "panel.updated", unchanged: "panel.unchanged", held: "panel.heldResult", failed: "panel.failed", skipped: "panel.skipped" } as const;
  const key = keys[value as keyof typeof keys];
  return key ? say(key) : value;
};

function JobPanel({ job }: { job: Job }) {
  const { say, plural } = useSpeaker();
  const done = job.status === "done" || job.status === "nothing" || job.status === "failed";
  const headline =
    job.gaveUp ? say("panel.gaveUp")
    : job.status === "waiting" ? say("panel.runner")
    : job.status === "running" ? say("panel.runningNow")
    : job.summary ?? say("panel.finished");
  return (
    <div className="live-job" role="status">
      <p>
        <b>{say("panel.refreshLabel", { label: job.label })}</b>{" "}
        <span className={`tk-badge ${job.status === "failed" ? "stale" : done ? "ok" : ""}`}>{job.gaveUp ? say("panel.noNews") : job.status === "nothing" ? say("panel.nothing") : say(job.status === "running" ? "panel.running" : job.status === "waiting" ? "panel.waiting" : job.status === "done" ? "panel.done" : "panel.failed")}</span>
      </p>
      <p className="note">{headline}</p>
      {job.items.length ? (
        <details>
          <summary>{plural("count.games", job.items.length)}</summary>
          <ul className="live-items">
            {job.items.map(([id, outcome, why]) => <li key={id}><code>{id}</code> {outcomeText(say, outcome)}: {why}</li>)}
          </ul>
        </details>
      ) : null}
      {done || job.gaveUp ? <button type="button" className="signin-btn live-close" onClick={clearJob}>{say("panel.close")}</button> : null}
    </div>
  );
}

/** Under the heading of a scoreboard: refresh this day's games, the main five, all sports. Nothing for anyone but an admin. */
export function LiveAdminBar({ lg, day, games }: { lg: string; day: string; games: number }) {
  const { say } = useSpeaker();
  const account = useAccount();
  const job = useJob();
  const { open, dialog } = useRefresh();
  if (!showLiveControls(account)) return null;
  const inWindow = inLiveWindow(day, today());
  const main = isMainLeague(lg) ? lg : null;
  return (
    <section className="live-admin" aria-label={say("panel.liveTitle")}>
      <p className="note">{say("panel.liveIntro")}</p>
      <div className="dr-actions">
        {main ? (
          <button
            type="button" className="signin-btn" disabled={!inWindow || games === 0}
            title={inWindow ? undefined : say("panel.window")}
            onClick={() => open({ scope: "day", league: main, day, game: null, games, title: say("panel.refreshDay", { league: main.toUpperCase(), day }) })}
          >{say("panel.dayButton")}</button>
        ) : null}
        <button type="button" className="signin-btn" onClick={() => open({ scope: "main5", league: null, day: null, game: null, title: say("panel.refreshMain") })}>{say("panel.mainButton")}</button>
        <button type="button" className="signin-btn" onClick={() => open({ scope: "all", league: null, day: null, game: null, title: say("panel.refreshAll") })}>{say("panel.allButton")}</button>
      </div>
      {job ? <JobPanel job={job} /> : null}
      {dialog}
    </section>
  );
}

/** In a game's row: refresh this game, and what the current refresh did to it. Nothing for anyone but an admin. */
export function LiveGameRefresh({ id, lg, day }: { id: number; lg: string; day: string }) {
  const { say } = useSpeaker();
  const account = useAccount();
  const job = useJob();
  const { open, dialog } = useRefresh();
  if (!showLiveControls(account) || !isMainLeague(lg)) return null;
  const item = itemFor(job, id);
  return (
    <>
      <button
        type="button" className="live-refresh" title={say("panel.gameAction")}
        disabled={!inLiveWindow(day, today())}
        onClick={() => open({ scope: "game", league: lg, day: null, game: id, title: say("panel.refreshGame", { league: lg.toUpperCase() }) })}
      >{say("panel.refresh")}</button>
      {item ? <span className="live-chip" title={item[2]}>{outcomeText(say, item[1])}</span> : null}
      {dialog}
    </>
  );
}
