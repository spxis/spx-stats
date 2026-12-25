import "server-only";
import { cookies, headers } from "next/headers";
import { locale as routeLocale } from "next/root-params";
import { cache } from "react";
import { effectiveLocale, isLocale, LOCALE_COOKIE_NAME, localePath, type Locale } from "@/lib/locale";
import type { Speaker } from "./i18n";
import { speaker } from "./speaker";

/**
 * The language this request is answered in.
 *
 * The public pages live under `app/[locale]` and are drawn once per language, then kept (static pages): the language is a
 * segment of the route, so it costs no request data and a page can be cached. It is the language of the address (lib/locale.ts),
 * and nothing about the reader changes it.
 *
 * The signed-in pages (`app/(dyn)`: /me, /admin, /login) are drawn for each request, so they read the picker's cookie and Accept-Language
 * themselves. Asked once per request (`cache()`).
 */
export const currentLocale = cache(async (): Promise<Locale> => {
  const fromRoute = await routeLocale();
  if (isLocale(fromRoute)) return fromRoute;
  const remembered = (await cookies()).get(LOCALE_COOKIE_NAME)?.value ?? null;
  const accept = (await headers()).get("accept-language");
  return effectiveLocale(remembered, accept);
});

/** The site, ready to talk to whoever sent this request. */
export async function currentSpeaker(): Promise<Speaker> {
  return speaker(await currentLocale());
}

/** A public page's address in the reader's language, for a redirect. */
export async function readerPath(href: string): Promise<string> {
  return localePath(await currentLocale(), href);
}
