"use client";

import { queryOptions, useQuery, useQueryClient } from "@tanstack/react-query";
import { useCallback, useMemo, useState } from "react";
import { ARCHIVE_STALE_MS, readJson } from "@/lib/clientJson";
import { resolveAt, type AtList, type AtRow } from "@/lib/allTimeLines";
import type { MoreState } from "./useMoreLines";

/**
 * Every franchise of a league's all-time table, fetched when `load` is called (the page carries only the few its first screen shows, as `head`).
 * `rows` is the head, then the rest once it has come (a franchise the head holds is not listed twice), in the order of the league's whole list.
 */
export function useAllTime(href: string, head: AtList | null, near = false) {
  const client = useQueryClient();
  const [asked, setAsked] = useState<string | null>(null);
  const options = useMemo(() => queryOptions({
    queryKey: ["json", href],
    queryFn: async ({ signal }) => {
      const body = await readJson<AtList>(href, signal);
      if (!Array.isArray(body.lines) || !Array.isArray(body.logos)) throw new Error("no lines");
      return body;
    },
    staleTime: ARCHIVE_STALE_MS,
  }), [href]);
  const query = useQuery({ ...options, enabled: near });
  const wanted = near || asked === href;
  const all = wanted ? query.data : undefined;
  const state: MoreState = !wanted ? "idle" : all ? "done" : query.isError && !query.isFetching ? "failed" : "loading";
  const load = useCallback(() => {
    setAsked(href);
    void client.fetchQuery(options).catch(() => { /* the query supplies the failed state */ });
  }, [client, href, options]);
  const rows = useMemo<AtRow[]>(() => {
    const first = head ? resolveAt(head) : [];
    if (!all) return first;
    const have = new Set(first.map((t) => t.f));
    return [...first, ...resolveAt(all).filter((t) => !have.has(t.f))].sort((a, b) => a.o - b.o);
  }, [head, all]);
  return { rows, state, load };
}
