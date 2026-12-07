#!/usr/bin/env python3
import json
from pathlib import Path
import runpy
import tempfile
import unittest


EXPORT = runpy.run_path(str(Path(__file__).with_name("export_replays.py")))


def result(**changes):
    row = dict.fromkeys(EXPORT["RESULT_FIELDS"])
    row.update(games_year=2020, held_year=2021, event_key="400m-m", sport="athletics",
               event_name="Men's 400 metres", distance_m=400, stroke=None, round_code="final",
               round_ord=8, round_label="Final", race_no=1, heat_label="Final",
               place_scope="race", wind_ms=None, source_key="enwiki:Example results@123",
               row_ord=1, lane=4, place=1, athlete_name="Example Runner", time_s=45.7)
    row.update(changes)
    return row


class ReplayExport(unittest.TestCase):
    def test_results_and_kyogijo_input_are_written_together(self):
        rows = [
            result(splits=[{"m": 200, "s": 22}, {"m": 250, "from": 200, "s": 5.7, "interval": True}]),
            result(row_ord=2, lane=5, place=None, athlete_name="Example Scratch", time_s=None, status="DNS"),
        ]
        with tempfile.TemporaryDirectory() as raw:
            output = Path(raw)
            self.assertEqual(EXPORT["export_events"](iter(rows), output), 1)
            index = json.loads((output / "index.json").read_text())
            event = json.loads((output / index["events"][0]["path"]).read_text())
        self.assertEqual((event["games_year"], event["held_year"], event["source"]["revision"]), (2020, 2021, 123))
        race, = event["races"]
        self.assertEqual(race["results"][0]["splits"][1]["s"], 5.7)
        runner, = race["kyogijo"]["runners"]
        self.assertEqual(runner["splits"], [{"distance": 200, "time": 22}])
        self.assertEqual(race["kyogijo"]["results"][1]["note"], "DNS")

    def test_relay_projection_uses_measured_cumulative_times(self):
        row = result(event_key="4x100free-m", sport="swimming", distance_m=400, stroke="freestyle",
                     lane=0, place_scope="round", time_s=191.01,
                     relay_legs=[{"leg": 1, "time_s": 47.9, "qid": "Q123", "person_id": 456}, {"leg": 2, "time_s": 48.0},
                                 {"leg": 3, "time_s": 47.5, "cumulative_s": 143.39}])
        feed = EXPORT["kyogijo"]([row])["pool"]
        self.assertEqual(feed["lanes"], 10)
        swimmer, = feed["race"]["swimmers"]
        self.assertEqual(swimmer["splits"], [None, 47.9, None, 95.9, None, 143.39])
        self.assertNotIn("place", swimmer)
        leg = EXPORT["result_record"](row)["relay_legs"][0]
        self.assertEqual(leg["qid"], "Q123")
        self.assertNotIn("person_id", leg)

    def test_no_lane_is_invented_and_track_relays_keep_results(self):
        self.assertIsNone(EXPORT["kyogijo"]([result(lane=None)]))
        self.assertIsNone(EXPORT["kyogijo"]([result(), result(row_ord=2)]))
        relay = EXPORT["kyogijo"]([result(event_key="4x100m-m", relay_legs=[], lane=9, time_s=39)])
        self.assertEqual(relay["results"][0]["time"], 39)
        self.assertNotIn("runners", relay)


if __name__ == "__main__":
    unittest.main()
