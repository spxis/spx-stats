"""Tests for `batch.py apply`: python3 -m unittest scripts/i18n/test/test_apply.py (from the repo root).
Everything runs on a throw-away copy of a tiny message tree; the real messages are never touched."""

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("batch", Path(__file__).resolve().parents[1] / "batch.py")
batch = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(batch)

NB = "\u00a0"
EN = {"a": {"title": "Most titles: {team}, {count}"}, "b": {"same": "Text"}, "c": {"ph": "Hello {name}"}, "d": {"stale": "Other"},
      "e": {"keep": "Keep"}, "g": {"one": "Old"}, "h": {"quote": "Don''{t} stop"},
      "count": {"games": "{n, plural, one {{count} game} other {{count} games}}"}}
FR = {"a": {"title": f"Plus de titres{NB}: {{team}}, {{count}}"}, "b": {"same": "Texte"}, "c": {"ph": "Bonjour {name}"},
      "d": {"stale": "Autre texte"}, "e": {"keep": "Intact"}, "g": {"one": "Ancien"},
      "count": {"games": "{n, plural, one {{count} partie} other {{count} parties}}"}}
JA = {"a": {"title": "旧"}, "b": {"same": "同じ"}, "g": {"one": "古い"}}


def row(lang, key, cur, fix, en, verdict="fix", src="ph"):
    return {"lang": lang, "key": key, "cur": cur, "fix": fix, "en": en, "verdict": verdict, "src": src}


class ApplyTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        for lang, tree in (("en", EN), ("fr", FR), ("ja", JA)):
            d = self.root / batch.MESSAGES_DIR / lang
            d.mkdir(parents=True)
            (d / "shell.json").write_text(batch.message_text(tree), encoding="utf-8")
        self.rows = [
            row("fr", "a.title", f"Plus de titres{NB}: {{team}}, {{count}}", "Plus grand nombre de titres : {team}, {count}", "Most titles: {team}, {count}"),
            row("fr", "b.same", "Texte", "Texte", "Text"),
            row("fr", "c.ph", "Bonjour {name}", "Bonjour", "Hello {name}"),
            row("fr", "d.stale", "Ce que le lot a vu", "Nouveau", "Other"),
            row("fr", "e.keep", "Intact", "Doute", "Keep", verdict="doubt"),
            row("fr", "count.games.one", "{count} partie", "{count} match", "{count} game"),
            row("ja", "a.title", "旧", "新", "Old"),
            row("ja", "b.same", "同じ", "同じ", "Same"),
            row("ja", "g.one", "古い", "新しい", "Old"),
            row("fr", "x.gone", "?", "!", "Gone"),
        ]

    def tearDown(self):
        self.tmp.cleanup()

    def plan(self, langs=batch.SITE_LANGS, rows=None):
        return batch.plan_apply(rows or self.rows, self.root, langs)

    def path(self, lang):
        return self.root / batch.MESSAGES_DIR / lang / "shell.json"

    def test_statuses(self):
        _files, decisions = self.plan()
        got = {(d["lang"], d["key"]): d["status"] for d in decisions}
        self.assertEqual(got, {
            ("fr", "a.title"): "applied", ("fr", "b.same"): "same", ("fr", "c.ph"): "placeholders",
            ("fr", "d.stale"): "stale", ("fr", "count.games.one"): "applied", ("fr", "x.gone"): "missing",
            ("ja", "a.title"): "applied", ("ja", "b.same"): "same", ("ja", "g.one"): "applied",
        })

    def test_a_doubt_is_never_applied(self):
        _files, decisions = self.plan()
        self.assertNotIn(("fr", "e.keep"), {(d["lang"], d["key"]) for d in decisions})

    def test_only_the_fixed_lines_change_and_the_format_is_kept(self):
        files, _ = self.plan()
        old = batch.message_text(FR).split("\n")
        new = files[self.path("fr")].split("\n")
        self.assertEqual(len(old), len(new))
        changed = [b.strip() for a, b in zip(old, new) if a != b]
        self.assertEqual(changed, [f'"title": "Plus grand nombre de titres{NB}: {{team}}, {{count}}"',
                                   '"games": "{n, plural, one {{count} match} other {{count} parties}}"'])

    def test_no_break_space_kept_only_where_the_current_text_had_it(self):
        self.assertEqual(batch.keep_nbsp(f"A{NB}: b", "A : b ; c"), f"A{NB}: b ; c")
        self.assertEqual(batch.keep_nbsp("A: b", "A : b"), "A : b")

    def test_language_filter(self):
        _files, decisions = self.plan(("ja",))
        self.assertEqual({d["lang"] for d in decisions}, {"ja"})

    def test_a_new_language_is_drafted_into_new_files(self):
        rows = [row("de", "b.same", None, "B", "Text"), row("de", "count.games.one", None, "{count} S", "{count} game"),
                row("de", "count.games.other", None, "{count} Sn", "{count} games"), row("de", "c.ph", None, "H", "Hello {name}")]
        files, decisions = self.plan(("de",), rows)
        self.assertEqual({d["key"]: d["status"] for d in decisions},
                         {"b.same": "applied", "count.games.one": "applied", "count.games.other": "applied", "c.ph": "placeholders"})
        tree = json.loads(files[self.path("de")])
        self.assertEqual(tree, {"b": {"same": "B"}, "count": {"games": "{n, plural, one {{count} S} other {{count} Sn}}"}})

    def test_icu_quoting_round_trips(self):
        for text in ("Don't stop", "a '{x}' <b> #1", "l'<i>", "plain {n}"):
            self.assertEqual(batch.unescape_icu(batch.escape_icu(text)), text)
            self.assertEqual(batch.plural_forms(batch.plural_message(text, text)), (text, text))


if __name__ == "__main__":
    unittest.main()
