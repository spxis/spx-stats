#!/usr/bin/env node
// Convert one race with measured lanes to Kyogijo's open timeline.
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";

const [file, round, number, packageDir = process.cwd()] = process.argv.slice(2);
if (!file || !round || !/^[1-9]\d*$/.test(number ?? "")) {
  console.error("Usage: node scripts/olympics/render_replay.mjs EVENT.json ROUND RACE_NUMBER [NPM_PROJECT_DIR]");
  process.exit(2);
}

const event = JSON.parse(readFileSync(file, "utf8"));
const race = event.races.find((item) => item.round === round && item.number === Number(number));
const data = race?.kyogijo;
if (event.kind !== "spxn-olympic-results" || event.version !== 1 || !data?.replay_notice) {
  console.error("This event and race do not have Kyogijo replay input.");
  process.exit(2);
}

const requireFromProject = createRequire(resolve(packageDir, "package.json"));
const kyogijo = (entry) => import(pathToFileURL(requireFromProject.resolve(
  "@johnmorrisdotca/kyogijo-stadiums/" + entry,
)).href);

let timeline;
let surface;
if (data.pool) {
  const { raceTimeline } = await kyogijo("replay");
  const swimmers = data.pool.race.swimmers;
  if (!swimmers.some((row) => row.time > 0)) {
    console.error("This race has no recorded finishing time.");
    process.exit(2);
  }
  const longest = Math.max(...swimmers.map((row) => row.time ?? 0));
  timeline = raceTimeline({ pool: data.pool }, { lead: 0, fps: Math.max(1, Math.min(10, Math.floor(3000 / longest))) });
  surface = { sport: "swimming", pool: data.pool };
} else {
  const { raceReplay } = await kyogijo("athletics");
  const longest = Math.max(...data.runners.map((row) => row.time));
  const replay = raceReplay(data.runners, { ...data.options, step: Math.max(0.2, longest / 3000) });
  timeline = replay.timeline;
  surface = replay.options;
}

const { readFeed } = await kyogijo("feeds");
readFeed(timeline, "kyogijo");
process.stdout.write(JSON.stringify({
  ...timeline,
  surface,
  source: event.source,
  event_key: event.event_key,
  games_year: event.games_year,
  round,
  race_number: Number(number),
  replay_notice: data.replay_notice,
}) + "\n");
