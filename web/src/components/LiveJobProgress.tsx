"use client";

import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useEffect } from "react";
import { expireJob, liveJobQuery, updateJob, useJob } from "@/lib/liveJob";
import { isFinished, PROGRESS_GIVE_UP_MS } from "@/lib/liveScope";
import { useVisibleTab } from "./useVisibleTab";

/** The signed-in admin's one progress poller, shared by the scoreboard bar and game rows. */
export function LiveJobProgress() {
  const job = useJob();
  const id = job?.id;
  const deadline = job ? job.startedAt + PROGRESS_GIVE_UP_MS : 0;
  const active = !!job && !job.gaveUp && !isFinished(job.status);
  const visible = useVisibleTab();
  const client = useQueryClient();
  const { data } = useQuery(liveJobQuery(job, visible));

  useEffect(() => {
    if (id === undefined || !data) return;
    updateJob(id, data);
    if (isFinished(data.status)) {
      // The runner has finished writing. Keep the scoreboard's normal polling interval.
      void client.invalidateQueries({ queryKey: ["live-scores"], refetchType: "none" });
    }
  }, [client, data, id]);

  useEffect(() => {
    if (id === undefined || !active) return;
    const timer = setTimeout(() => expireJob(id), Math.max(0, deadline - Date.now()));
    return () => clearTimeout(timer);
  }, [active, deadline, id]);

  return null;
}
