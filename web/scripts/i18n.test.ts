import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { test } from "node:test";
import { createTranslator } from "next-intl";
import { DEFAULT_LOCALE, LOCALES } from "../src/lib/locale.ts";
import { nest, plainCatalogue, readFlat } from "./i18n-messages.ts";
import { READBACK, TODO_KEYS } from "./i18n-review.constants.ts";
import { SAME_AS_ENGLISH, SHEET_FILE, placeholders, scopedKeys, sheet } from "./i18n-sheet.ts";
import { PHRASES, FR, DE, JA } from "./catalogue.ts";

/** Run in web/: pnpm test:i18n */
const english = PHRASES as Readonly<Record<string, string>>;
const dictionaries: Record<string, Readonly<Record<string, string | undefined>>> = { French: FR, German: DE, Japanese: JA };
/** German words that are the same word as the English. */
const SAME_IN_GERMAN = new Set(["nav.teams"]);
const { found, unreadable } = scopedKeys();
const keys = found.map((f) => f.key);

test("every say() call in the About, Terms, Privacy and footer files names its phrase as a literal", () => {
  assert.deepEqual(unreadable, []);
  assert.ok(keys.length > 60, `only ${keys.length} keys found; did the files move?`);
});

test("every file that calls useSpeaker() is marked as a Client Component", () => {
  const src = new URL("../src/", import.meta.url);
  const files = readdirSync(src, { recursive: true, encoding: "utf8" }).filter((f) => /\.tsx?$/.test(f));
  const text = (f: string) => readFileSync(new URL(encodeURI(f), src), "utf8");
  const calls = files.filter((f) => /=\s*useSpeaker\(\)/.test(text(f)));
  assert.ok(calls.length > 20, `only ${calls.length} files found; was it renamed?`);
  assert.deepEqual(calls.filter((f) => !/^\s*["']use client["']/.test(text(f))), []);
});

test("every key those files use is in the English source", () => {
  assert.deepEqual(keys.filter((k) => !(k in english)), []);
});

for (const [name, dictionary] of Object.entries(dictionaries)) {
  test(`${name} has every key the About, Terms, Privacy and footer files use`, () => {
    assert.deepEqual(keys.filter((k) => !dictionary[k]), []);
  });

  test(`${name} keeps the same {placeholders} as English`, () => {
    const bad = keys.filter((k) => dictionary[k] && placeholders(dictionary[k]).join() !== placeholders(english[k] as string).join());
    assert.deepEqual(bad, []);
  });

  test(`${name} is not the English copied across`, () => {
    assert.deepEqual(keys.filter((k) => dictionary[k] === english[k] && !SAME_AS_ENGLISH.has(k) && !(name === "German" && SAME_IN_GERMAN.has(k))), []);
  });
}

// Every message of every language the site lists. A message with no translation fails here unless messages/untranslated.json names it, and
// a name that has been translated since has to come off that list.
const untranslated = JSON.parse(readFileSync(new URL("../messages/untranslated.json", import.meta.url), "utf8")) as Record<string, string[]>;
/** Messages whose translation words the sentence with other {placeholders} than the English does, as it always has. */
const OTHER_PLACEHOLDERS = new Set(["ja country.countryLede"]);
const source = readFlat("en"), plainSource = plainCatalogue("en");

for (const lang of LOCALES.filter((l) => l !== DEFAULT_LOCALE)) {
  const own = readFlat(lang);
  test(`${lang}: every message is translated or listed as not yet, and the list is current`, () => {
    assert.deepEqual(Object.keys(source).filter((k) => !(k in own)).sort(), untranslated[lang] ?? []);
  });

  test(`${lang}: no message English lacks, and every {placeholder} English has`, () => {
    assert.deepEqual(Object.keys(own).filter((k) => !(k in source)), []);
    const bad = Object.entries(plainCatalogue(lang)).filter(([k, text]) => !OTHER_PLACEHOLDERS.has(`${lang} ${k}`) && placeholders(text).join() !== placeholders(plainSource[k] as string).join());
    assert.deepEqual(bad.map(([k]) => k), []);
  });
}

test("every message of every language is one ICU can read", () => {
  for (const lang of LOCALES) {
    const t = createTranslator({ locale: lang, messages: nest(readFlat(lang)) as never, onError: (e) => { throw e; } }) as unknown as (key: string, values: Record<string, string | number>) => string;
    for (const [key, message] of Object.entries(readFlat(lang))) t(key, Object.fromEntries([...message.matchAll(/\{(\w+)[,}]/g)].map((m) => [m[1], 2])));
  }
});

test("every Japanese line on the sheet has a reading, and no reading is left over", () => {
  const listed = new Set([...keys, ...TODO_KEYS]);
  assert.deepEqual([...listed].filter((k) => !READBACK[k]), []);
  assert.deepEqual(Object.keys(READBACK).filter((k) => !listed.has(k)), []);
});

test("every reading keeps the Japanese line's {placeholders}", () => {
  const bad = Object.keys(READBACK).filter((k) => placeholders(READBACK[k] as string).join() !== placeholders(english[k] as string).join());
  assert.deepEqual(bad, []);
});

test("the review sheet on disk is the one the code makes (pnpm i18n:review)", () => {
  assert.equal(readFileSync(new URL(`../${SHEET_FILE}`, import.meta.url), "utf8"), sheet());
});
