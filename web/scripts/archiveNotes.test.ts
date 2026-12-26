import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { csvLines } from "../src/lib/api/csv.ts";
import { archiveNote, trophyNote } from "../src/lib/archiveNotes.ts";
import { speaker } from "../src/lib/i18n/speaker.ts";
import { LOCALES } from "../src/lib/locale.ts";

/** The catalogue's French is typeset (a curved apostrophe, a no-break space before a colon and none before a semicolon) and has one phrase put right. */
const plain = (text: string) => text.replaceAll("’", "'").replace(/\s+([:;])/g, "$1").replace("avec la NFL pour 1970", "avec la NFL à compter de 1970");

for (const [file, field] of [["season_note", "note"], ["season_outage", "note"], ["title_not_awarded", "reason"]]) {
  test(`${file}: every seed text has a translation and the original translations are preserved`, () => {
    const [header, ...rows] = csvLines(readFileSync(new URL(`../../db/seed/${file}.csv`, import.meta.url), "utf8"));
    for (const row of rows) {
      const text = row[header.indexOf(field + "_en")];
      for (const locale of LOCALES) {
        const translated = archiveNote(speaker(locale), text);
        const existing = row[header.indexOf(field + "_" + locale)];
        if (existing) assert.equal(locale === "fr" ? plain(translated) : translated, locale === "fr" ? plain(existing) : existing, text);
        if (locale !== "en") assert.notEqual(translated, text, `${locale}: ${text}`);
      }
    }
  });
}

test("corrected or new notes retain their own text and any supplied translation", () => {
  const changed = "A lockout delayed the start of the season by a week.";
  assert.equal(archiveNote(speaker("de"), changed), changed);
  assert.equal(archiveNote(speaker("fr"), changed, "Nouvelle note"), "Nouvelle note");
});

test("championship notes retain the score, opponent and title game", () => {
  const sp = speaker("de");
  assert.match(trophyNote(sp, "Won the final 4 games to 3 against Club A"), /4.*3.*Club A|Club A.*4.*3/);
  assert.match(trophyNote(sp, "Won the national championship game (game: Rose Bowl)"), /Rose Bowl/);
  assert.notEqual(trophyNote(sp, "Champion per the season article's infobox"), "Champion per the season article's infobox");
});

test("only the visible notes travel to the browser", () => {
  for (const locale of LOCALES) {
    for (const scope of ["public", "signedIn"]) {
      const messages = JSON.parse(readFileSync(new URL(`../src/i18n/generated/client/${scope}.${locale}.json`, import.meta.url), "utf8"));
      assert.equal(messages.archiveNote, undefined);
    }
  }
});
