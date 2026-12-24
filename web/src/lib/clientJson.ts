import { localePath } from "./locale.ts";

/** Kept archive rows change on releases. Share a recent answer across pages and dialogs. */
export const ARCHIVE_STALE_MS = 15 * 60_000;

export async function readJson<T>(href: string, signal: AbortSignal): Promise<T> {
  const res = await fetch(localePath(document.documentElement.lang, href), { headers: { accept: "application/json" }, signal });
  if (!res.ok) throw new Error(String(res.status));
  return res.json() as Promise<T>;
}

/** A kept rows route returns 404 when there is nothing to show for the requested item. */
export async function readJsonField<T>(href: string, field: string, signal: AbortSignal): Promise<T | null> {
  const res = await fetch(localePath(document.documentElement.lang, href), { headers: { accept: "application/json" }, signal });
  if (res.status === 404) return null;
  if (!res.ok) throw new Error(String(res.status));
  const body = (await res.json()) as Record<string, T | null | undefined> | null;
  const data = body?.[field];
  if (data == null) throw new Error("no " + field);
  return data;
}
