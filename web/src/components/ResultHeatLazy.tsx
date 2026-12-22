"use client";

import { useQuery } from "@tanstack/react-query";
import { useMemo } from "react";
import type { PackedHeat } from "@/lib/resultHeat";
import { unpackHeat } from "@/lib/resultHeat";
import { resultsRestPath } from "@/lib/resultHeatPath";
import { ResultHeat } from "./ResultHeat";
import { useSpeaker } from "./i18n/LocaleProvider";
import { ARCHIVE_STALE_MS, readJsonField } from "@/lib/clientJson";
import { useSeen } from "./useSeen";

/**
 * The body of a team's results graph, fetched after first paint (or when the reader gets near it). The page carries
 * the heading and one sentence; the packed games are one kept JSON answer per franchise.
 */
export function ResultHeatLazy({ teamPath, lg, lock, eager = false, compact = false }: {
  teamPath: string; lg: string; lock?: "all"; eager?: boolean; compact?: boolean;
}) {
  const { say } = useSpeaker();
  const [ref, seen] = useSeen<HTMLDivElement>();
  const dataUrl = resultsRestPath(teamPath);
  const { isError, isPending, data } = useQuery({
    queryKey: ["json", dataUrl, "view"],
    queryFn: ({ signal }) => readJsonField<PackedHeat>(dataUrl, "view", signal),
    enabled: eager || seen,
    staleTime: ARCHIVE_STALE_MS,
  });
  const games = useMemo(() => (data ? unpackHeat(data) : []), [data]);
  if (data) return <ResultHeat lg={lg} games={games} lock={lock} compact={compact} />;
  return (
    <div ref={ref} className="rheat-lazy" id={eager ? undefined : "results-calendar"} style={{ minHeight: isError || data === null ? undefined : 160 }}>
      {(eager || seen) && isPending ? <p className="note" role="status">{say("load.loading")}</p> : null}
      {data === null ? <p className="note">{say("rheat.none")}</p> : null}
      {isError ? <p className="note" role="status">{say("load.failed")}</p> : null}
    </div>
  );
}
