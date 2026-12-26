import english from "../../messages/en/archive.json" with { type: "json" };
import type { Speaker } from "./i18n/i18n.ts";
import type { PhraseKey } from "./i18n/phrases.constants.ts";
import { ncaafChampNote, titleGameOf } from "./postseason.ts";
import { champWords } from "./roundNames.ts";
import { parseChampionNote } from "./series.ts";

// Only an exact match can reuse a translation. A correction to the archive must never carry an old fact into another language.
const keys = new Map<string, PhraseKey>();
for (const [topic, group] of Object.entries(english.archiveNote)) {
  for (const [name, text] of Object.entries(group)) keys.set(text, ["archiveNote", topic, name].join(".") as PhraseKey);
}

type Reader = Pick<Speaker, "locale" | "say">;

export function archiveNote(sp: Reader, text: string, fr?: string | null, ja?: string | null): string {
  const key = keys.get(text);
  if (key) return sp.say(key);
  return (sp.locale === "fr" ? fr : sp.locale === "ja" ? ja : null) ?? text;
}

/** Plain notes for the trophy table. The champions table and banner still link the score and opponent when available. */
export function trophyNote(sp: Reader, text: string): string {
  if (titleGameOf(text)) return ncaafChampNote(text, sp);
  const parsed = parseChampionNote(text);
  if (!parsed) return archiveNote(sp, text);
  const { t, s } = champWords(parsed, sp);
  return t.replace("{score}", s).replace("{team}", parsed.opp);
}
