/** Safari refuses more than 100 address changes in ten seconds, and throws. A dragged slider or a held key asks for more. */
const GAP_MS = 150;
const RETRY_MS = 2000;

/** A query asked for and not written yet, and the page (path and query) it was asked on. */
let waiting: { search: string; from: string; state: () => unknown } | undefined;
let timer: ReturnType<typeof setTimeout> | undefined;
let written = 0;

const here = () => location.pathname + location.search;

/** The page's query: what the address says, or what it is about to say. */
export function currentSearch(): string {
  return waiting && waiting.from === here() ? waiting.search : location.search;
}

function write(): void {
  timer = undefined;
  const next = waiting;
  // The reader went somewhere else in the meantime: that address stands.
  if (!next || next.from !== here()) { waiting = undefined; return; }
  try {
    if (next.search !== location.search) history.replaceState(next.state(), "", location.pathname + next.search + location.hash);
    written = Date.now();
    waiting = undefined;
  } catch { timer = setTimeout(write, RETRY_MS); }
}

/**
 * Puts a query in the address without adding history: at once, or a moment later when the last change was only just made, and then
 * only the newest. Whoever reads the query back asks `currentSearch`. `state` gives the history entry's state (Next ignores a change
 * that hands it its own state back).
 */
export function putSearch(search: string, state: () => unknown = () => null): void {
  waiting = { search: search === "?" ? "" : search, from: here(), state };
  if (timer !== undefined) return;
  const wait = written + GAP_MS - Date.now();
  if (wait > 0) timer = setTimeout(write, wait); else write();
}

function merged(changes: Record<string, string | null | undefined>): string {
  const q = new URLSearchParams(currentSearch());
  for (const [k, v] of Object.entries(changes)) {
    if (v == null) q.delete(k); else q.set(k, v);
  }
  const s = q.toString();
  return s ? `?${s}` : "";
}

/** Merges changes into the address without adding history. null or undefined removes a key; "" is kept (`?phase=` means all). */
export function replaceQuery(changes: Record<string, string | null | undefined>): void {
  putSearch(merged(changes));
}

/** The same merge as a link, for a navigation the server must answer (a sort the API orders). */
export function hrefWith(changes: Record<string, string | null | undefined>): string {
  return location.pathname + merged(changes);
}
