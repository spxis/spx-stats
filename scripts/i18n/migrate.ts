// One-off: moves the old phrase modules (web/src/lib/i18n/*.constants.ts) into web/messages/<language>/<topic>.json. Every text is read from
// the modules and written by the machine. `verify-move.ts` proves the result against the commit that still holds the modules.
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { PHRASES } from "../../web/src/lib/i18n/phrases.constants.ts";
import { FR } from "../../web/src/lib/i18n/dictionaries/fr.constants.ts";
import { JA } from "../../web/src/lib/i18n/dictionaries/ja.constants.ts";
import { MESSAGES_DIR, escapeIcu, nest, pluralMessage } from "../../web/scripts/i18n-messages.ts";
import { PLURAL_BASES, newKey, topicOf } from "./moves.ts";

/** Each language's own words for the line that offers it to a reader whose browser asks for it (the fr and ja lines were read by reviewers). */
const OFFER: Record<string, string> = { en: "Read this page in English", fr: "Lire cette page en français", ja: "このページを日本語で読む" };

const english = PHRASES as Readonly<Record<string, string>>;
for (const [lang, dictionary] of Object.entries({ en: english, fr: FR as Record<string, string>, ja: JA as Record<string, string> })) {
  const topics = new Map<string, Record<string, string>>();
  const put = (key: string, message: string) => {
    const topic = topicOf(key);
    if (!topics.has(topic)) topics.set(topic, {});
    topics.get(topic)![key] = message;
  };
  const bases = PLURAL_BASES(english);
  for (const key of Object.keys(english)) {
    const base = key.replace(/\.(one|other)$/, "");
    if (base !== key && bases.has(base)) {
      if (!key.endsWith(".one")) continue;
      const one = dictionary[`${base}.one`], other = dictionary[`${base}.other`];
      if (one === undefined && other === undefined) continue;
      if (one === undefined || other === undefined) throw new Error(`${lang} ${base}: only one form of the pair`);
      put(newKey(base), pluralMessage(one, other));
    } else if (dictionary[key] !== undefined) put(newKey(key), escapeIcu(dictionary[key]));
  }
  put("language.offer", OFFER[lang]!);
  const dir = new URL(`${lang}/`, MESSAGES_DIR);
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  for (const [topic, flat] of topics) writeFileSync(new URL(`${topic}.json`, dir), `${JSON.stringify(nest(flat), null, 2)}\n`);
  console.log(lang, Object.keys(dictionary).length, "keys,", topics.size, "files");
}
