import english from "../../messages/en/archive.json" with { type: "json" };
import history from "../../messages/en/history.json" with { type: "json" };
import records from "../../messages/en/records.json" with { type: "json" };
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

// The archive uses both spellings of centre. Its basketball terms follow the position key,
// where a forward is an ailier and a center is a pivot in French.
const positions = new Map<string, PhraseKey>();
for (const [name, word] of Object.entries(history.fact.pos)) positions.set(word, `fact.pos.${name}` as PhraseKey);
positions.set("centre", "fact.pos.center");
positions.set("placekicker", "fact.pos.kicker");
for (const name of ["center", "forward", "guard", "startingPitcher", "reliefPitcher"] as const) {
  positions.set(records.trophies.detail[name].toLowerCase(), `trophies.detail.${name}`);
}

/** One part of a player award. A position can itself be a list. Keep the entire part if any word is unfamiliar. */
function awardDetail(sp: Reader, part: string): string {
  if (part === "American League") return sp.say("trophies.detail.americanLeague");
  if (part === "National League") return sp.say("trophies.detail.nationalLeague");
  const team = /^Played for (.+)$/.exec(part);
  if (team) return sp.say("trophies.detail.playedFor", { team: team[1] });

  const words = part.split(/(, |\/)/);
  for (let i = 0; i < words.length; i += 2) {
    const key = positions.get(words[i].toLowerCase());
    if (!key) return part;
    const word = sp.say(key);
    words[i] = i > 0 && sp.locale === "fr" ? word.charAt(0).toLowerCase() + word.slice(1) : word;
  }
  const text = words.join("").replaceAll(", ", sp.locale === "ja" ? "、" : ", ");
  return text.charAt(0).toLocaleUpperCase(sp.locale) + text.slice(1);
}

/** Plain notes for the trophy table. The champions table and banner still link the score and opponent when available. */
export function trophyNote(sp: Reader, text: string): string {
  if (titleGameOf(text)) return ncaafChampNote(text, sp);
  const parsed = parseChampionNote(text);
  if (parsed) {
    const { t, s } = champWords(parsed, sp);
    return t.replace("{score}", s).replace("{team}", parsed.opp);
  }
  if (keys.has(text)) return archiveNote(sp, text);
  if (sp.locale === "en") return text;
  return text.split("; ").map((part) => awardDetail(sp, part)).join(sp.locale === "ja" ? "／" : "; ");
}
