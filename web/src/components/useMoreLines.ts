"use client";

import { queryOptions, useQuery, useQueryClient } from "@tanstack/react-query";
import { useCallback, useMemo, useState } from "react";
import { ARCHIVE_STALE_MS, readJson } from "@/lib/clientJson";

export type MoreState = "idle" | "loading" | "failed" | "done";

/**
 * The rest of a long table, fetched when the reader asks for it. The page carries the first rows of the table as plain data (`head`); the others
 * are one small JSON answer ({ lines: [...] }) from a kept address of their own, so a page nobody scrolls down costs none of them, in its markup
 * or in its payload. `body` is the whole answer once it has come (a table whose lines point into a list the answer carries reads it there). `lines` is the head, then the rest once it has come; `load` asks for it (asking twice is one request; a failed ask can be repeated).
 */
export function useMoreLines<T, B extends { lines?: T[] } = { lines?: T[] }>(href: string, head: readonly T[]) {
  const client = useQueryClient();
  const [asked, setAsked] = useState<string | null>(null);
  const options = useMemo(() => queryOptions({
    queryKey: ["json", href],
    queryFn: async ({ signal }) => {
      const body = await readJson<B>(href, signal);
      if (!Array.isArray(body.lines)) throw new Error("no lines");
      return body;
    },
    staleTime: ARCHIVE_STALE_MS,
  }), [href]);
  const query = useQuery({ ...options, enabled: false });
  const body = asked === href ? query.data ?? null : null;
  const rest = body?.lines;
  const state: MoreState = asked !== href ? "idle" : body ? "done" : query.isError && !query.isFetching ? "failed" : "loading";
  const load = useCallback(() => {
    setAsked(href);
    void client.fetchQuery(options).catch(() => { /* the query supplies the failed state */ });
  }, [client, href, options]);
  const lines = useMemo(() => (rest ? [...head, ...rest] : head), [head, rest]);
  return { lines, state, load, body };
}
