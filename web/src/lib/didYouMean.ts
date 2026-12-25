import { closest } from "@johnmorrisdotca/ludishtein";
import { fold } from "./fold.ts";

/**
 * Answers a search that found nothing with the name, or the run of words of a name ("Maple Leafs"), nearest to what was typed. `names` go best known first: of
 * two equally near, the earlier wins. Null when nothing is near enough, when the text is short or holds a digit, and when a name already
 * holds it (the search was empty for another reason).
 */
export function suggester(names: readonly string[]): (q: string) => string | null {
  const all = new Set<string>();
  for (const name of names) {
    all.add(name);
    const parts = name.split(/[\s,;()/]+/).filter(Boolean);
    for (let from = 0; from < parts.length; from++)
      for (let to = from + 1; to <= parts.length; to++) {
        const run = parts.slice(from, to).join(" ");
        if (run.length >= 4) all.add(run);
      }
  }
  const words = [...all];
  const keys = words.map(fold);
  return (q) => {
    const key = fold(q);
    if (key.length < 4 || /\d/.test(key) || keys.some((k) => k.includes(key))) return null;
    const found = closest(key, keys, key.length < 8 ? 1 : 2, { swaps: true });
    return found ? words[found.index] : null;
  };
}
