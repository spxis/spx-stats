/** The message files as the tests read them: one flat catalogue per language, plurals as `<base>.one` / `<base>.other`. */
import type { PhraseKey } from "../src/lib/i18n/phrases.constants.ts";
import { plainCatalogue } from "./i18n-messages.ts";

export const PHRASES = plainCatalogue("en") as Record<PhraseKey, string>;
export const FR = plainCatalogue("fr") as Partial<Record<PhraseKey, string>> as Record<PhraseKey, string>;
export const DE = plainCatalogue("de") as Record<PhraseKey, string>;
export const JA = plainCatalogue("ja") as Record<PhraseKey, string>;
