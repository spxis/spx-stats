import type { Locale } from "../locale.ts";
import type { Speaker } from "../i18n/i18n.ts";
import type { PhraseKey } from "../i18n/phrases.constants.ts";
import type { HistoryFact } from "./types.ts";

/*
 * A fact of "Today in history" in the reader's language. The data holds each one as an English sentence of a few fixed shapes; this reads the
 * shape and says it again through the catalogue (`fact.*`), keeping proper names and using the site’s Japanese trophy names. A sentence
 * that names a person still starts with the name, so the link over its first characters holds. A shape this does not know stays in English
 * (scripts/todayHistory.test.ts reads every fact of the data, so a new shape fails there).
 */

/** The positions the data names, and the key of each. */
const POSITIONS: Record<string, string> = {
  catcher: "catcher", center: "center", "center fielder": "centerFielder", cornerback: "cornerback", defenseman: "defenseman",
  "defensive back": "defensiveBack", "defensive end": "defensiveEnd", "defensive lineman": "defensiveLineman", "defensive tackle": "defensiveTackle",
  "designated hitter": "designatedHitter", "first baseman": "firstBaseman", forward: "forward", fullback: "fullback", goaltender: "goaltender",
  infielder: "infielder", kicker: "kicker", "left fielder": "leftFielder", "left wing": "leftWing", linebacker: "linebacker",
  "offensive guard": "offensiveGuard", "offensive tackle": "offensiveTackle", outfielder: "outfielder", pitcher: "pitcher", "point guard": "pointGuard",
  "power forward": "powerForward", quarterback: "quarterback", "right fielder": "rightFielder", "right wing": "rightWing", "running back": "runningBack",
  safety: "safety", "second baseman": "secondBaseman", "shooting guard": "shootingGuard", shortstop: "shortstop", "small forward": "smallForward",
  "third baseman": "thirdBaseman", "wide receiver": "wideReceiver",
};
const HALLS: Record<string, string> = { Hockey: "hockey", Baseball: "baseball", Basketball: "basketball", "Pro Football": "football", "Canadian Football": "cfl" };
const COUNTS = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven"];
const count = (word: string): number => (/^\d+$/.test(word) ? Number(word) : COUNTS.indexOf(word.toLowerCase()));

const TEAM = new RegExp(`^(?:of )?the (.+?)(?: (${Object.keys(POSITIONS).sort((a, b) => b.length - a.length).join("|")}))?(?=$|,| and )`);
const HALL = /^(Hockey|Baseball|Basketball|Pro Football|Canadian Football) Hall of Famer(?: with (a|an|\w+|\d+)(?:-time)? (.+?) (?:titles?|winner))?$/;
const WINNER = /^(?:(\w+|\d+)-time )?(.+?) winner$/;

const AWARDS = new Map<string, PhraseKey>([
  ["Major League Baseball Most Valuable Player Award", "fact.award.mlbMvp"],
  ["Major League Baseball Rookie of the Year Award", "fact.award.mlbRookie"],
  ["Major League Baseball Manager of the Year Award", "fact.award.mlbManager"],
  ["Pro Bowl", "fact.award.proBowl"],
  ["Stanley Cup", "trophy.name.nhl"], ["Grey Cup", "trophy.name.cfl"], ["NBA Finals", "rnd.nba"],
  ["World Series", "rnd.mlb"], ["NFL Championship", "rnd.nflOld"],
  ["Larry O'Brien Championship Trophy", "fact.award.larry"],
  ["Super Bowl", "fact.award.superBowl"],
  ["Rolaids Relief Man Award", "fact.award.roLaids"],
  ["Rawlings Gold Glove Award", "fact.award.goldGlove"],
  ["Cy Young Award", "fact.award.cyYoung"],
  ["Silver Slugger Award", "fact.award.silverSlugger"],
  ["NBA Sixth Man of the Year Award", "fact.award.sixthMan"],
  ["NBA Coach of the Year Award", "fact.award.coach"],
  ["NBA Rookie of the Year Award", "fact.award.rookie"],
  ["NBA Most Improved Player Award", "fact.award.improved"],
  ["NBA Defensive Player of the Year Award", "fact.award.defence"],
  ["Annis Stukus Trophy", "fact.award.stukus"],
  ["AP NFL Most Valuable Player Award", "fact.award.nflMvp"],
  ["CFL's Most Outstanding Lineman Award", "fact.award.lineman"],
  ["AP NFL Defensive Player of the Year Award", "fact.award.nflDefence"],
  ["James Norris Memorial Trophy", "fact.award.norris"],
  ["Calder Memorial Trophy", "fact.award.calder"],
  ["Lady Byng Memorial Trophy", "fact.award.byng"],
  ["Jack Adams Award", "fact.award.adams"],
  ["Bill Masterton Memorial Trophy", "fact.award.masterton"],
  ["Vezina Trophy", "fact.award.vezina"],
  ["Hart Memorial Trophy", "fact.award.hart"],
]);

type AwardName = (name: string) => string;

/** One thing said of a person besides the team: an honour or a trade. null for one this does not know. */
function honour(awardName: AwardName, text: string, say: Speaker["say"]): string | null {
  if (text === "American baseball player") return say("fact.american");
  const hall = HALL.exec(text);
  if (hall) {
    const name = say(`fact.hall.${HALLS[hall[1]!]}` as PhraseKey);
    if (!hall[3]) return name;
    const n = hall[2] === "a" || hall[2] === "an" ? 1 : count(hall[2]!);
    return n > 0 ? say("fact.hallTitles", { hall: name, count: n, n, cup: awardName(hall[3]) }) : null;
  }
  const won = WINNER.exec(text);
  if (!won) return null;
  if (!won[1]) return say("fact.winner", { award: awardName(won[2]!) });
  const n = count(won[1]);
  return n > 0 ? say("fact.winnerTimes", { award: awardName(won[2]!), count: n }) : null;
}

/** What stands between a name and "was born" or "died": the team and position, then honours. */
function details(awardName: AwardName, text: string, say: Speaker["say"]): string | null {
  const parts: string[] = [];
  let rest = text;
  const team = TEAM.exec(rest);
  if (team) {
    const position = team[2] ? say(`fact.pos.${POSITIONS[team[2]]}` as PhraseKey) : null;
    parts.push(position ? say("fact.teamPosition", { team: team[1]!, position }) : team[1]!);
    rest = rest.slice(team[0].length).replace(/^(?:, | and )/, "");
  }
  for (const piece of rest ? rest.split(/, | and /) : []) {
    const said = honour(awardName, piece, say);
    if (said === null) return null;
    parts.push(said);
  }
  return parts.length ? parts.reduce((a, b) => say("fact.join", { a, b })) : null;
}

/** A birth or a death: "Name, the Team position and Honour, was born (died 1971)." */
function life(awardName: AwardName, body: string, born: boolean, extra: string | undefined, say: Speaker["say"]): string | null {
  const m = /^([^,]+(?:, (?:Jr\.|Sr\.))?)(?:, (.+?))?,?$/.exec(body);
  if (!m) return null;
  const name = m[1]!, said = m[2] ? details(awardName, m[2], say) : "";
  if (said === null) return null;
  const v = { name, details: said, year: extra ?? "", age: extra ?? "" };
  if (born) return extra ? (said ? say("fact.bornWhoDied", v) : say("fact.bornDied", v)) : said ? say("fact.bornWho", v) : say("fact.born", v);
  return extra ? (said ? say("fact.diedWhoAged", v) : say("fact.diedAged", v)) : said ? say("fact.diedWho", v) : say("fact.died", v);
}

function game(t: string, say: Speaker["say"]): string | null {
  const m = /^(.+?) beat (.+?) (\d+–\d+)(, playoffs)?\.$/.exec(t);
  return m ? say(m[4] ? "fact.gamePlayoffs" : "fact.game", { winner: m[1]!, loser: m[2]!, score: m[3]! }) : null;
}

function allStar(awardName: AwardName, t: string, say: Speaker["say"]): string | null {
  const m = /^The (?:(\w+) All-Star Game|(Pro Bowl)) was played(?: at (.+?))?(?:; (.+?) beat (.+?) (\d+–\d+)( in overtime| in a shootout)?)?\.$/.exec(t);
  if (!m) return null;
  const [, league, bowl, venue, winner, loser, score, how] = m;
  const game = bowl ? awardName(bowl) : say("fact.allStarName", { league: league! });
  const at = venue ? say("fact.at", { venue }) : "";
  if (!winner) return say("fact.allStar", { game, at });
  const v = { winner, loser: loser!, score: score! };
  const result = how === " in overtime" ? say("fact.resultOvertime", v) : how ? say("fact.resultShootout", v) : say("fact.result", v);
  return say("fact.allStarResult", { game, at, result });
}

function final(awardName: AwardName, t: string, say: Speaker["say"]): string | null {
  const at = (venue: string | undefined) => (venue ? say("fact.at", { venue }) : "");
  const head = "^(.+?) won the (\\d{4}) (.+?), ";
  const series = new RegExp(`${head}beating (?:the )?(.+?) (\\d+) games to (\\d+) with an? (\\d+–\\d+) win in Game (\\d+)(?: at (.+?))?\\.$`).exec(t);
  if (series) {
    const [, winner, year, cup, loser, won, lost, score, n, venue] = series;
    return say("fact.final", { winner: winner!, year: year!, cup: awardName(cup!), loser: loser!, won: Number(won), lost: lost!, score: score!, n: n!, at: at(venue) });
  }
  const sweep = new RegExp(`${head}sweeping the (.+?) (\\d+)–(\\d+) with an? (\\d+–\\d+) win in Game (\\d+)(?: at (.+?))?\\.$`).exec(t);
  if (sweep) {
    const [, winner, year, cup, loser, won, lost, score, n, venue] = sweep;
    return say("fact.final", { winner: winner!, year: year!, cup: awardName(cup!), loser: loser!, won: Number(won), lost: lost!, score: score!, n: n!, at: at(venue) });
  }
  const one = new RegExp(`${head}beating (?:the )?(.+?) (\\d+–\\d+)(?: at (.+?))?\\.$`).exec(t);
  if (!one) return null;
  const [, winner, year, cup, loser, score, venue] = one;
  return say("fact.finalGame", { winner: winner!, year: year!, cup: awardName(cup!), loser: loser!, score: score!, at: at(venue) });
}

/** The sentence of a fact in the reader's language, or null for a shape this does not know. */
export function factWords(f: Pick<HistoryFact, "k" | "t">, say: Speaker["say"], locale?: Locale): string | null {
  const awardName = (name: string) => {
    const key = locale === "ja" ? AWARDS.get(name) : undefined;
    return key ? say(key) : name;
  };
  const t = f.t;
  switch (f.k) {
    case "retired-number": {
      if (t === "The NHL retired No. 99 across the league for Wayne Gretzky.") return say("fact.gretzky");
      const m = /^The (.+?) retired (.+?)['’]s? No\. (\S+)\.$/.exec(t);
      return m ? say("fact.retired", { team: m[1]!, player: m[2]!, number: m[3]! }) : null;
    }
    case "game-on-day": return game(t, say);
    case "game-feat": {
      const m = /^(.+?) of the (.+?) pitched a perfect game against the (.+?), winning (\d+–\d+)\.$/.exec(t);
      return m ? say("fact.perfect", { player: m[1]!, team: m[2]!, loser: m[3]!, score: m[4]! }) : null;
    }
    case "all-star": return allStar(awardName, t, say);
    case "championship-final": return final(awardName, t, say);
    case "player-birthday": {
      const m = /^(.+?) was born(?: \(died (\d{4})\))?\.$/.exec(t);
      return m ? life(awardName, m[1]!, true, m[2], say) : null;
    }
    case "player-death": {
      const m = /^(.+?) died(?:, aged (\d+))?\.$/.exec(t);
      return m ? life(awardName, m[1]!, false, m[2], say) : null;
    }
  }
}
