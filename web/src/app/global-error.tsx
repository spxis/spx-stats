"use client";

import { useEffect, useState } from "react";
import english from "../../messages/en/shell.json";
import { effectiveLocale, isLocale, LOCALE_COOKIE_NAME, splitLocale, type Locale } from "@/lib/locale";

const shells = {
  en: async () => english,
  fr: () => import("../../messages/fr/shell.json").then((m) => m.default),
  de: () => import("../../messages/de/shell.json").then((m) => m.default),
  ja: () => import("../../messages/ja/shell.json").then((m) => m.default),
};

function errorLocale(): Locale {
  const { locale, path } = splitLocale(window.location.pathname);
  if (!/^\/(admin|me|login|invite-only|tickets)(\/|$)/.test(path)) return locale;
  const stored = document.cookie.split("; ").find((s) => s.startsWith(LOCALE_COOKIE_NAME + "="))?.split("=")[1];
  return isLocale(stored) ? stored : effectiveLocale(null, navigator.languages.join(","));
}

/** The root layout and its language provider can both be missing here. Load just the reader's shell. */
export default function GlobalError({ retry }: { error: Error & { digest?: string }; retry: () => void }) {
  const [{ locale, words }, setShell] = useState<{ locale: Locale; words: typeof english }>({ locale: "en", words: english });
  useEffect(() => {
    const locale = errorLocale();
    if (locale !== "en") void shells[locale]().then((words) => setShell({ locale, words }));
  }, []);
  return (
    <html lang={locale}>
      <body style={{ fontFamily: "system-ui, sans-serif", padding: "2rem" }}>
        <p>{words.load.failed}</p>
        <button type="button" onClick={() => retry()}>{words.load.retry}</button>
        <p>{words.footer.unofficial}</p>
      </body>
    </html>
  );
}
