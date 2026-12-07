-- One result row per relay team. Athlete names and printed splits are in relay_legs.
-- Individual results have null relay_legs; a team with no named athletes has an empty array.
-- Apply only on DS1 until the Olympic pages are under way.
alter table legacy_wikipedia_olympics.line add column if not exists relay_legs jsonb;
alter table core.olympic_result add column if not exists relay_legs jsonb;

comment on column legacy_wikipedia_olympics.line.relay_legs is 'The named relay athletes in source order, with leg numbers and splits where printed.';
comment on column core.olympic_result.relay_legs is 'The named relay athletes, with leg, name, link_title, time_s, optional cumulative_s, and Wikidata-only qid and person_id.';

create or replace view api.olympic_result as
select e.event_id, g.year as games_year, g.name as games_name, g.host_city, e.event_key, e.sport, e.name as event_name, e.gender, e.distance_m, e.stroke,
       r.race_id, r.round_code, r.round_ord, r.round_label, r.race_no, r.wind_ms, r.place_scope, r.race_date,
       x.row_ord, x.lane, x.place, x.place_text, x.status, x.athlete_name, x.person_id, x.nation_ioc, x.reaction_s, x.time_s, x.time_hand_s, x.marks, x.notes, x.splits, x.source_key,
       x.relay_legs
from core.olympic_result x
join core.olympic_race r using (race_id)
join core.olympic_event e using (event_id)
join core.olympic_games g using (games_id);
comment on view api.olympic_result is 'One row per athlete or relay team, with relay legs when applicable. place is within the race unless place_scope is round. Migration 199.';
grant select on api.olympic_result to anon, authenticated;
