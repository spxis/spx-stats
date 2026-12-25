/**
 * Writes src/i18n/generated/ from the message files (`pnpm i18n`; every install, dev and build runs it): the keys as types, each language's
 * messages for the server (English where a language lacks one), and for the browser only the messages its Client Components use.
 *
 * Which those are is read from the source: every message key named in a file a Client Component imports, every key named in other files a
 * page draws from, unless it is only the argument of that file's own `say()`, and every key under a `prefix.${…}` template.
 */
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { DEFAULT_LOCALE, LOCALES } from "../src/lib/locale.ts";
import { messageFiles, nest, readFlat } from "./i18n-messages.ts";

const SRC = fileURLToPath(new URL("../src/", import.meta.url));
const OUT = join(SRC, "i18n", "generated");

const english = readFlat("en");
const keys = Object.keys(english);
const merged = Object.fromEntries(LOCALES.map((l) => [l, { ...english, ...(l === "en" ? {} : readFlat(l)) }]));

function sources(dir: string, out = new Map<string, string>()) {
  for (const name of readdirSync(dir)) {
    const at = join(dir, name);
    if (at === OUT) continue;
    if (statSync(at).isDirectory()) sources(at, out);
    else if (/\.tsx?$/.test(name)) out.set(at, readFileSync(at, "utf8"));
  }
  return out;
}
const files = sources(SRC);

function imported(from: string, spec: string): string | undefined {
  const base = spec.startsWith("@/") ? join(SRC, spec.slice(2)) : spec.startsWith(".") ? resolve(dirname(from), spec) : null;
  return base === null ? undefined : [base, `${base}.ts`, `${base}.tsx`, `${base}/index.ts`, `${base}/index.tsx`].find((c) => files.has(c));
}
const imports = new Map(
  [...files].map(([file, text]) => {
    const specs = [...text.matchAll(/^(?:import|export)\s+(type\s+)?(?:[^;'"]*?from\s+)?["']([^"']+)["']/gm)].filter((m) => !m[1]).map((m) => m[2] as string);
    specs.push(...[...text.matchAll(/import\(\s*["']([^"']+)["']\s*\)/g)].map((m) => m[1] as string));
    return [file, specs.map((s) => imported(file, s)).filter((f): f is string => f !== undefined)];
  }),
);
/** A server action a Client Component calls stays on the server. */
const isAction = (file: string) => /^\s*(?:\/\*[\s\S]*?\*\/\s*)?["']use server["']/.test(files.get(file) as string);
function closure(from: string[], browser = false): Set<string> {
  const seen = new Set<string>(), queue = [...from];
  while (queue.length) {
    const file = queue.pop() as string;
    if (seen.has(file) || (browser && isAction(file))) continue;
    seen.add(file);
    queue.push(...(imports.get(file) as string[]));
  }
  return seen;
}

const isClient = (file: string) => /^\s*(?:\/\*[\s\S]*?\*\/\s*)?["']use client["']/.test(files.get(file) as string);
const OWN_CALL = /\b(say|plural)\(\s*(?:[^()"'`]*?\?\s*(["'])[^"']*\2\s*:\s*(["'])[^"']*\3|(["'])[^"']*\4|`[^`]*`)/g;

function wordsOf(roots: string[]): string[] {
  const reached = closure(roots);
  const inBrowser = closure([...reached].filter(isClient), true);
  const used = new Set<string>();
  const leak = [...inBrowser].find((f) => /lib\/i18n\/speaker\.ts$/.test(f));
  if (leak) throw new Error(`a Client Component imports ${relative(SRC, leak)}: that would send every message to the browser`);
  const known = new Set(keys);
  for (const file of reached) {
    let text = files.get(file) as string;
    if (!inBrowser.has(file)) text = text.replace(OWN_CALL, "$1(_");
    for (const m of text.matchAll(/["'`]([a-zA-Z]\w*(?:\.[\w-]+)+)["'`]/g)) if (known.has(m[1] as string)) used.add(m[1] as string);
    for (const m of text.matchAll(/`([a-zA-Z]\w*\.(?:[\w-]+\.)*[\w-]*)\$\{/g)) for (const k of keys) if (k.startsWith(m[1] as string)) used.add(k);
  }
  return keys.filter((k) => used.has(k));
}

const under = (dir: string) => [...files.keys()].filter((f) => f.startsWith(join(SRC, dir) + "/"));
const sets = { public: wordsOf([...under("app/[locale]"), join(SRC, "app/global-error.tsx")]), signedIn: wordsOf([...under("app/[locale]"), ...under("app/(dyn)")]) };

function write(name: string, text: string) {
  const at = join(OUT, name);
  if (existsSync(at) && readFileSync(at, "utf8") === text) return;
  mkdirSync(dirname(at), { recursive: true });
  writeFileSync(at, text);
}
const HEAD = "// Written by scripts/i18n-generate.ts from web/messages/. Not kept in the repository.\n";
const id = (lang: string, i: number) => `${lang.replace(/-/g, "_")}${i}`;
const path = (lang: string, file: string) => `"${relative(OUT, fileURLToPath(new URL(`../messages/${lang}/${file}`, import.meta.url)))}"`;

const plural = keys.filter((k) => (english[k] as string).startsWith("{n, plural,"));
const union = (list: string[]) => list.map((k) => `\n  | ${JSON.stringify(k)}`).join("");
write("keys.ts", `${HEAD}export type PhraseKey =${union(keys)};\n\nexport type PluralBase =${union(plural)};\n`);

const english_ = messageFiles("en");
write("messages.ts", `${HEAD}${english_.map((f, i) => `import type ${id("en", i)} from ${path("en", f)};`).join("\n")}\n\nexport type Messages = ${english_.map((_, i) => `typeof ${id("en", i)}`).join(" & ")};\n`);

const lines = LOCALES.flatMap((l) => messageFiles(l).map((f, i) => `import ${id(l, i)} from ${path(l, f)} with { type: "json" };`));
write("server.ts", `${HEAD}${lines.join("\n")}
import type { Locale } from "../../lib/locale.ts";

type Tree = { [key: string]: string | Tree };
function merge(into: Tree, from: Tree): Tree {
  for (const [k, v] of Object.entries(from)) into[k] = typeof v === "string" ? v : merge({ ...((into[k] as Tree) ?? {}) }, v);
  return into;
}
const of = (...trees: Tree[]) => trees.reduce(merge, {});
const english = of(${english_.map((_, i) => id("en", i)).join(", ")});

/** Every message of each language, English where the language lacks one. Server code only. */
export const MESSAGES: Record<Locale, Tree> = {
${LOCALES.map((l) => `  ${JSON.stringify(l)}: ${l === "en" ? "english" : `of(english, ${messageFiles(l).map((_, i) => id(l, i)).join(", ")})`},`).join("\n")}
};
`);

for (const [set, list] of Object.entries(sets)) {
  for (const l of LOCALES) {
    write(`client/${set}.${l}.json`, `${JSON.stringify(nest(Object.fromEntries(list.map((k) => [k, (merged[l] as Record<string, string>)[k] as string]))))}\n`);
    if (set === "public" && l === DEFAULT_LOCALE) continue;
    write(`client/${set}.${l}.tsx`, `"use client";

${HEAD}import { NextIntlClientProvider } from "next-intl";
import type { ReactNode } from "react";
import messages from "./${set}.${l}.json";

export default function Messages({ children }: { children: ReactNode }) {
  return <NextIntlClientProvider locale="${l}" timeZone="UTC" messages={messages as never}>{children}</NextIntlClientProvider>;
}
`);
  }
}
/** Each language's own line offering it, for a reader whose browser asks for it: the one message of a language that pages in another carry. */
const offers = Object.fromEntries(LOCALES.map((l) => [l, readFlat(l)["language.offer"] ?? english["language.offer"]]));
write("client.ts", `"use client";

${HEAD}import dynamic from "next/dynamic";
import type { ComponentType, ReactNode } from "react";

/** Each language's browser messages are a script of their own, fetched only by a page in that language (LocaleProvider holds the public English). */
export const CLIENT_MESSAGES = {
${Object.keys(sets).map((set) => `  ${set}: {\n${LOCALES.filter((l) => set !== "public" || l !== DEFAULT_LOCALE).map((l) => `    ${JSON.stringify(l)}: dynamic(() => import("./client/${set}.${l}")),`).join("\n")}\n  },`).join("\n")}
} as { [set in "public" | "signedIn"]: Record<string, ComponentType<{ children: ReactNode }>> };

export const LANGUAGE_OFFERS: Record<string, string> = ${JSON.stringify(offers)};
`);
console.log(`messages: ${keys.length} keys; browser: ${sets.public.length} on public pages, ${sets.signedIn.length} on signed-in pages`);
