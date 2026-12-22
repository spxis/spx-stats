"use client";

import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { type LiveScope, type MainLeague, estimate, estimateText, leaguesOf, sourceRow } from "@/lib/liveRequest";
import { SourcePicker, defaultSources } from "./SourcePicker";

/** What an admin pressed: the scope, where it points and the words for the title. */
export interface RefreshTarget {
  scope: LiveScope;
  league: MainLeague | null;
  day: string | null;
  game: number | null;
  title: string;
  /** Games on the page, for the estimate of a day's list. */
  games?: number;
}

/**
 * The dialog behind every "Refresh" button: the sources to read (one checkbox each, defaults ticked, forbidden ones greyed out with their terms), what
 * the request is expected to cost each source before the click, and the button. It sends one POST to /api/admin/live, which only records the request;
 * the runner next to DS1 does the fetching. Loaded when first opened, so visitors never download it.
 */
export default function LiveRefreshDialog({ target, onQueued, onClose }: { target: RefreshTarget; onQueued: (id: number) => void; onClose: () => void }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const leagues = useMemo(() => (target.scope === "game" ? (target.league ? [target.league] : null) : leaguesOf(target.league, target.scope)), [target]);
  const [ticked, setTicked] = useState<string[]>(() => defaultSources(leagues));
  const costs = useMemo(() => estimate({ scope: target.scope, league: target.league, sources: ticked }, target.games), [target, ticked]);
  const client = useQueryClient();
  const refresh = useMutation({
    mutationKey: ["request-live-refresh"],
    networkMode: "always",
    mutationFn: async (sources: string[]) => {
      let res: Response;
      try {
        res = await fetch("/api/admin/live", {
          method: "POST",
          headers: { "content-type": "application/json" },
          credentials: "same-origin",
          body: JSON.stringify({ scope: target.scope, league: target.league, day: target.day, game: target.game, sources, settle: false }),
        });
      } catch {
        throw new Error("The request did not go through. Try again.");
      }
      const body = (await res.json().catch(() => ({}))) as { ok?: boolean; id?: number; error?: string };
      if (!res.ok || !body.ok || typeof body.id !== "number") throw new Error(body.error ?? "The request was refused.");
      return body.id;
    },
    onSuccess: (id) => {
      void client.invalidateQueries({ queryKey: ["live-job", id], exact: true });
      onQueued(id);
      dialog.current?.close();
    },
  });

  useEffect(() => {
    const d = dialog.current;
    if (d && !d.open) d.showModal();
  }, []);

  function send(event: FormEvent) {
    event.preventDefault();
    if (!refresh.isPending) refresh.mutate(ticked);
  }

  return (
    <dialog ref={dialog} className="cf" aria-labelledby="live-refresh-title" onClose={onClose} onClick={(e) => { if (e.target === e.currentTarget) dialog.current?.close(); }}>
      <form className="cf-body" onSubmit={send}>
        <h2 id="live-refresh-title" className="cf-title">{target.title}</h2>
        <p>
          Asks the runner next to DS1 to read the sources you tick and update the unofficial scores (it looks for requests once a minute). The permanent
          record is not changed; the daily job settles it later.
        </p>
        <SourcePicker leagues={leagues} checked={ticked} onChange={setTicked} confirm={target.scope === "game" || target.scope === "day"} />
        <p className="note">{estimateText(costs)}</p>
        <p className="note">The NHL and CFL can only be as fresh as the Wikipedia edits. A confirm-only source is read only when you tick it under Confirm only (one game or one day): a manual request, nothing from it is saved.</p>
        {refresh.error ? <p className="dr-alert" role="alert">{refresh.error.message}</p> : null}
        <div className="cf-actions">
          <button type="button" className="signin-btn cf-cancel" onClick={() => dialog.current?.close()}>Cancel</button>
          <button type="submit" className="signin-btn cf-go" disabled={refresh.isPending || ticked.every((id) => sourceRow(id)?.confirmOnly)}>{refresh.isPending ? "Working…" : "Refresh"}</button>
        </div>
      </form>
    </dialog>
  );
}
