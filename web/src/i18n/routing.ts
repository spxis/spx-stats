import { defineRouting } from "next-intl/routing";
import { DEFAULT_LOCALE, LOCALES } from "../lib/locale";

/** One address per language, English without a prefix, decided by the address alone. src/lib/routing.ts serves them. */
export const routing = defineRouting({
  locales: [...LOCALES],
  defaultLocale: DEFAULT_LOCALE,
  localePrefix: "as-needed",
  localeDetection: false,
  localeCookie: false,
});
