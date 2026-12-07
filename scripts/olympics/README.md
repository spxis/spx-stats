# Olympic results for Kyogijo

Export the Olympic build to a new output directory. Select a read-only connection to DS1 or a scratch copy with an explicit port before running the query. The exporter takes an offline file or standard input and writes one JSON file per event at a Games.

```sh
psql -X -qAt -v ON_ERROR_STOP=1 -f scripts/olympics/replay_rows.sql > olympic-results.jsonl
python3 -I scripts/olympics/export_replays.py olympic-results.jsonl olympics
```

## Results files

`index.json` lists the files by Games year and event key. For example, `2008/100m-m.json` contains the heats, quarterfinals, semifinals and final of the men's 100 m. Each file has `kind: "spxn-olympic-results"`, `version: 1`, and the following fields.

| Field | Meaning |
| --- | --- |
| `games_year`, `held_year` | Official edition and year held. Tokyo is 2020 and 2021, respectively. |
| `event_key`, `event_name`, `sport`, `distance_m`, `stroke` | Event identity. Yard events have a null distance in metres. |
| `source` | Article and permanent revision link, Wikipedia contributor credit, licence, description of changes, and Wikidata credit. Retain this metadata when sharing the export under CC BY-SA 4.0. |
| `races` | Round, race number, labels, optional wind in m/s and whether place is ranked within the race or across its round. |
| `races[].results` | The athlete or team rows in source order. Reaction, splits and times are in seconds. Missing measurements have null values. |
| `races[].kyogijo` | Inputs for Kyogijo. Null when lane numbers are missing, repeated or outside the supported layout, or the event has no distance in metres. |

Track and pool times use `time_s` when the article gives it, or `time_hand_s` when that is all it gives. The original values and markings stay in the results. A split `{"m": 100, "s": 53.46}` is elapsed time at 100 metres. A split marked `interval: true` is a duration from `from` to `m`. The replay inputs use elapsed splits, with pool checkpoints at multiples of 50 m.

For relays, `relay_legs` contains named athletes with their Wikidata ids, leg numbers where known, and `time_s` and `cumulative_s` where printed. The results carry both the team time and the legs. Pool replay inputs can sum successive measured leg durations to reach a checkpoint. A team occupies one lane.

## Open timelines

The inputs in `kyogijo.options` and `kyogijo.runners` can be passed to `raceReplay` from `@johnmorrisdotca/kyogijo-stadiums/athletics`. For swimming, pass `{ pool: kyogijo.pool }` to `raceTimeline` from `@johnmorrisdotca/kyogijo-stadiums/replay`. Kyogijo also accepts the track relay team rows in `raceResults`. Its track replay API supports individual races. [Athletics data API](https://github.com/johnmorrisdotca/kyogijo-stadiums/blob/main/docs/athletics.md#the-data), [Swimming replay API](https://github.com/johnmorrisdotca/kyogijo-stadiums/blob/main/docs/pools.md#a-race-replay)

To write a file that Kyogijo's `readFeed` accepts directly, use `render_replay.mjs` with a project directory where Kyogijo Stadiums 1.2.1 is installed. The native timeline carries the event source credit, drawing options and the label “Modelled between the known times”. Its interpolated positions describe movement on Kyogijo's standard track or pool layout.

```sh
node scripts/olympics/render_replay.mjs olympics/2008/100m-m.json final 1 "$KYOGIJO_PROJECT" > beijing-100m-final.json
node scripts/olympics/render_replay.mjs olympics/2024/200fly-m.json final 1 "$KYOGIJO_PROJECT" > paris-200m-butterfly-final.json
```

The raw archive, load instructions and generated results go to the coordinating session. Hosting these files is handled by the static-feeds ticket.
