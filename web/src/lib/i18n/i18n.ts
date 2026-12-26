import type { Locale } from "../locale.ts";
import { formatsFor, type DateFormats } from "./formats.ts";
import type { PhraseKey, PluralBase } from "./phrases.constants.ts";

export type { PluralBase };

export type Vars = Readonly<Record<string, string | number>>;

/** The site talking to one reader: their words, their numbers, their dates. */
export interface Speaker {
  locale: Locale;
  say(key: PhraseKey, vars?: Vars): string;
  /** A counted message, by the language's own plural rule; `{count}` is filled with `n` formatted. */
  plural(base: PluralBase, n: number, vars?: Vars): string;
  fmt(n: number, digits?: number): string;
  fmt3(n: number): string;
  dt: DateFormats;
}

/**
 * Fills the `{placeholders}` a message was left holding, where the values are only known in the browser. A name nobody
 * supplied is left standing rather than blanked.
 */
export function fill(template: string, vars?: Vars): string {
  if (vars === undefined) return template;
  return template.replace(/\{(\w+)\}/g, (whole, name: string) => (Object.hasOwn(vars, name) ? String(vars[name]) : whole));
}

/** next-intl's translator, as this file uses it: the keys are checked here, by PhraseKey. */
export interface Translator {
  (key: never, values?: never): string;
  raw(key: never): unknown;
}

/**
 * next-intl's translator for one language as the site's speaker. A `{name}` nobody supplied is left standing rather than refused: it is how
 * a message hands a place for a link to `Rich`, and on the page it reads as the bug it is otherwise.
 */
export function speakerWith(locale: Locale, translator: Translator): Speaker {
  const t = translator as unknown as { (key: string, values: Vars): string; raw(key: string): unknown };
  const say = (key: PhraseKey, vars?: Vars) => {
    const raw = t.raw(key);
    const values: Record<string, string | number> = {};
    if (typeof raw === "string") for (const m of raw.matchAll(/\{(\w+)[,}]/g)) values[m[1] as string] = `{${m[1]}}`;
    return t(key, Object.assign(values, vars));
  };
  const { fmt, fmt3, dt } = formatsFor(locale);
  return {
    locale,
    say,
    plural: (base, n, vars) => say(base as string as PhraseKey, { count: fmt(n), ...vars, n }),
    fmt,
    fmt3,
    dt,
  };
}
