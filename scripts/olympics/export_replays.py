#!/usr/bin/env python3
"""Write attributed Olympic event files for Kyogijo from replay_rows.sql JSON lines."""

import argparse
from itertools import groupby
import json
from pathlib import Path
import re


LICENSE = "https://creativecommons.org/licenses/by-sa/4.0/"
TRACK_IDS = {"100h": "100m-hurdles", "110h": "110m-hurdles", "400h": "400m-hurdles", "3000st": "3000m-steeplechase"}
RESULT_FIELDS = (
    "row_ord", "lane", "place", "place_text", "status", "athlete_name", "athlete_qid",
    "wiki_title", "nation_ioc", "nation_text", "reaction_s", "time_s", "time_hand_s",
    "time_text", "marks", "notes", "splits", "relay_legs",
)


def cumulative_splits(row, distance):
    """Only elapsed times at measured distances. Preserve all original splits in results."""
    times = {split["m"]: split["s"] for split in row["splits"] or [] if not split.get("interval")}
    legs = row["relay_legs"]
    if legs is not None:
        by_leg = {leg["leg"]: leg for leg in legs if leg["leg"] is not None}
        elapsed = 0
        for number in range(1, 4):
            leg = by_leg.get(number, {})
            if leg.get("cumulative_s") is not None:
                elapsed = leg["cumulative_s"]
            elif elapsed is not None and leg.get("time_s") is not None:
                elapsed = round(elapsed + leg["time_s"], 3)
            else:
                elapsed = None
            if elapsed is not None:
                times[number * distance // 4] = elapsed
    finish = row["time_s"] or row["time_hand_s"] or float("inf")
    previous = row["reaction_s"] or 0
    splits = {}
    for metres, seconds in sorted(times.items()):
        if 0 < metres < distance and previous < seconds < finish:
            splits[metres] = seconds
            previous = seconds
    return splits


def kyogijo(rows):
    race = rows[0]
    distance = race["distance_m"]
    lanes = {row["lane"] for row in rows}
    if not distance or None in lanes or len(lanes) != len(rows):
        return None

    swimming = race["sport"] == "swimming"
    track_key = race["event_key"].rsplit("-", 1)[0]
    straight = track_key in {"100m", "100h", "110h"}
    max_lane = 9 if swimming or not straight else 10
    if min(lanes) < (0 if swimming else 1) or max(lanes) > max_lane:
        return None

    results = []
    for row in rows:
        entry = {"lane": row["lane"], "name": row["athlete_name"]}
        time = row["time_s"] if row["time_s"] is not None else row["time_hand_s"]
        valid = row["status"] is None
        if valid and time is not None:
            entry["time"] = time
        if valid and row["place"] is not None and row["place_scope"] == "race":
            entry["place"] = row["place"]
        if row["reaction_s"] is not None:
            entry["reaction"] = row["reaction_s"]
        splits = cumulative_splits(row, distance) if valid else {}
        if swimming:
            if row["nation_ioc"]:
                entry["abbr"] = row["nation_ioc"]
            if row["status"] in {"DQ", "DNS", "DNF"}:
                entry["status"] = row["status"].lower()
            if splits:
                entry["splits"] = [splits.get(metres) for metres in range(50, max(splits) + 1, 50)]
        else:
            nation = row["nation_ioc"] or row["nation_text"]
            if nation:
                entry["country"] = nation
            if row["status"]:
                entry["note"] = row["status"]
            if splits:
                entry["splits"] = [{"distance": metres, "time": seconds} for metres, seconds in splits.items()]
        results.append(entry)

    notice = "Modelled between the known times"
    if swimming:
        export = {
            "pool": {"course": "long", "lanes": 10 if 0 in lanes or max(lanes) == 9 else 8,
                     "race": {"event": race["event_name"], "distance": distance, "splitEvery": 50, "swimmers": results}},
        }
        if any(row.get("time", 0) > 0 for row in results):
            export["replay_notice"] = notice
        return export
    style = {"lanes": min(9, max(8, max(lanes)))}
    if straight:
        style["straightLanes"] = max(8, max(lanes))
    export = {"options": {"race": TRACK_IDS.get(track_key, track_key), "surface": {"athletics": style}}, "results": results}
    runners = [row for row in results if row.get("time", 0) > 0]
    if runners and race["relay_legs"] is None:
        export.update(runners=runners, replay_notice=notice)
    return export


def provenance(row):
    article, revision = row["source_key"].removeprefix("enwiki:").rsplit("@", 1)
    return {"credit": "English Wikipedia contributors", "article": article,
            "revision": int(revision), "url": f"https://en.wikipedia.org/w/index.php?oldid={revision}",
            "license": "CC BY-SA 4.0", "license_url": LICENSE, "ids": "Wikidata (CC0)",
            "changes": "Result tables parsed and normalized for SPXN."}


def result_record(row):
    result = {field: row[field] for field in RESULT_FIELDS}
    if row["relay_legs"] is not None:
        result["relay_legs"] = [{field: value for field, value in leg.items() if field != "person_id"} for leg in row["relay_legs"]]
    return result


def export_events(rows, output):
    index = []
    for (year, key), event_rows in groupby(rows, key=lambda row: (row["games_year"], row["event_key"])):
        if not re.fullmatch(r"[0-9a-z]+-[mwx]", key):
            raise ValueError(f"Invalid Olympic event key: {key!r}")
        races = []
        for (_, race_no), race_rows in groupby(event_rows, key=lambda row: (row["round_ord"], row["race_no"])):
            race_rows = list(race_rows)
            first = race_rows[0]
            races.append({"round": first["round_code"], "label": first["round_label"], "number": race_no,
                          "heat_label": first["heat_label"], "place_scope": first["place_scope"], "wind_ms": first["wind_ms"],
                          "results": [result_record(row) for row in race_rows],
                          "kyogijo": kyogijo(race_rows)})
        path = f"{int(year)}/{key}.json"
        event = {"kind": "spxn-olympic-results", "version": 1, "games_year": year, "held_year": first["held_year"],
                 "event_key": key, "sport": first["sport"], "event_name": first["event_name"],
                 "distance_m": first["distance_m"], "stroke": first["stroke"], "source": provenance(first), "races": races}
        write_json(output / path, event)
        index.append({"games_year": year, "event_key": key, "sport": first["sport"], "event_name": first["event_name"], "path": path})
    write_json(output / "index.json", {"kind": "spxn-olympic-results-index", "version": 1, "license": "CC BY-SA 4.0", "license_url": LICENSE, "events": index})
    return len(index)


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".json.tmp")
    temporary.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n", encoding="utf-8")
    temporary.replace(path)


if __name__ == "__main__":
    arg_parser = argparse.ArgumentParser(description=__doc__)
    arg_parser.add_argument("rows", type=argparse.FileType("r", encoding="utf-8"), help="JSON lines from replay_rows.sql, or - for stdin")
    arg_parser.add_argument("output", type=Path, help="directory for index.json and one file per event at each Games")
    args = arg_parser.parse_args()
    print(f"{export_events((json.loads(line) for line in args.rows if line.strip()), args.output)} event files")
