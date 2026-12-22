/** The senshu-jerseys cut for a league's retired-number sweater. Soccer and unknown leagues get hockey. */
const CUT: Record<string, "hockey" | "basketball" | "baseball" | "football"> = {
  nhl: "hockey", pwhl: "hockey", nha: "hockey", pcha: "hockey", wchl: "hockey", wha: "hockey", ahl: "hockey", echl: "hockey",
  ihl: "hockey", ihl2: "hockey", ohl: "hockey", whl: "hockey", qmjhl: "hockey", ushl: "hockey", sphl: "hockey", nahl: "hockey", fphl: "hockey", bchl: "hockey", ajhl: "hockey", sjhl: "hockey", mjhl: "hockey", ojhl: "hockey", cchl: "hockey", mhl: "hockey",
  nba: "basketball", wnba: "basketball",
  mlb: "baseball", na: "baseball", aa: "baseball", ua: "baseball", pl: "baseball", fl: "baseball",
  nfl: "football", afl: "football", aafc: "football", cfl: "football",
};

export function jerseyCut(league: string): "hockey" | "basketball" | "baseball" | "football" {
  return CUT[league] ?? "hockey";
}
