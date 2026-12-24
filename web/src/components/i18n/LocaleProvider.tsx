"use client";

import { useLocale, useTranslations } from "next-intl";
import { useMemo, type ReactNode } from "react";
import { CLIENT_MESSAGES } from "@/i18n/generated/client";
import { speakerWith, type Speaker, type Translator } from "@/lib/i18n/i18n";
import type { Locale } from "@/lib/locale";

/**
 * The reader's language, carried to the parts of the site drawn in the browser. Set once, in the root layout, from the same language the server
 * rendered the page with, so the markup the server sends and the markup React hydrates agree by construction.
 *
 * The browser never gets the whole catalogue: it gets one language, and of that only the messages Client Components use (the public pages'
 * set, or with `signedIn` the signed-in pages' too), as a script of its own that is kept between pages. scripts/i18n-generate.ts finds them.
 */
export function LocaleProvider({ locale, signedIn = false, children }: { locale: Locale; signedIn?: boolean; children: ReactNode }) {
  const Messages = CLIENT_MESSAGES[signedIn ? "signedIn" : "public"][locale];
  return <Messages>{children}</Messages>;
}

/** The twin of `currentSpeaker()` for a Client Component. */
export function useSpeaker(): Speaker {
  const locale = useLocale() as Locale;
  const t = useTranslations();
  return useMemo(() => speakerWith(locale, t as unknown as Translator), [locale, t]);
}
