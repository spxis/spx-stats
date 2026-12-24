// How the old flat keys became message keys and files. Used by migrate.ts and verify-move.ts.

/** `.one` / `.other` pairs that are counts. `rank.*` picks by the ordinal rule, so its four texts stay four messages. */
export const PLURAL_BASES = (english: Readonly<Record<string, string>>): Set<string> =>
  new Set(Object.keys(english).filter((k) => k.endsWith(".one") && `${k.slice(0, -4)}.other` in english).map((k) => k.slice(0, -4)).filter((b) => b !== "rank"));

/** A message cannot be both a text and a group of texts, so the long names and the Pro Bowl wordings got keys of their own. */
export const newKey = (key: string): string =>
  key
    .replace(/^(stat|cstat)\.(\w+)\.name$/, "$1Name.$2")
    .replace(/^h2h\.streak\.tie$/, "h2h.streakTie")
    .replace(/^allstar\.(\w+)\.proBowl$/, "allstar.$1ProBowl");

const TOPICS: Record<string, string> = {
  shell: "site sentence nav theme footer menu load error notFound search pager table range picker invite auth language sport",
  legal: "about terms privacy legal credit logos brand releases sources quality wiki",
  admin: "ops adminNav peopleAdmin asrc runs board confirm db live admin",
  soccer: "wc mls europe soccer",
  players: "player players pcmp compare spray radar resume who hero bars stat statName statgroup cstat cstatName tstat fig hr past",
  teams: "team teams lineage coaches affil roster staff flow tseason",
  venues: "venue venuesPage venuesData visits map city cities",
  games: "gm game fp cal sched scores playoffs rnd path post series",
  records: "h2h leaders cflLeaders opheat rheat outage allTime allstar trophies trophy country",
};

export const topicOf = (key: string): string => {
  const first = key.split(".")[0]!;
  return Object.entries(TOPICS).find(([, firsts]) => firsts.split(" ").includes(first))?.[0] ?? "seasons";
};
