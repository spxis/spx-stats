-- FHL and FPHL standings and playoffs from English Wikipedia (CC BY-SA 4.0).
-- Run after 340 and the scripts/hockey_minor/season.py load, and before 178.
begin;

create temp table fphl_source as select source_id from meta.source where code = 'wikipedia';
create temp table fphl_seed (franchise_key text, name text, city text, nickname text, country text,
  first_season int, last_season int, starts_on date, ends_on date, article_title text, revision_id bigint);
\copy fphl_seed from 'db/seed/hockey_fphl_club.csv' with (format csv, header true)

create temp table fphl_teams as
with names as (
  select season, team_name as club,
         case
           when team_name = 'Broome County Barons/Cape Cod Barons' then 'Broome County Barons'
           when team_name = 'SWPA Magic' then 'Southwest Pennsylvania Magic'
           when season = 2024 and team_name = 'Danville Dashers' then 'Dashers Hockey'
           else team_name
         end as name
  from legacy_wikipedia_hockey_minor.team_season where league = 'fphl'
)
select distinct n.season, n.club, s.season_id, ts.team_season_id, m.franchise_key
from names n
join core.season s on s.league_code = 'fphl' and s.start_year = n.season
left join fphl_seed m on lower(m.name) = lower(n.name) and n.season between m.first_season and m.last_season
left join core.franchise f on f.source_id = (select source_id from fphl_source) and f.source_key = m.franchise_key
left join core.external_id e on e.source_id = (select source_id from fphl_source) and e.external_key = m.franchise_key and e.entity_kind = 'franchise'
left join core.team_season ts on ts.season_id = s.season_id and ts.franchise_id = coalesce(f.franchise_id, e.entity_id);
create unique index on fphl_teams (season, club);
do $$
declare missing text;
begin
  select string_agg(season || ' ' || club, ', ' order by season, club) into missing
  from fphl_teams where team_season_id is null;
  if missing is not null then raise exception 'FPHL clubs without a franchise: %', missing; end if;
end $$;

create temp table fphl_rows as
select w.*, t.season_id, t.team_season_id, t.franchise_key,
       w.w + w.l + coalesce(w.t, 0) + coalesce(w.otl, 0) + coalesce(w.sol, 0) as decisions
from legacy_wikipedia_hockey_minor.standing w
join fphl_teams t on t.season = w.season and t.club = w.team
where w.league = 'fphl' and w.src <> 'group membership';

-- Two 2012–13 franchises have separate printed lines before and after midseason moves.
-- Preserve those lines in legacy and combine the counts for the franchise's one core team season.
create temp table fphl_standings as
select r.team_season_id, coalesce(s.regular_ends_on, make_date(r.season + 1, 5, 1)) as as_of,
       'wpfphl:standing:' || r.season || ':' || r.franchise_key as source_key,
       case when bool_and(gp = decisions) then sum(gp) end as gp,
       sum(w) as wins, sum(l) as losses, sum(t) as ties,
       sum(case when otl is not null or sol is not null then coalesce(otl, 0) + coalesce(sol, 0) end) as ot_losses,
       sum(sol) as shootout_losses, sum(pts) as points, sum(gf) as points_for, sum(ga) as points_against,
       sum(regulation_wins) as regulation_wins, sum(overtime_wins) as overtime_wins, sum(shootout_wins) as shootout_wins,
       case when count(*) = 1 then max(points_pct) end as points_pct,
       case when count(*) = 1 and min(division) <> 'Overall' then nullif(min(rank_in_table), 0) end as division_rank,
       case when count(*) = 1 then coalesce(min(printed_league_rank), min(nullif(rank_in_table, 0)) filter (where division = 'Overall')) end as league_rank,
       case when bool_or(gp <> decisions) then jsonb_build_object('published_games_played', sum(gp)) end as extra
from fphl_rows r join core.season s using (season_id)
group by r.team_season_id, r.season, r.franchise_key, s.regular_ends_on;

create temp table fphl_issues as
select 'standing'::text as entity_kind, 'wpfphl:standing:' || season || ':' || franchise_key as entity_key,
       format('FPHL standings list %s with %s games and %s decisions', team, gp, decisions) as issue,
       'Retained the printed decisions. The published games-played total is recorded separately.'::text as resolution
from fphl_rows where gp <> decisions
union all
select 'standing', 'wpfphl:standing:' || season,
       format('Published FPHL rows total %s wins, %s losses, %s goals for and %s goals against', wins, losses, gf, ga),
       'Kept the published club records.'
from (select season, sum(w) wins, sum(l + coalesce(otl, 0) + coalesce(sol, 0)) losses, sum(gf) gf, sum(ga) ga
      from fphl_rows where season not in (2020, 2021, 2022) group by season) x
where wins <> losses or gf <> ga
union all
select 'standing', 'wpfphl:standing:' || season,
       format('Wikipedia gives standings records for %s of %s FPHL clubs', count(gp), max(teams)),
       'Loaded the available club records and retained published placements and club memberships.'
from fphl_rows join legacy_wikipedia_hockey_minor.season using (league, season)
where season in (2020, 2021, 2022)
group by season
union all
select 'series', 'wpfphl:series:' || season || ':' || page, row_text,
       'Kept the season result where published.'
from legacy_wikipedia_hockey_minor.unparsed where league = 'fphl' and page in ('final', 'bracket', 'playoffs', 'champion');

delete from meta.data_issue d
where d.source_id = (select source_id from fphl_source) and d.entity_key like 'wpfphl:%'
  and not exists (select 1 from fphl_issues x where (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select distinct (select source_id from fphl_source), x.entity_kind, x.entity_key, x.issue, x.resolution
from fphl_issues x
where not exists (select 1 from meta.data_issue d where d.source_id = (select source_id from fphl_source)
                  and (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));

delete from core.standing st
where st.source_id = (select source_id from fphl_source) and st.source_key like 'wpfphl:standing:%'
  and not exists (select 1 from fphl_standings w where (w.source_key, w.as_of) = (st.source_key, st.as_of));
insert into core.standing (team_season_id, phase, as_of, source_id, source_key, games_played, wins, losses, ties,
                           ot_losses, shootout_losses, points, points_for, points_against, regulation_wins, overtime_wins,
                           shootout_wins, points_pct, division_rank, league_rank, extra, is_final)
select team_season_id, 'regular', as_of, (select source_id from fphl_source), source_key, gp, wins, losses, ties,
       ot_losses, shootout_losses, points, points_for, points_against, regulation_wins, overtime_wins,
       shootout_wins, points_pct, division_rank, league_rank, extra, true
from fphl_standings
on conflict (team_season_id, phase, as_of, source_id) do update
set games_played = excluded.games_played, wins = excluded.wins, losses = excluded.losses, ties = excluded.ties,
    ot_losses = excluded.ot_losses, shootout_losses = excluded.shootout_losses, points = excluded.points,
    points_for = excluded.points_for, points_against = excluded.points_against, regulation_wins = excluded.regulation_wins,
    overtime_wins = excluded.overtime_wins, shootout_wins = excluded.shootout_wins, points_pct = excluded.points_pct,
    division_rank = excluded.division_rank, league_rank = excluded.league_rank, extra = excluded.extra, is_final = excluded.is_final
where core.standing.source_key = excluded.source_key;

insert into core.award (league_code, code, name, kind, first_season, source_id) values
  ('fphl', 'fphl_commissioners_cup', 'Commissioner''s Cup', 'championship', 2010, (select source_id from fphl_source)),
  ('fphl', 'fphl_ignite_cup', 'Ignite Cup', 'championship', 2020, (select source_id from fphl_source)),
  ('fphl', 'fphl_regular_champion', 'Regular season champion', 'team_award', 2010, (select source_id from fphl_source))
on conflict (code) do nothing;

create temp table fphl_champions as
select a.award_id, t.season_id, t.team_season_id, x.winner_name,
       'wpfphl:champion:' || w.season || ':' || a.code as source_key
from legacy_wikipedia_hockey_minor.season w
cross join lateral (values
  (case when w.season = 2020 then 'fphl_ignite_cup' else 'fphl_commissioners_cup' end, w.champion),
  ('fphl_regular_champion', w.regular_champions[1])
) x(award_code, winner_name)
join core.award a on a.code = x.award_code
join fphl_teams t on t.season = w.season and t.club = x.winner_name
where w.league = 'fphl';

delete from core.award_winner w where w.source_id = (select source_id from fphl_source)
  and w.source_key like 'wpfphl:champion:%' and not exists (select 1 from fphl_champions c where c.source_key = w.source_key);
update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.winner_name
from fphl_champions c
where w.source_id = (select source_id from fphl_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.winner_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, winner_name, (select source_id from fphl_source), source_key
from fphl_champions c
where not exists (select 1 from core.award_winner w where w.source_id = (select source_id from fphl_source) and w.source_key = c.source_key);

create temp table fphl_series as
select a.season_id, a.team_season_id as winner_ts, b.team_season_id as loser_ts, w.round_no, w.round_name,
       w.winner_wins, w.loser_wins,
       'wpfphl:series:' || w.season || ':' || w.round_name || ':' ||
          least(a.franchise_key, b.franchise_key) || ':' || greatest(a.franchise_key, b.franchise_key) as source_key
from legacy_wikipedia_hockey_minor.series w
join fphl_teams a on a.season = w.season and a.club = w.winner
join fphl_teams b on b.season = w.season and b.club = w.loser
where w.league = 'fphl';
create unique index on fphl_series (source_key);
delete from core.series r where r.source_id = (select source_id from fphl_source)
  and r.source_key like 'wpfphl:series:%' and not exists (select 1 from fphl_series x where x.source_key = r.source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, round_name, round_no, winner_ts, loser_ts, winner_ts,
       winner_wins, loser_wins, (select source_id from fphl_source), source_key
from fphl_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
                        excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

select (select count(*) from fphl_standings) as standings,
       (select count(*) from fphl_series) as series,
       (select count(*) from fphl_champions) as champions;
commit;
