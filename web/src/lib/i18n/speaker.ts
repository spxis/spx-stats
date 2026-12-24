import { createTranslator } from "next-intl";
import { MESSAGES } from "../../i18n/generated/server.ts";
import type { Locale } from "../locale.ts";
import { speakerWith, type Speaker, type Translator } from "./i18n.ts";

const speakers = new Map<Locale, Speaker>();

/** The site talking to a reader in `locale`, for server code. Not for a Client Component: this holds every message (use `useSpeaker()`). */
export function speaker(locale: Locale): Speaker {
  let s = speakers.get(locale);
  if (!s) speakers.set(locale, (s = speakerWith(locale, createTranslator({ locale, messages: MESSAGES[locale], timeZone: "UTC" }) as unknown as Translator)));
  return s;
}
