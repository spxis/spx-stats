/**
 * The message files (web/messages/<language>/<topic>.json, ICU) read as one catalogue, and the flat form the language tools and the tests work with:
 * `a.b.c` keys, a `<base>.one` / `<base>.other` pair for each ICU plural, and no ICU escaping.
 */
import { readdirSync, readFileSync } from "node:fs";

export type Tree = { [key: string]: string | Tree };

export const MESSAGES_DIR = new URL("../messages/", import.meta.url);

export const messageFiles = (lang: string): string[] => readdirSync(new URL(`${lang}/`, MESSAGES_DIR)).filter((f) => f.endsWith(".json")).sort();

/** The dotted keys of a tree, in file order. */
export function leaves(tree: Tree, prefix = "", out: [string, string][] = []): [string, string][] {
  for (const [k, v] of Object.entries(tree)) {
    if (typeof v === "string") out.push([prefix + k, v]);
    else leaves(v, `${prefix}${k}.`, out);
  }
  return out;
}

/** One language's messages by dotted key, as written in its files. */
export function readFlat(lang: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const file of messageFiles(lang)) {
    for (const [key, value] of leaves(JSON.parse(readFileSync(new URL(`${lang}/${file}`, MESSAGES_DIR), "utf8")) as Tree)) {
      if (key in out) throw new Error(`${lang}: ${key} is in two message files (${file})`);
      out[key] = value;
    }
  }
  return out;
}

export function nest(flat: Record<string, string>): Tree {
  const tree: Tree = {};
  for (const [key, value] of Object.entries(flat)) {
    const path = key.split(".");
    const last = path.pop() as string;
    let at = tree;
    for (const part of path) {
      const next = (at[part] ??= {});
      if (typeof next === "string") throw new Error(`${key}: ${part} is already a message`);
      at = next;
    }
    if (typeof at[last] === "object") throw new Error(`${key} is already a group of messages`);
    at[last] = value;
  }
  return tree;
}

/** Plain text as an ICU message: only what ICU would read as syntax is quoted; `{placeholders}` stay. */
export function escapeIcu(text: string, inPlural = false): string {
  const quoted = text.replace(/'(?=[{}<>|'#])/g, "''").replace(/<(?=[a-zA-Z/])/g, "'<'");
  return inPlural ? quoted.replace(/#/g, "'#'") : quoted;
}

export const unescapeIcu = (message: string): string => message.replace(/''|'([<#{}|])'/g, (whole, c: string | undefined) => c ?? "'");

export const pluralMessage = (one: string, other: string): string => `{n, plural, one {${escapeIcu(one, true)}} other {${escapeIcu(other, true)}}}`;

/** The two texts of a plural message written by pluralMessage(), or null for any other message. */
export function pluralForms(message: string): [string, string] | null {
  if (!message.startsWith("{n, plural, one {")) return null;
  let at = "{n, plural, one {".length;
  const block = () => {
    const from = at;
    for (let depth = 1; at < message.length; at++) {
      if (message[at] === "{" && message[at - 1] !== "'") depth++;
      else if (message[at] === "}" && message[at + 1] !== "'" && --depth === 0) return message.slice(from, at++);
    }
    throw new Error(`not a plural message: ${message}`);
  };
  const one = block();
  at += " other {".length;
  return [unescapeIcu(one), unescapeIcu(block())];
}

/** A language's messages as the flat catalogue: plurals split into their pair, ICU quoting removed. */
export function plainCatalogue(lang: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [key, message] of Object.entries(readFlat(lang))) {
    const pair = pluralForms(message);
    if (pair) [out[`${key}.one`], out[`${key}.other`]] = pair;
    else out[key] = unescapeIcu(message);
  }
  return out;
}

/** The `{placeholders}` of a plain text, sorted. */
export const placeholders = (text: string): string[] => [...text.matchAll(/\{(\w+)\}/g)].map((m) => m[1] as string).sort();
