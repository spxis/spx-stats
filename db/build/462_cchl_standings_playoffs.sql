-- CCHL standings and league titles from English Wikipedia (CC BY-SA 4.0).
-- Run after 460 and the archived CCHL legacy load.
begin;

create temp table cchl_source as select source_id from meta.source where code = 'wikipedia';
create temp table cchl_teams as
select s.start_year, s.season_id, t.team_season_id, f.source_key as franchise_key, i.full_name
from core.season s join core.team_season t using (season_id)
join core.franchise f on f.franchise_id = t.franchise_id
join core.franchise_identity i using (franchise_identity_id)
where s.league_code = 'cchl';
create unique index on cchl_teams (start_year, full_name);

do $$
begin
  if exists (select from legacy_wikipedia_hockey_minor.team_season w
    where w.league = 'cchl' and not exists (
      select from cchl_teams t where (t.start_year, t.full_name) = (w.season, w.team_name)
    )) then
    raise exception 'A published CCHL team season has no club identity';
  end if;
end $$;

create temp table cchl_standings as
select distinct on (t.team_season_id) w.*, t.season_id, t.team_season_id,
       coalesce(s.regular_ends_on, make_date(w.season + 1, 5, 1)) as as_of,
       'wpcchl:standing:' || w.season || ':' || t.franchise_key as source_key,
       case when w.otl is not null or w.sol is not null then coalesce(w.otl, 0) + coalesce(w.sol, 0) end as ot_total,
       w.w + w.l + coalesce(w.t, 0) + coalesce(w.otl, 0) + coalesce(w.sol, 0) as decisions,
       nullif(o.rank_in_table, 0) as overall_rank
from legacy_wikipedia_hockey_minor.standing w
join cchl_teams t on (w.season, w.team) = (t.start_year, t.full_name)
join core.season s on s.season_id = t.season_id
left join legacy_wikipedia_hockey_minor.standing o
  on (o.league, o.season, o.team) = (w.league, w.season, w.team) and o.division = 'Overall'
where w.league = 'cchl'
order by t.team_season_id, (w.division = 'Overall'), w.division;

insert into core.standing (team_season_id, phase, as_of, source_id, games_played, wins, losses, ties, ot_losses,
                           shootout_losses, points, points_for, points_against, win_pct, points_pct,
                           division_rank, league_rank, is_final, source_key)
select team_season_id, 'regular', as_of, (select source_id from cchl_source),
       case when gp = decisions then gp end, w, l, t, ot_total, sol, pts, gf, ga,
       round(w::numeric / nullif(gp, 0), 4), round(pts::numeric / nullif(2 * gp, 0), 4),
       case when division <> 'Overall' then nullif(rank_in_table, 0) end, overall_rank, true, source_key
from cchl_standings
on conflict (team_season_id, phase, as_of, source_id) do update
set games_played = excluded.games_played, wins = excluded.wins, losses = excluded.losses, ties = excluded.ties,
    ot_losses = excluded.ot_losses, shootout_losses = excluded.shootout_losses, points = excluded.points,
    points_for = excluded.points_for, points_against = excluded.points_against, win_pct = excluded.win_pct,
    points_pct = excluded.points_pct, division_rank = excluded.division_rank, league_rank = excluded.league_rank
where core.standing.source_key = excluded.source_key;

delete from core.standing st
where st.source_id = (select source_id from cchl_source) and st.source_key like 'wpcchl:standing:%'
  and not exists (select from cchl_standings w where (w.source_key, w.as_of) = (st.source_key, st.as_of));

insert into core.award (league_code, code, name, kind, description, first_season, source_id)
values ('cchl', 'cchl_bogart_cup', 'Bogart Cup', 'championship', 'League playoff championship, also called the Art Bogart Cup',
        1961, (select source_id from cchl_source)),
       ('cchl', 'cchl_regular_season', 'Regular Season Champion', 'team_award', 'First overall in the published regular-season results',
        null, (select source_id from cchl_source))
on conflict (code) do nothing;

create temp table cchl_winners as
select a.award_id, t.season_id, t.team_season_id, t.full_name,
       'wpcchl:champion:' || w.season as source_key
from legacy_wikipedia_hockey_minor.season w
join cchl_teams t on (t.start_year, t.full_name) = (w.season, w.champion)
join core.award a on a.code = 'cchl_bogart_cup'
where w.league = 'cchl'
union all
select a.award_id, t.season_id, t.team_season_id, t.full_name,
       'wpcchl:regular:' || w.season || ':' || t.franchise_key
from legacy_wikipedia_hockey_minor.season w
join cchl_teams t on t.start_year = w.season and t.full_name = any(w.regular_champions)
join core.award a on a.code = 'cchl_regular_season'
where w.league = 'cchl';

delete from core.award_winner w where w.source_id = (select source_id from cchl_source)
  and (w.source_key like 'wpcchl:champion:%' or w.source_key like 'wpcchl:regular:%')
  and not exists (select from cchl_winners c where c.source_key = w.source_key);
update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.full_name
from cchl_winners c
where w.source_id = (select source_id from cchl_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.full_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, full_name, (select source_id from cchl_source), source_key
from cchl_winners c
where not exists (select from core.award_winner w where w.source_id = (select source_id from cchl_source) and w.source_key = c.source_key);

create temp table cchl_series as
select a.season_id, a.team_season_id as winner_ts, b.team_season_id as loser_ts, w.round_no,
       w.round_name, w.format, w.winner_wins, w.loser_wins,
       'wpcchl:series:' || w.season || ':' || coalesce(w.round_no::text, 'cancelled') || ':' ||
          least(a.franchise_key, b.franchise_key) || ':' || greatest(a.franchise_key, b.franchise_key) as source_key
from legacy_wikipedia_hockey_minor.series w
join cchl_teams a on (a.start_year, a.full_name) = (w.season, w.winner)
join cchl_teams b on (b.start_year, b.full_name) = (w.season, w.loser)
where w.league = 'cchl';
create unique index on cchl_series (source_key);

delete from core.series r where r.source_id = (select source_id from cchl_source)
  and r.source_key like 'wpcchl:series:%' and not exists (select from cchl_series x where x.source_key = r.source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, round_name, round_no, winner_ts, loser_ts, case when format <> 'cancelled' then winner_ts end,
       winner_wins, loser_wins, (select source_id from cchl_source), source_key
from cchl_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
                        excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

create temp table cchl_issues as
select page as entity_kind, 'wpcchl:review:' || season || ':' || page as entity_key,
       row_text as issue, 'Preferred the season article where available' as resolution
from legacy_wikipedia_hockey_minor.unparsed where league = 'cchl'
union all
select 'standing', source_key, format('%s: %s games and %s decisions were printed', team, gp, decisions),
       'Retained the published record without games played'
from cchl_standings where gp <> decisions;

delete from meta.data_issue d
where d.source_id = (select source_id from cchl_source) and d.entity_key like 'wpcchl:%'
  and not exists (select from cchl_issues x where (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select distinct (select source_id from cchl_source), x.entity_kind, x.entity_key, x.issue, x.resolution
from cchl_issues x
where not exists (select from meta.data_issue d where d.source_id = (select source_id from cchl_source)
                  and (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));

select (select count(*) from cchl_standings) as standings,
       (select count(*) from cchl_series) as series,
       (select count(*) from cchl_winners) as title_winners;
commit;
