-- Read-only export from a database with the Olympic build and migration 199 applied.
-- psql -X -qAt -v ON_ERROR_STOP=1 -f scripts/olympics/replay_rows.sql
select to_jsonb(x) || jsonb_build_object(
  'held_year', e.held_year,
  'heat_label', r.heat_label,
  'time_text', core_result.time_text,
  'athlete_qid', core_result.athlete_qid,
  'wiki_title', core_result.wiki_title,
  'nation_text', raw.nation_text
)
from api.olympic_result x
join api.olympic_event e using (event_id)
join core.olympic_race r using (race_id)
join core.olympic_result core_result using (race_id, row_ord)
left join legacy_wikipedia_olympics.line raw
  on raw.event_key = x.event_key and raw.games_year = x.games_year
  and raw.round_ord = x.round_ord and raw.race_no = x.race_no and raw.row_ord = x.row_ord
order by x.games_year, x.event_key, x.round_ord, x.race_no, x.row_ord;
