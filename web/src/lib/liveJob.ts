import { queryOptions } from "@tanstack/react-query";
import { useSyncExternalStore } from "react";
import { isFinished, PROGRESS_GIVE_UP_MS, PROGRESS_POLL_MS, type Progress } from "./liveScope.ts";

/**
 * The admin's current refresh, kept in the browser: which request it is and how it is going. One at a time (the database allows one open live
 * refresh). The scoreboard's bar and the per-game buttons both read it, so the progress stays when the admin moves to another day.
 */

export interface Job extends Progress {
  id: number;
  label: string;
  startedAt: number;
  gaveUp: boolean;
}

let job: Job | null = null;
const listeners = new Set<() => void>();

const emit = () => listeners.forEach((l) => l());
function subscribe(listener: () => void): () => void {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

export function useJob(): Job | null {
  return useSyncExternalStore(subscribe, () => job, () => null);
}

/** A request was just queued: keep its identity as the reader moves between scoreboards. */
export function beginJob(id: number, label: string): void {
  job = { id, label, status: "waiting", summary: null, items: [], startedAt: Date.now(), gaveUp: false };
  emit();
}

export function updateJob(id: number, progress: Progress): void {
  if (job?.id !== id || job.gaveUp) return;
  job = { ...job, ...progress };
  emit();
}

export function expireJob(id: number): void {
  if (job?.id !== id || isFinished(job.status)) return;
  job = { ...job, gaveUp: true };
  emit();
}

export function clearJob(): void {
  job = null;
  emit();
}

export function liveJobQuery(job: Job | null, visible: boolean) {
  const id = job?.id;
  const deadline = job ? job.startedAt + PROGRESS_GIVE_UP_MS : 0;
  const active = !!job && !job.gaveUp && !isFinished(job.status);
  return queryOptions({
    queryKey: ["live-job", id],
    queryFn: async ({ signal }) => {
      const res = await fetch(`/api/admin/live/${id}`, { cache: "no-store", credentials: "same-origin", signal });
      if (!res.ok) throw new Error(String(res.status));
      return res.json() as Promise<Progress>;
    },
    initialData: job ? { status: job.status, summary: job.summary, items: job.items } : undefined,
    initialDataUpdatedAt: job?.startedAt,
    enabled: () => active && visible && Date.now() < deadline,
    staleTime: ({ state }) => Date.now() - Math.max(state.dataUpdatedAt, state.errorUpdatedAt) < PROGRESS_POLL_MS ? "static" : 0,
    refetchInterval: ({ state }) => {
      const now = Date.now();
      if (now >= deadline || isFinished(state.data?.status ?? "waiting")) return false;
      const remaining = Math.max(state.dataUpdatedAt, state.errorUpdatedAt) + PROGRESS_POLL_MS - now;
      return remaining > 0 ? remaining : PROGRESS_POLL_MS;
    },
    refetchIntervalInBackground: false,
    refetchOnReconnect: false,
    retry: 0,
  });
}

/** What the admin reads about a game's last result in the current refresh, or null. */
export function itemFor(j: Job | null, gameId: number): [number, string, string] | null {
  return j?.items.find((x) => x[0] === gameId) ?? null;
}
