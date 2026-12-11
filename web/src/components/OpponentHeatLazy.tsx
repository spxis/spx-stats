"use client";

import { useQuery } from "@tanstack/react-query";
import { opponentsRestPath } from "@/lib/opponentHeatPath";
import type { OpponentHeatView } from "@/lib/opponentHeat";
import { useSpeaker } from "./i18n/LocaleProvider";
import { OpponentHeat } from "./OpponentHeat";
import { ARCHIVE_STALE_MS, readJsonField } from "@/lib/clientJson";
import { useSeen } from "./useSeen";

/**
 * The body of a team page's "Record against each opponent" section, fetched when the reader gets near it. The page carries the heading and one
 * sentence; the chart (a square for every opponent and season) and its data are one kept JSON answer per franchise. While the database view behind it
 * is missing, or the database is busy, the section says it could not load.
 */
export function OpponentHeatLazy({ teamPath }: { teamPath: string }) {
  const { say } = useSpeaker();
  const [ref, seen] = useSeen<HTMLDivElement>();
  const dataUrl = opponentsRestPath(teamPath);
  const { isError, isPending, data } = useQuery({
    queryKey: ["json", dataUrl, "view"],
    queryFn: ({ signal }) => readJsonField<OpponentHeatView>(dataUrl, "view", signal),
    enabled: seen,
    staleTime: ARCHIVE_STALE_MS,
  });
  if (data) return <OpponentHeat view={data} />;
  return (
    <div ref={ref} id="opponents" style={{ minHeight: isError || data === null ? undefined : 420 }}>
      {seen && isPending ? <p className="note" role="status">{say("load.loading")}</p> : null}
      {data === null ? <p className="note">{say("opheat.none")}</p> : null}
      {isError ? <p className="note" role="status">{say("load.failed")}</p> : null}
    </div>
  );
}
