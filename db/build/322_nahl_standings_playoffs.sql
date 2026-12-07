-- North American junior hockey standings and Robertson Cup results (English Wikipedia, CC BY-SA 4.0).
-- Run after 320. Round-robin matchups keep their game wins and may end tied.
begin;

create temp table nahl_source as select source_id from meta.source where code = 'wikipedia';
create temp table nahl_comp_seed (league text, first_year int, last_year int, franchise_key text,
                                 display text, location text, nickname text, country text, aliases text);
\copy nahl_comp_seed from 'db/seed/hockey_nahl_club.csv' with (format csv, header true)

create temp table nahl_teams as
select w.team_name, s.start_year, s.season_id, t.team_season_id, m.franchise_key
from nahl_comp_seed m
join core.season s on s.league_code = m.league and s.start_year between m.first_year and coalesce(m.last_year, s.start_year)
left join core.franchise f on f.source_id = (select source_id from nahl_source) and f.source_key = m.franchise_key
left join core.external_id e on e.source_id = (select source_id from nahl_source) and e.external_key = m.franchise_key and e.entity_kind = 'franchise'
join core.team_season t on t.season_id = s.season_id and t.franchise_id = coalesce(f.franchise_id, e.entity_id)
join legacy_wikipedia_hockey_minor.team_season w on (w.league, w.season) = (s.league_code, s.start_year)
where s.league_code = 'nahl' and exists (
  select 1 from unnest(string_to_array(concat_ws('|', m.display, m.aliases), '|')) a(name)
  where regexp_replace(core.fold_text(a.name), '[^a-z0-9]', '', 'g') =
        regexp_replace(core.fold_text(w.team_name), '[^a-z0-9]', '', 'g')
);
create unique index on nahl_teams (start_year, team_name);

insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'season', s.season_id, (select source_id from nahl_source),
       'enwiki:' || w.page_title || '@' || w.revision_id
from legacy_wikipedia_hockey_minor.season w join core.season s on (s.league_code, s.start_year) = (w.league, w.season)
where w.league = 'nahl' and w.revision_id is not null
on conflict do nothing;

create temp table nahl_standings as
select w.*, t.season_id, t.team_season_id,
       coalesce(substring(w.src from 'as of (\d{4}-\d{2}-\d{2})$')::date, s.regular_ends_on, make_date(w.season + 1, 5, 1)) as as_of,
       'wpnahl:standing:' || w.season || ':' || t.franchise_key as source_key,
       case when w.otl is not null or w.sol is not null then coalesce(w.otl, 0) + coalesce(w.sol, 0) end as ot_total,
       w.w + w.l + coalesce(w.t, 0) + coalesce(w.otl, 0) + coalesce(w.sol, 0) as decisions,
       w.src not like '%as of%' as is_final,
       coalesce(c.rank_in_table, case when w.division = 'Overall' then w.rank_in_table end) as overall_rank
from legacy_wikipedia_hockey_minor.standing w
join nahl_teams t on t.start_year = w.season and t.team_name = w.team
join core.season s on s.season_id = t.season_id
left join legacy_wikipedia_hockey_minor.standing c
  on (c.league, c.season, c.team) = (w.league, w.season, w.team) and c.division = 'Overall' and c.src <> 'group membership'
where w.league = 'nahl' and w.src <> 'group membership'
  and (w.division <> 'Overall' or not exists (
    select 1 from legacy_wikipedia_hockey_minor.standing d
    where (d.league, d.season, d.team) = (w.league, w.season, w.team) and d.division <> 'Overall'
  ));
create unique index on nahl_standings (source_key);

update core.season s set games_per_team = x.gp, ties_allowed = x.ties
from (select season_id, max(gp) as gp, coalesce(max(t), 0) > 0 as ties
      from nahl_standings where is_final and season not in (2019, 2020) group by season_id) x
where s.season_id = x.season_id and (s.games_per_team, s.ties_allowed) is distinct from (x.gp, x.ties);

delete from core.standing st
where st.source_id = (select source_id from nahl_source) and st.source_key like 'wpnahl:standing:%'
  and not exists (select 1 from nahl_standings w where w.source_key = st.source_key and w.as_of = st.as_of);
insert into core.standing (team_season_id, phase, as_of, source_id, games_played, wins, losses, ties, ot_losses,
                           shootout_losses, points, points_for, points_against, win_pct, points_pct,
                           conference_rank, division_rank, league_rank, is_final, source_key)
select team_season_id, 'regular', as_of, (select source_id from nahl_source),
       case when gp = decisions then gp end, w, l, t, ot_total, sol, pts, gf, ga,
       round(w::numeric / nullif(gp, 0), 4), round(pts::numeric / nullif(2 * gp, 0), 4),
       case when conference is not null then overall_rank end,
       case when division <> 'Overall' then rank_in_table end,
       case when conference is null then overall_rank end,
       is_final, source_key
from nahl_standings
on conflict (team_season_id, phase, as_of, source_id) do update
set games_played = excluded.games_played, wins = excluded.wins, losses = excluded.losses, ties = excluded.ties,
    ot_losses = excluded.ot_losses, shootout_losses = excluded.shootout_losses, points = excluded.points,
    points_for = excluded.points_for, points_against = excluded.points_against,
    win_pct = excluded.win_pct, points_pct = excluded.points_pct, conference_rank = excluded.conference_rank,
    division_rank = excluded.division_rank, league_rank = excluded.league_rank, is_final = excluded.is_final
where core.standing.source_key = excluded.source_key
  and (core.standing.games_played, core.standing.wins, core.standing.losses, core.standing.ties, core.standing.ot_losses,
       core.standing.shootout_losses, core.standing.points, core.standing.points_for, core.standing.points_against,
       core.standing.win_pct, core.standing.points_pct, core.standing.conference_rank, core.standing.division_rank,
       core.standing.league_rank, core.standing.is_final)
      is distinct from
      (excluded.games_played, excluded.wins, excluded.losses, excluded.ties, excluded.ot_losses,
       excluded.shootout_losses, excluded.points, excluded.points_for, excluded.points_against,
       excluded.win_pct, excluded.points_pct, excluded.conference_rank, excluded.division_rank,
       excluded.league_rank, excluded.is_final);

insert into core.award (league_code, code, name, kind, description, first_season, source_id) values
  ('nahl', 'nahl_robertson_cup', 'Robertson Cup', 'championship',
   'Playoff championship of the North American Hockey League and its predecessors.', 1975, (select source_id from nahl_source)),
  ('nahl', 'nahl_regular_season', 'Regular season championship', 'team_award',
   'The league-wide regular season winner named in the published season record.', 1975, (select source_id from nahl_source))
on conflict (code) do nothing;

create temp table nahl_champions as
select a.award_id, t.season_id, t.team_season_id, x.team as winner_name,
       'wpnahl:champion:' || x.kind || ':' || w.season || ':' || t.franchise_key as source_key
from legacy_wikipedia_hockey_minor.season w
cross join lateral (select 'cup' as kind, w.champion as team, 'nahl_robertson_cup' as code
                    union all select 'regular', unnest(w.regular_champions), 'nahl_regular_season') x
join core.award a on a.code = x.code
join nahl_teams t on (t.start_year, t.team_name) = (w.season, x.team)
where w.league = 'nahl';

delete from core.award_winner w where w.source_id = (select source_id from nahl_source)
  and w.source_key like 'wpnahl:champion:%' and not exists (select 1 from nahl_champions c where c.source_key = w.source_key);
update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.winner_name
from nahl_champions c
where w.source_id = (select source_id from nahl_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.winner_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, winner_name, (select source_id from nahl_source), source_key
from nahl_champions c
where not exists (select 1 from core.award_winner w where w.source_id = (select source_id from nahl_source) and w.source_key = c.source_key);

create temp table nahl_series as
select a.season_id, a.team_season_id as side_a, b.team_season_id as side_b,
       w.round_no, w.round_name, w.winner_wins, w.loser_wins,
       'wpnahl:series:' || w.season || ':' || w.round_name || ':' ||
          least(a.franchise_key, b.franchise_key) || ':' || greatest(a.franchise_key, b.franchise_key) as source_key
from legacy_wikipedia_hockey_minor.series w
join nahl_teams a on (a.start_year, a.team_name) = (w.season, w.winner)
join nahl_teams b on (b.start_year, b.team_name) = (w.season, w.loser)
where w.league = 'nahl';
create unique index on nahl_series (source_key);

delete from core.series r where r.source_id = (select source_id from nahl_source)
  and r.source_key like 'wpnahl:series:%' and not exists (select 1 from nahl_series x where x.source_key = r.source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, round_name, round_no, side_a, side_b, case when winner_wins > loser_wins then side_a end,
       winner_wins, loser_wins, (select source_id from nahl_source), source_key
from nahl_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
                        excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

create temp table nahl_issues as
select 'standing'::text as entity_kind, source_key as entity_key,
       format('NAHL standings: %s is printed with %s games and %s decisions', team, gp, decisions) as issue,
       'Published record retained without the inconsistent games-played total'::text as resolution
from nahl_standings where gp <> decisions
union all
select 'standing', source_key,
       format('NAHL standings: %s is printed with %s points and its record ordinarily gives %s', team, pts, 2 * w + coalesce(t, 0) + coalesce(ot_total, 0)),
       'Kept the published points'
from nahl_standings where pts <> 2 * w + coalesce(t, 0) + coalesce(ot_total, 0)
union all
select case when page = 'standings' then 'standing' when page = 'playoffs' then 'series' else 'season' end,
       'wpnahl:' || page || ':' || season, row_text,
       case when page = 'regular champion' then 'Kept the champion published in the season register'
            when page = 'coverage' then 'Kept the named Cup winner'
            when page = 'playoffs' then 'Used score evidence where complete, preferring the individual game boxes'
            else 'Kept the records available in the season article' end
from legacy_wikipedia_hockey_minor.unparsed where league = 'nahl';

delete from meta.data_issue d
where d.source_id = (select source_id from nahl_source) and d.entity_key like 'wpnahl:%'
  and not exists (select 1 from nahl_issues x where (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select distinct (select source_id from nahl_source), x.entity_kind, x.entity_key, x.issue, x.resolution
from nahl_issues x
where not exists (select 1 from meta.data_issue d where d.source_id = (select source_id from nahl_source)
                  and (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));

select (select count(*) from nahl_standings) as standings,
       (select count(*) from nahl_series) as series,
       (select count(*) from nahl_champions) as title_winners;
commit;
