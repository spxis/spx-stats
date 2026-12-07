-- SJHL standings and series from archived English Wikipedia season and club records (CC BY-SA 4.0).
-- Run after 400. Cup names follow the league's championship table.
begin;

create temp table sjhl_source as select source_id from meta.source where code = 'wikipedia';
create temp table sjhl_teams as
select s.start_year, s.season_id, t.team_season_id, t.franchise_id, f.source_key as franchise_key, i.full_name
from core.season s join core.team_season t using (season_id)
join core.franchise_identity i using (franchise_identity_id)
join core.franchise f on f.franchise_id = t.franchise_id
where s.league_code = 'sjhl';
create unique index on sjhl_teams (start_year, full_name);

create temp table sjhl_standings as
select distinct on (t.team_season_id) t.season_id, t.team_season_id, w.season, w.team,
       'wpsjhl:standing:' || w.season || ':' || t.franchise_key as source_key,
       case when w.season = 2020 then date '2021-03-23' else make_date(w.season + 1, 4, 1) end as as_of,
       w.gp, w.w, w.l, w.t, w.sol, w.pts, w.gf, w.ga,
       case when w.otl is not null or w.sol is not null then coalesce(w.otl, 0) + coalesce(w.sol, 0) end as ot_total,
       w.w + w.l + coalesce(w.t, 0) + coalesce(w.otl, 0) + coalesce(w.sol, 0) as decisions,
       max(nullif(w.rank_in_table, 0)) filter (where w.division = 'Overall') over by_club as league_rank,
       max(nullif(w.rank_in_table, 0)) filter (where w.division <> 'Overall') over by_club as division_rank,
       w.season < 2026 and w.season <> 2020 as is_final
from legacy_wikipedia_hockey_minor.standing w
join sjhl_teams t on t.start_year = w.season and t.full_name = w.team
where w.league = 'sjhl' and w.gp is not null
window by_club as (partition by t.team_season_id)
order by t.team_season_id, (w.division = 'Overall') desc, w.division;

delete from core.standing w where w.source_id = (select source_id from sjhl_source)
  and w.source_key like 'wpsjhl:standing:%' and not exists (select from sjhl_standings n
    where (n.team_season_id, n.as_of, n.source_key) = (w.team_season_id, w.as_of, w.source_key));

insert into core.standing (team_season_id, phase, as_of, source_id, games_played, wins, losses, ties,
                           ot_losses, shootout_losses, points, points_for, points_against, win_pct,
                           points_pct, division_rank, league_rank, is_final, source_key)
select team_season_id, 'regular', as_of, (select source_id from sjhl_source),
       case when gp = decisions then gp end, w, l, t, ot_total, sol, pts, gf, ga,
       round(w::numeric / nullif(gp, 0), 4), round(pts::numeric / nullif(2 * gp, 0), 4),
       division_rank, league_rank, is_final, source_key
from sjhl_standings
on conflict (team_season_id, phase, as_of, source_id) do update
set games_played = excluded.games_played, wins = excluded.wins, losses = excluded.losses, ties = excluded.ties,
    ot_losses = excluded.ot_losses, shootout_losses = excluded.shootout_losses, points = excluded.points,
    points_for = excluded.points_for, points_against = excluded.points_against, win_pct = excluded.win_pct,
    points_pct = excluded.points_pct, division_rank = excluded.division_rank, league_rank = excluded.league_rank,
    is_final = excluded.is_final
where core.standing.source_key = excluded.source_key
  and (core.standing.games_played, core.standing.wins, core.standing.losses, core.standing.ties, core.standing.ot_losses,
       core.standing.shootout_losses, core.standing.points, core.standing.points_for, core.standing.points_against,
       core.standing.win_pct, core.standing.points_pct, core.standing.division_rank, core.standing.league_rank, core.standing.is_final)
      is distinct from (excluded.games_played, excluded.wins, excluded.losses, excluded.ties, excluded.ot_losses,
       excluded.shootout_losses, excluded.points, excluded.points_for, excluded.points_against,
       excluded.win_pct, excluded.points_pct, excluded.division_rank, excluded.league_rank, excluded.is_final);

create temp table sjhl_issues as
select 'standing'::text as entity_kind, source_key as entity_key,
       format('%s: the article gives %s games and %s decisions', team, gp, decisions) as issue,
       'Retained the published record with games played blank'::text as resolution
from sjhl_standings where gp <> decisions
union all
select page, 'wpsjhl:' || page || ':' || season || ':' || md5(row_text), row_text, 'See the archived Wikipedia revisions'
from legacy_wikipedia_hockey_minor.unparsed where league = 'sjhl';
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select (select source_id from sjhl_source), i.entity_kind, i.entity_key, i.issue, i.resolution
from sjhl_issues i where not exists (select from meta.data_issue d where d.source_id = (select source_id from sjhl_source)
  and (d.entity_kind, d.entity_key, d.issue) = (i.entity_kind, i.entity_key, i.issue));

insert into core.award (league_code, code, name, kind, description, first_season, source_id) values
  ('sjhl', 'sjhl_championship', 'Canterra Seeds Cup', 'championship', 'Saskatchewan Junior Hockey League playoff champion', 1968, (select source_id from sjhl_source)),
  ('sjhl', 'sjhl_regular_season', 'Regular season first place', 'team_award', 'First overall in the SJHL regular season', 1968, (select source_id from sjhl_source))
on conflict (code) do nothing;

insert into core.award_name (award_id, seasons, name, source_id)
select a.award_id, e.seasons, e.name, a.source_id
from core.award a cross join (values
  (int4range(1968, 1998), 'Hanbidge Cup'), (int4range(1998, 2004), 'Membercare Cup'),
  (int4range(2004, 2009), 'Credential Cup'), (int4range(2009, 2011), 'Credit Union Cup'),
  (int4range(2011, 2022), 'Canalta Cup'), (int4range(2022, null), 'Canterra Seeds Cup')
) e(seasons, name) where a.code = 'sjhl_championship'
on conflict do nothing;

create temp table sjhl_winners as
select a.award_id, t.season_id, t.team_season_id, t.full_name as winner_name,
       'wpsjhl:champion:' || w.season as source_key
from legacy_wikipedia_hockey_minor.season w
join sjhl_teams t on t.start_year = w.season and t.full_name = w.champion
join core.award a on a.code = 'sjhl_championship'
where w.league = 'sjhl'
union all
select a.award_id, t.season_id, t.team_season_id, t.full_name,
       'wpsjhl:regular:' || w.season || ':' || t.franchise_key
from legacy_wikipedia_hockey_minor.season w
join sjhl_teams t on t.start_year = w.season and t.full_name = any(w.regular_champions)
join core.award a on a.code = 'sjhl_regular_season'
where w.league = 'sjhl';

delete from core.award_winner w where w.source_id = (select source_id from sjhl_source)
  and (w.source_key like 'wpsjhl:champion:%' or w.source_key like 'wpsjhl:regular:%')
  and not exists (select from sjhl_winners x where x.source_key = w.source_key);

update core.award_winner w set team_season_id = x.team_season_id, winner_name = x.winner_name
from sjhl_winners x where w.source_id = (select source_id from sjhl_source) and w.source_key = x.source_key
  and (w.team_season_id, w.winner_name) is distinct from (x.team_season_id, x.winner_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, winner_name, (select source_id from sjhl_source), source_key
from sjhl_winners x where not exists (select from core.award_winner w
  where w.source_id = (select source_id from sjhl_source) and w.source_key = x.source_key)
on conflict (award_id, season_id, winner_name, source_id) do nothing;

create temp table sjhl_series as
select a.season_id, a.team_season_id as team_a, b.team_season_id as team_b,
       w.round_name, w.round_no, w.winner_wins, w.loser_wins, w.format,
       'wpsjhl:series:' || w.season || ':' || least(a.franchise_key, b.franchise_key) || ':' || greatest(a.franchise_key, b.franchise_key) as source_key
from legacy_wikipedia_hockey_minor.series w
join sjhl_teams a on a.start_year = w.season and a.full_name = w.winner
join sjhl_teams b on b.start_year = w.season and b.full_name = w.loser
where w.league = 'sjhl';
create unique index on sjhl_series (source_key);

insert into ingest.row_id_map (tbl, natural_key, row_id)
select 'core.series', r.source_id::text || '/' || r.source_key, r.series_id
from core.series r where r.source_id = (select source_id from sjhl_source) and r.source_key like 'wpsjhl:series:%'
on conflict do nothing;

delete from core.series r where r.source_id = (select source_id from sjhl_source)
  and r.source_key like 'wpsjhl:series:%' and not exists (select from sjhl_series n where n.source_key = r.source_key)
  and not exists (select from core.game g where g.series_id = r.series_id);

insert into core.series (series_id, season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
overriding system value
select coalesce(m.row_id, nextval(pg_get_serial_sequence('core.series', 'series_id'))),
       season_id, round_name, round_no, team_a, team_b,
       case when format <> 'incomplete' then team_a end,
       winner_wins, loser_wins, (select source_id from sjhl_source), source_key
from sjhl_series s left join ingest.row_id_map m on m.tbl = 'core.series'
  and m.natural_key = (select source_id::text from sjhl_source) || '/' || s.source_key
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
  is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
       excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

select (select count(*) from sjhl_standings) as standings,
       (select count(*) from sjhl_series) as series,
       (select count(*) from sjhl_winners where source_key like 'wpsjhl:champion:%') as champions,
       (select count(*) from sjhl_winners where source_key like 'wpsjhl:regular:%') as regular_season_winners;
commit;
