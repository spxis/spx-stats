-- BCHL standings and championship playoffs from English Wikipedia (CC BY-SA 4.0).
-- Runs after 360. Retain the source standings even when only some clubs' records survived.
begin;

create temp table bchl_comp_source as select source_id from meta.source where code = 'wikipedia';
create temp table bchl_comp_seed (franchise text, first_year int, last_year int, display text,
                                 location text, nickname text, country text, article_title text);
\copy bchl_comp_seed from 'db/seed/hockey_bchl_club.csv' with (format csv, header true)
create temp table bchl_comp_teams as
select m.display as club, s.start_year, s.season_id, ts.team_season_id, f.source_key as franchise_key, i.full_name
from bchl_comp_seed m
join core.season s on s.league_code = 'bchl' and s.start_year between m.first_year and m.last_year
join core.franchise f on f.source_id = (select source_id from bchl_comp_source) and f.source_key = m.franchise
join core.team_season ts on ts.season_id = s.season_id and ts.franchise_id = f.franchise_id
join core.franchise_identity i using (franchise_identity_id);
create unique index on bchl_comp_teams (start_year, club);

create temp table bchl_standings as
select w.*, t.season_id, t.team_season_id,
       coalesce(s.regular_ends_on, make_date(w.season + 1, 5, 1)) as as_of,
       'wpbchl:standing:' || w.season || ':' || t.franchise_key as source_key,
       case when w.otl is not null or w.sol is not null then coalesce(w.otl, 0) + coalesce(w.sol, 0) end as ot_total,
       w.w + w.l + coalesce(w.t, 0) + coalesce(w.otl, 0) + coalesce(w.sol, 0) as decisions,
       true as is_final
from legacy_wikipedia_hockey_minor.standing w
join bchl_comp_teams t on t.start_year = w.season and t.club = w.team
join core.season s on s.season_id = t.season_id
where w.league = 'bchl';
create unique index on bchl_standings (source_key);

create temp table bchl_issues as
select 'standing'::text as entity_kind, source_key as entity_key,
       format('BCHL standings: %s is printed with %s games and %s decisions', team, gp, decisions) as issue,
       'Published record retained without the inconsistent games-played total'::text as resolution
from bchl_standings where gp <> decisions
union all
select 'standing', source_key,
       format('BCHL standings: %s has %s points as printed and %s from its record', team, pts, 2 * w + coalesce(t, 0) + coalesce(ot_total, 0)),
       'Kept as published'
from bchl_standings where pts <> 2 * w + coalesce(t, 0) + coalesce(ot_total, 0)
union all
select case when page = 'standing' then 'standing' when page = 'playoffs' then 'series' else 'award' end,
       'wpbchl:source:' || season || ':' || page, row_text,
       'See the published league, season and club histories'
from legacy_wikipedia_hockey_minor.unparsed
where league = 'bchl';

delete from meta.data_issue d
where d.source_id = (select source_id from bchl_comp_source) and d.entity_key like 'wpbchl:%'
  and not exists (select 1 from bchl_issues x where (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select distinct (select source_id from bchl_comp_source), x.entity_kind, x.entity_key, x.issue, x.resolution
from bchl_issues x
where not exists (select 1 from meta.data_issue d where d.source_id = (select source_id from bchl_comp_source)
                  and (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));

delete from core.standing st
where st.source_id = (select source_id from bchl_comp_source) and st.source_key like 'wpbchl:standing:%'
  and not exists (select 1 from bchl_standings w where (w.source_key, w.as_of) = (st.source_key, st.as_of));
insert into core.standing (team_season_id, phase, as_of, source_id, games_played, wins, losses, ties, ot_losses,
                           shootout_losses, points, points_for, points_against, win_pct, points_pct,
                           conference_rank, division_rank, league_rank, is_final, source_key)
select team_season_id, 'regular', as_of, (select source_id from bchl_comp_source),
       case when gp = decisions then gp end, w, l, t, ot_total, sol, pts, gf, ga,
       round(w::numeric / nullif(gp, 0), 4), round(pts::numeric / nullif(2 * gp, 0), 4),
       case when conference is not null and (division = 'Overall' or src like 'conference rank: %') then rank_in_table end,
       case when division <> 'Overall' and src not like 'conference rank: %' then rank_in_table end,
       case when division = 'Overall' and conference is null then rank_in_table end,
       is_final, source_key
from bchl_standings
on conflict (team_season_id, phase, as_of, source_id) do update
set games_played = excluded.games_played, wins = excluded.wins, losses = excluded.losses, ties = excluded.ties,
    ot_losses = excluded.ot_losses, shootout_losses = excluded.shootout_losses, points = excluded.points,
    points_for = excluded.points_for, points_against = excluded.points_against, win_pct = excluded.win_pct,
    points_pct = excluded.points_pct, conference_rank = excluded.conference_rank, division_rank = excluded.division_rank,
    league_rank = excluded.league_rank, is_final = excluded.is_final
where core.standing.source_key = excluded.source_key
  and (core.standing.games_played, core.standing.wins, core.standing.losses, core.standing.ties, core.standing.ot_losses,
       core.standing.shootout_losses, core.standing.points, core.standing.points_for, core.standing.points_against,
       core.standing.win_pct, core.standing.points_pct, core.standing.conference_rank, core.standing.division_rank,
       core.standing.league_rank, core.standing.is_final)
      is distinct from
      (excluded.games_played, excluded.wins, excluded.losses, excluded.ties, excluded.ot_losses, excluded.shootout_losses,
       excluded.points, excluded.points_for, excluded.points_against, excluded.win_pct, excluded.points_pct,
       excluded.conference_rank, excluded.division_rank, excluded.league_rank, excluded.is_final);

insert into core.award (league_code, code, name, kind, description, first_season, source_id)
values
  ('bchl', 'bchl_fred_page_cup', 'Rogers BCHL Cup', 'championship',
   'BCHL playoff championship, formerly the Fred Page Cup', 1961, (select source_id from bchl_comp_source)),
  ('bchl', 'bchl_regular_season', 'BCHL regular-season champion', 'team_award',
   'The published regular-season winner, including separate divisional winners where named', 1961,
   (select source_id from bchl_comp_source))
on conflict (code) do nothing;

insert into core.award_name (award_id, seasons, name, source_id)
select award_id, int4range(1961, 2025), 'Fred Page Cup', (select source_id from bchl_comp_source)
from core.award where code = 'bchl_fred_page_cup'
on conflict do nothing;

create temp table bchl_champions as
select a.award_id, t.season_id, t.team_season_id, t.full_name,
       'wpbchl:champion:' || w.season as source_key
from legacy_wikipedia_hockey_minor.season w
join core.award a on a.code = 'bchl_fred_page_cup'
join bchl_comp_teams t on t.start_year = w.season and t.club = w.champion
where w.league = 'bchl'
union all
select a.award_id, t.season_id, t.team_season_id, t.full_name,
       'wpbchl:champion:regular:' || w.season || ':' || t.franchise_key
from legacy_wikipedia_hockey_minor.season w
join core.award a on a.code = 'bchl_regular_season'
join bchl_comp_teams t on t.start_year = w.season and t.club = any(w.regular_champions)
where w.league = 'bchl';

delete from core.award_winner w where w.source_id = (select source_id from bchl_comp_source)
  and w.source_key like 'wpbchl:champion:%' and not exists (select 1 from bchl_champions c where c.source_key = w.source_key);
update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.full_name
from bchl_champions c
where w.source_id = (select source_id from bchl_comp_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.full_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, full_name, (select source_id from bchl_comp_source), source_key
from bchl_champions c
where not exists (select 1 from core.award_winner w where w.source_id = (select source_id from bchl_comp_source) and w.source_key = c.source_key);

create temp table bchl_series as
select a.season_id, a.team_season_id as winner_ts, b.team_season_id as loser_ts, w.round_no,
       w.round_name || case when w.winner_goals is not null then format(' (%s %s–%s)', w.format, w.winner_goals, w.loser_goals)
                            when w.format = 'default' then ' (default)' else '' end as label,
       w.winner_wins, w.loser_wins,
       'wpbchl:series:' || w.season || ':' || w.round_name || ':' ||
          least(a.franchise_key, b.franchise_key) || ':' || greatest(a.franchise_key, b.franchise_key) as source_key
from legacy_wikipedia_hockey_minor.series w
join bchl_comp_teams a on a.start_year = w.season and a.club = w.winner
join bchl_comp_teams b on b.start_year = w.season and b.club = w.loser
where w.league = 'bchl';
create unique index on bchl_series (source_key);
delete from core.series r where r.source_id = (select source_id from bchl_comp_source)
  and r.source_key like 'wpbchl:series:%' and not exists (select 1 from bchl_series x where x.source_key = r.source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, label, round_no, winner_ts, loser_ts, case when label not like '%(voided)%' then winner_ts end,
       winner_wins, loser_wins, (select source_id from bchl_comp_source), source_key
from bchl_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
                        excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

select (select count(*) from bchl_standings) as standings,
       (select count(*) from bchl_series) as series,
       (select count(*) from bchl_champions) as champions;
commit;
