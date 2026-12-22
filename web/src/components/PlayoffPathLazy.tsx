"use client";

import { useQuery } from "@tanstack/react-query";
import type { SeasonPathView } from "@/lib/seasonPathData";
import { useSpeaker } from "./i18n/LocaleProvider";
import { PlayoffPath } from "./PlayoffPath";
import { ARCHIVE_STALE_MS, readJsonField } from "@/lib/clientJson";
import { useSeen } from "./useSeen";

/**
 * The playoff path diagram of a season, drawn when the reader gets near it: its data (a block for every club and series and the words of each) is one
 * kept JSON answer from the season's `rows/path` address, not part of the page.
 */
export function PlayoffPathLazy({ href }: { href: string }) {
  const { say } = useSpeaker();
  const [ref, seen] = useSeen<HTMLDivElement>("700px 0px");
  const { isError, isPending, data } = useQuery({
    queryKey: ["json", href, "view"],
    queryFn: ({ signal }) => readJsonField<SeasonPathView>(href, "view", signal),
    enabled: seen,
    staleTime: ARCHIVE_STALE_MS,
  });
  if (data) return <PlayoffPath {...data} />;
  return (
    <div ref={ref} style={{ minHeight: isError ? undefined : 620 }}>
      {seen && isPending ? <p className="note" role="status">{say("sankey.loading")}</p> : null}
      {isError ? <p className="note">{say("load.failed")}</p> : null}
    </div>
  );
}
