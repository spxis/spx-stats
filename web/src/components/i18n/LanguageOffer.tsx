"use client";

import { usePathname } from "next/navigation";
import { useEffect, useState } from "react";
import { LANGUAGE_OFFERS } from "@/i18n/generated/client";
import { isLocale, isPagePath, LOCALE_COOKIE_NAME, localePath, splitLocale, type Locale } from "@/lib/locale";
import { useSpeaker } from "./LocaleProvider";

/** One line offering a public page in the browser's language, to a reader who has not chosen one. Nobody is sent anywhere. */
export function LanguageOffer() {
  const { locale } = useSpeaker();
  const page = usePathname();
  const [offer, setOffer] = useState<{ to: Locale; href: string } | null>(null);
  useEffect(() => {
    const to = navigator.languages.map((tag) => tag.toLowerCase().split("-")[0]).find(isLocale);
    const { pathname, search, hash } = window.location;
    const { path } = splitLocale(pathname);
    const chosen = document.cookie.split("; ").some((c) => c.startsWith(`${LOCALE_COOKIE_NAME}=`));
    // eslint-disable-next-line react-hooks/set-state-in-effect -- the browser's language is known only here
    setOffer(to && to !== locale && !chosen && isPagePath(path) ? { to, href: localePath(to, path) + search + hash } : null);
  }, [locale, page]);
  if (!offer) return null;
  return (
    <p className="langoffer">
      <a lang={offer.to} hrefLang={offer.to} href={offer.href}>{LANGUAGE_OFFERS[offer.to]}</a>
    </p>
  );
}
