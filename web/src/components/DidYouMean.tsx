"use client";

import { useEffect, useState } from "react";
import { DidYouMeanLine } from "./DidYouMeanLine";
import { useSpeaker } from "./i18n/LocaleProvider";

/**
 * The suggestion under an empty list that is filtered in the browser. Draw it only while the list is empty: the matching code is fetched
 * then, not with the page. `names` must keep its identity while the list it came from is the same.
 */
export function DidYouMean({ q, names, onPick }: { q: string; names: readonly string[]; onPick: (word: string) => void }) {
  const { say } = useSpeaker();
  const [found, setFound] = useState<{ q: string; word: string | null }>({ q: "", word: null });
  useEffect(() => {
    let on = true;
    import("@/lib/didYouMean").then((m) => { if (on) setFound({ q, word: m.suggester(names)(q) }); }).catch(() => {});
    return () => { on = false; };
  }, [q, names]);
  if (found.q !== q || !found.word) return null;
  const word = found.word;
  return <DidYouMeanLine line={say("search.didYouMean", { name: "\u0001" })} word={word} href={`?q=${encodeURIComponent(word)}`} onPick={() => onPick(word)} />;
}
