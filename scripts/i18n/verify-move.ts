// Proves the move: every text of the old phrase modules, read from the commit that still holds them, against web/messages as the site
// renders it. Run from web/ (next-intl is resolved from there): node ../scripts/i18n/verify-move.ts <commit>
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createRequire, registerHooks } from "node:module";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { pathToFileURL } from "node:url";
import { nest, plainCatalogue, readFlat } from "../../web/scripts/i18n-messages.ts";
import { PLURAL_BASES, newKey } from "./moves.ts";

const repo = new URL("../../", import.meta.url);
const commit = process.argv[2];
if (!commit) throw new Error("usage: node ../scripts/i18n/verify-move.ts <commit that holds the old modules>");
const git = (...args: string[]) => execFileSync("git", args, { cwd: repo, encoding: "utf8", maxBuffer: 1 << 26 });

const old = mkdtempSync(join(tmpdir(), "old-i18n-"));
for (const file of git("ls-tree", "-r", "--name-only", commit, "web/src/lib").trim().split("\n")) {
  mkdirSync(dirname(join(old, file)), { recursive: true });
  writeFileSync(join(old, file), git("show", `${commit}:${file}`));
}
writeFileSync(join(old, "package.json"), '{"type":"module"}');
registerHooks({
  resolve(specifier, context, next) {
    const local = specifier.startsWith("@/") ? pathToFileURL(join(old, "web/src", specifier.slice(2))).href : specifier;
    try {
      return next(local, context);
    } catch (error) {
      if (!local.startsWith(".") && !local.startsWith("file:")) throw error;
      return next(`${local}.ts`, context);
    }
  },
});
const at = (file: string) => import(pathToFileURL(join(old, "web/src/lib/i18n", file)).href);
const before: Record<string, Record<string, string>> = {
  en: (await at("phrases.constants.ts")).PHRASES,
  fr: (await at("dictionaries/fr.constants.ts")).FR,
  ja: (await at("dictionaries/ja.constants.ts")).JA,
};

const need = createRequire(new URL("web/package.json", repo));
const { createTranslator } = await import(pathToFileURL(need.resolve("next-intl")).href);

const fill = (text: string, vars: Record<string, string>) => text.replace(/\{(\w+)\}/g, (w, n: string) => vars[n] ?? w);
const names = (text: string) => [...text.matchAll(/\{(\w+)\}/g)].map((m) => m[1] as string);
const bases = PLURAL_BASES(before.en!);
const ADDED = ["language.offer"];
let failed = 0;
const fail = (line: string) => { if (++failed <= 20) console.log(line); };

for (const lang of ["en", "fr", "ja"]) {
  const texts = before[lang]!;
  const now = plainCatalogue(lang);
  // 1. The same keys, under their new names, with the same text.
  const expected = new Map(Object.entries(texts).map(([k, v]) => [newKey(k), v]));
  for (const [key, text] of expected) if (now[key] !== text) fail(`${lang} ${key}: text differs`);
  for (const key of Object.keys(now)) if (!expected.has(key) && !ADDED.includes(key)) fail(`${lang} ${key}: not in the old catalogue`);
  // 2. The same words on the page: each message rendered by next-intl as speakerWith() calls it, against the old fill(), with English
  //    where the language lacks a text.
  const messages = nest({ ...readFlat("en"), ...readFlat(lang) });
  const t = createTranslator({ locale: lang, messages, onError: (e: Error) => { throw e; } });
  const rules = new Intl.PluralRules({ en: "en-CA", fr: "fr-CA", ja: "ja-JP" }[lang]);
  const say = (key: string, vars: Record<string, string | number>) => {
    const values: Record<string, string | number> = {};
    for (const m of String(t.raw(key)).matchAll(/\{(\w+)[,}]/g)) values[m[1] as string] = `{${m[1]}}`;
    return t(key, Object.assign(values, vars));
  };
  let renders = 0;
  const check = (key: string, was: string, vars: Record<string, string | number>) => {
    renders++;
    let is: string;
    try { is = say(newKey(key), vars); } catch (e) { return fail(`${lang} ${key}: ${(e as Error).message}`); }
    if (is !== was) fail(`${lang} ${key}: ${JSON.stringify(was)} became ${JSON.stringify(is)}`);
  };
  let plurals = 0;
  for (const key of Object.keys(before.en!)) {
    const base = key.replace(/\.(one|other)$/, "");
    if (base !== key && bases.has(base)) {
      if (!key.endsWith(".one")) continue;
      plurals++;
      for (const n of [0, 1, 2, 3, 11, 21, 100, 1000, 1000000, 1.5]) {
        const form = `${base}.${rules.select(n) === "one" ? "one" : "other"}`;
        const template = texts[form] ?? before.en![form]!;
        const vars = Object.fromEntries(names(template).map((v) => [v, `V_${v}`]));
        vars.count = new Intl.NumberFormat({ en: "en-CA", fr: "fr-CA", ja: "ja-JP" }[lang]).format(n);
        check(base, fill(template, vars), { ...vars, n });
      }
    } else {
      const template = texts[key] ?? before.en![key]!;
      const vars = Object.fromEntries(names(template).map((v) => [v, `V_${v} {x} '#`]));
      check(key, fill(template, vars), vars);
      check(key, template, {});
    }
  }
  console.log(`${lang}: ${Object.keys(texts).length} old keys, ${Object.keys(now).length - ADDED.length} new, ${plurals} plural pairs, ${renders} renderings compared`);
}
rmSync(old, { recursive: true, force: true });
console.log(failed ? `FAILED: ${failed} differences` : "identical");
process.exit(failed ? 1 : 0);
