-- AJHL standings, playoff series and team trophies from English Wikipedia (CC BY-SA 4.0).
-- Load the archived season and club-history rows and run 380 first.
begin;

create temp table ajhl_source as select source_id from meta.source where code = 'wikipedia';
create temp table ajhl_teams as
select s.start_year, s.season_id, t.team_season_id, i.full_name, f.source_key as franchise_key
from core.team_season t join core.season s using (season_id)
join core.franchise_identity i using (franchise_identity_id)
join core.franchise f on f.franchise_id = t.franchise_id
where s.league_code = 'ajhl';
create unique index on ajhl_teams (start_year, full_name);

create temp table ajhl_standings as
select w.*, t.team_season_id, t.season_id,
       case when w.src like '% partial' then date '2024-02-01' else make_date(w.season + 1, 5, 1) end as as_of,
       w.src not like '% partial' as is_final,
       'wpajhl:standing:' || w.season || ':' || t.franchise_key as source_key,
       case when w.otl is not null or w.sol is not null then coalesce(w.otl, 0) + coalesce(w.sol, 0) end as ot_total,
       w.w + w.l + coalesce(w.t, 0) + coalesce(w.otl, 0) + coalesce(w.sol, 0) as decisions
from legacy_wikipedia_hockey_minor.standing w
join ajhl_teams t on t.start_year = w.season and t.full_name = w.team
where w.league = 'ajhl' and w.w is not null and w.l is not null;
create unique index on ajhl_standings (source_key);

-- Withhold GP when it cannot be reconciled with the published decisions.
delete from core.standing st
where st.source_id = (select source_id from ajhl_source) and st.source_key like 'wpajhl:standing:%'
  and not exists (select 1 from ajhl_standings w where (w.source_key, w.as_of) = (st.source_key, st.as_of));
insert into core.standing (team_season_id, phase, as_of, source_id, games_played, wins, losses, ties, ot_losses,
                           shootout_losses, points, points_for, points_against, win_pct, points_pct,
                           conference_rank, division_rank, league_rank, is_final, source_key)
select team_season_id, 'regular', as_of, (select source_id from ajhl_source), case when gp = decisions then gp end,
       w, l, t, ot_total, sol, pts, gf, ga,
       round(w::numeric / nullif(gp, 0), 4), round(pts::numeric / nullif(2 * gp, 0), 4),
       case when conference is not null and division = 'Overall' then nullif(rank_in_table, 0) end,
       case when division <> 'Overall' then nullif(rank_in_table, 0) end,
       case when conference is null and division = 'Overall' then nullif(rank_in_table, 0) end,
       is_final, source_key
from ajhl_standings
on conflict (team_season_id, phase, as_of, source_id) do update
set games_played = excluded.games_played, wins = excluded.wins, losses = excluded.losses, ties = excluded.ties,
    ot_losses = excluded.ot_losses, shootout_losses = excluded.shootout_losses, points = excluded.points,
    points_for = excluded.points_for, points_against = excluded.points_against, win_pct = excluded.win_pct,
    points_pct = excluded.points_pct, conference_rank = excluded.conference_rank, division_rank = excluded.division_rank,
    league_rank = excluded.league_rank, is_final = excluded.is_final
where core.standing.source_key = excluded.source_key;

insert into core.award (league_code, code, name, kind, description, first_season, source_id) values
  ('ajhl', 'ajhl_inter_pipeline_cup', 'Inter Pipeline Cup', 'championship', 'Alberta Junior Hockey League playoff championship', 1963, (select source_id from ajhl_source)),
  ('ajhl', 'ajhl_dave_duchak_trophy', 'Dave Duchak Trophy', 'team_award', 'Alberta Junior Hockey League regular-season championship', null, (select source_id from ajhl_source))
on conflict (code) do nothing;

insert into core.award_name (award_id, seasons, name, source_id)
select a.award_id, int4range(x.first_year, x.next_year), x.name, a.source_id
from core.award a cross join (values
  (1963, 1964, 'AJHL Championship'),
  (1964, 1997, 'Carling O''Keefe Cup'),
  (1997, 2007, 'Rogers Wireless Cup'),
  (2007, 2012, 'Enerflex Cup'),
  (2012, 2017, 'Gas Drive Cup'),
  (2017, null, 'Inter Pipeline Cup')
) x(first_year, next_year, name)
where a.code = 'ajhl_inter_pipeline_cup'
on conflict do nothing;

create temp table ajhl_winners as
select a.award_id, t.season_id, t.team_season_id, t.full_name,
       'wpajhl:champion:' || w.season as source_key
from legacy_wikipedia_hockey_minor.season w
join ajhl_teams t on (t.start_year, t.full_name) = (w.season, w.champion)
join core.award a on a.code = 'ajhl_inter_pipeline_cup'
where w.league = 'ajhl'
union all
select a.award_id, t.season_id, t.team_season_id, t.full_name,
       'wpajhl:regular:' || w.season || ':' || t.franchise_key
from legacy_wikipedia_hockey_minor.season w
cross join lateral unnest(w.regular_champions) n(name)
join ajhl_teams t on (t.start_year, t.full_name) = (w.season, n.name)
join core.award a on a.code = 'ajhl_dave_duchak_trophy'
where w.league = 'ajhl';

delete from core.award_winner w where w.source_id = (select source_id from ajhl_source)
  and w.source_key like any (array['wpajhl:champion:%', 'wpajhl:regular:%'])
  and not exists (select 1 from ajhl_winners c where c.source_key = w.source_key);
update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.full_name
from ajhl_winners c
where w.source_id = (select source_id from ajhl_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.full_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, full_name, (select source_id from ajhl_source), source_key
from ajhl_winners c
where not exists (select 1 from core.award_winner w where w.source_id = (select source_id from ajhl_source) and w.source_key = c.source_key);

create temp table ajhl_series as
select a.season_id, a.team_season_id as winner_ts, b.team_season_id as loser_ts,
       w.round_no, w.round_name, w.winner_wins, w.loser_wins,
       'wpajhl:series:' || w.season || ':' || least(a.franchise_key, b.franchise_key) || ':' ||
          greatest(a.franchise_key, b.franchise_key) as source_key
from legacy_wikipedia_hockey_minor.series w
join ajhl_teams a on (a.start_year, a.full_name) = (w.season, w.winner)
join ajhl_teams b on (b.start_year, b.full_name) = (w.season, w.loser)
where w.league = 'ajhl';
create unique index on ajhl_series (source_key);

delete from core.series r where r.source_id = (select source_id from ajhl_source)
  and r.source_key like 'wpajhl:series:%' and not exists (select 1 from ajhl_series x where x.source_key = r.source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, round_name, round_no, winner_ts, loser_ts, winner_ts,
       winner_wins, loser_wins, (select source_id from ajhl_source), source_key
from ajhl_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from
      (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
       excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

create temp table ajhl_issues as
select 'standing'::text as entity_kind, source_key as entity_key,
       format('Published %s games and %s decisions for %s', gp, decisions, team) as issue,
       'Kept the published decisions without a games-played total'::text as resolution
from ajhl_standings where gp <> decisions
union all
select case when page = 'standings' then 'standing' when page = 'regular champions' then 'award_winner' else 'series' end,
       'wpajhl:issue:' || season || ':' || page, row_text, 'Kept the available unambiguous records'
from legacy_wikipedia_hockey_minor.unparsed where league = 'ajhl';

delete from meta.data_issue d
where d.source_id = (select source_id from ajhl_source) and d.entity_key like 'wpajhl:%'
  and not exists (select 1 from ajhl_issues i where (i.entity_kind, i.entity_key, i.issue) = (d.entity_kind, d.entity_key, d.issue));
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select distinct (select source_id from ajhl_source), i.entity_kind, i.entity_key, i.issue, i.resolution
from ajhl_issues i
where not exists (select 1 from meta.data_issue d where d.source_id = (select source_id from ajhl_source)
                  and (i.entity_kind, i.entity_key, i.issue) = (d.entity_kind, d.entity_key, d.issue));

select (select count(*) from ajhl_standings) as standings,
       (select count(*) from ajhl_series) as series,
       (select count(*) from ajhl_winners where source_key like 'wpajhl:champion:%') as playoff_champions,
       (select count(*) from ajhl_winners where source_key like 'wpajhl:regular:%') as regular_champions;
commit;
