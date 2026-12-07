-- Standings and Turner Cup series (English Wikipedia, CC BY-SA 4.0) for both IHL eras. Runs after 244.
-- Round-robin groups have no head-to-head series. The raw archive retains their tables and game scores.
begin;

create temp table ihl_comp_source as select source_id from meta.source where code = 'wikipedia';

create temp table ihl_comp_seed (club text, league text, first_year int, last_year int, franchise text, country text, display text, note text, location text, nickname text);
\copy ihl_comp_seed from 'db/seed/hockey_minor_club.csv' with (format csv, header true)
create temp table ihl_comp_teams as
select m.club, m.league, s.start_year, s.season_id, ts.team_season_id, f.source_key as franchise_key
from ihl_comp_seed m
join core.season s on s.league_code = m.league and s.start_year between m.first_year and m.last_year
join core.franchise f on f.source_id = (select source_id from ihl_comp_source)
  and f.source_key = case when m.franchise like 'new:%' then 'ihl:' || substring(m.franchise from 5) else m.franchise end
join core.team_season ts on ts.season_id = s.season_id and ts.franchise_id = f.franchise_id
where m.league in ('ihl', 'ihl2');
create unique index on ihl_comp_teams (league, start_year, club);

create temp table ihl_standings as
select w.*, t.season_id, t.team_season_id,
       coalesce(s.regular_ends_on, make_date(w.season + 1, 5, 1)) as as_of,
       'wp' || w.league || ':standing:' || w.season || ':' || t.franchise_key as source_key,
       case when w.otl is not null or w.sol is not null then coalesce(w.otl, 0) + coalesce(w.sol, 0) end as ot_total
from legacy_wikipedia_hockey_minor.standing w
join ihl_comp_teams t on t.league = w.league and t.start_year = w.season and t.club = w.team
join core.season s on s.season_id = t.season_id;

update core.season s set games_per_team = x.gp, ties_allowed = x.ties
from (select season_id, max(gp) as gp, coalesce(max(t), 0) > 0 as ties from ihl_standings group by season_id) x
where s.season_id = x.season_id and (s.games_per_team, s.ties_allowed) is distinct from (x.gp, x.ties);

delete from meta.data_issue where source_id = (select source_id from ihl_comp_source) and issue like 'IHL standings:%';
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select (select source_id from ihl_comp_source), 'standing', source_key,
       format('IHL standings: %s is printed with %s games and %s decisions', team, gp, w + l + coalesce(t, 0) + coalesce(ot_total, 0)),
       'Standing left in the legacy table'
from ihl_standings where gp <> w + l + coalesce(t, 0) + coalesce(ot_total, 0)
union all
select (select source_id from ihl_comp_source), 'standing', source_key,
       format('IHL standings: %s has %s points as printed and %s from its record', team, pts, 2 * w + coalesce(t, 0) + coalesce(ot_total, 0)),
       'Kept as published'
from ihl_standings where pts <> 2 * w + coalesce(t, 0) + coalesce(ot_total, 0)
union all
select (select source_id from ihl_comp_source), 'standing', league || ':' || season || ':league',
       format('IHL standings: totals for %s have %s wins, %s losses, %s goals for and %s goals against', season, wins, losses, gf, ga),
       'Kept as published'
from (select league, season, sum(w) wins, sum(l + coalesce(ot_total, 0)) losses, sum(gf) gf, sum(ga) ga
      from ihl_standings group by league, season) x
where wins <> losses or gf <> ga;

delete from meta.data_issue where source_id = (select source_id from ihl_comp_source) and issue like 'IHL playoffs:%';
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select (select source_id from ihl_comp_source), 'series', league || ':' || season || ':final',
       'IHL playoffs: ' || row_text, 'Kept the season article result'
from legacy_wikipedia_hockey_minor.unparsed where league in ('ihl', 'ihl2') and page = 'final';

delete from ihl_standings where gp <> w + l + coalesce(t, 0) + coalesce(ot_total, 0);
delete from core.standing st
where st.source_id = (select source_id from ihl_comp_source)
  and st.source_key ~ '^wpihl2?:standing:'
  and not exists (select 1 from ihl_standings w where w.source_key = st.source_key and w.as_of = st.as_of);
insert into core.standing (team_season_id, phase, as_of, source_id, games_played, wins, losses, ties, ot_losses,
                           shootout_losses, points, points_for, points_against, win_pct, points_pct, division_rank, league_rank, is_final, source_key)
select team_season_id, 'regular', as_of, (select source_id from ihl_comp_source), gp, w, l, t, ot_total,
       sol, pts, gf, ga, round(w::numeric / nullif(gp, 0), 4), round(pts::numeric / nullif(2 * gp, 0), 4),
       case when division <> 'Overall' or conference is not null then rank_in_table end,
       case when division = 'Overall' and conference is null then rank_in_table end, true, source_key
from ihl_standings
on conflict (team_season_id, phase, as_of, source_id) do update
set games_played = excluded.games_played, wins = excluded.wins, losses = excluded.losses, ties = excluded.ties,
    ot_losses = excluded.ot_losses, shootout_losses = excluded.shootout_losses, points = excluded.points,
    points_for = excluded.points_for, points_against = excluded.points_against, win_pct = excluded.win_pct,
    points_pct = excluded.points_pct, division_rank = excluded.division_rank, league_rank = excluded.league_rank, is_final = excluded.is_final
where core.standing.source_key = excluded.source_key;

insert into core.award (league_code, code, name, kind, description, first_season, source_id)
select league, league || '_turner_cup', 'Turner Cup', 'championship', 'IHL playoff championship',
       min(season), (select source_id from ihl_comp_source)
from legacy_wikipedia_hockey_minor.season where league in ('ihl', 'ihl2') group by league
on conflict (code) do update set first_season = excluded.first_season;

create temp table ihl_champions as
select a.award_id, t.season_id, t.team_season_id, coalesce(i.full_name, w.champion) as winner_name,
       'wp' || w.league || ':turner:' || w.season as source_key
from legacy_wikipedia_hockey_minor.season w
join core.award a on a.code = w.league || '_turner_cup'
join ihl_comp_teams t on t.league = w.league and t.start_year = w.season and t.club = w.champion
join core.team_season ts using (team_season_id)
left join core.franchise_identity i using (franchise_identity_id);

delete from core.award_winner w where w.source_id = (select source_id from ihl_comp_source)
  and w.source_key ~ '^wpihl2?:turner:' and not exists (select 1 from ihl_champions c where c.source_key = w.source_key);
update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.winner_name
from ihl_champions c
where w.source_id = (select source_id from ihl_comp_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.winner_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, winner_name, (select source_id from ihl_comp_source), source_key
from ihl_champions c
where not exists (select 1 from core.award_winner w where w.source_id = (select source_id from ihl_comp_source) and w.source_key = c.source_key);

create temp table ihl_series as
select a.season_id, a.team_season_id as winner_ts, b.team_season_id as loser_ts, w.round_no,
       w.round_name || case when w.winner_goals is null then '' else format(' (%s %s–%s)', w.format, w.winner_goals, w.loser_goals) end as label,
       w.winner_wins, w.loser_wins,
       'wp' || w.league || ':series:' || w.season || ':' || w.round_name || ':' ||
          least(a.franchise_key, b.franchise_key) || ':' || greatest(a.franchise_key, b.franchise_key) as source_key
from legacy_wikipedia_hockey_minor.series w
join ihl_comp_teams a on a.league = w.league and a.start_year = w.season and a.club = w.winner
join ihl_comp_teams b on b.league = w.league and b.start_year = w.season and b.club = w.loser;
delete from core.series r where r.source_id = (select source_id from ihl_comp_source)
  and r.source_key ~ '^wpihl2?:series:' and not exists (select 1 from ihl_series x where x.source_key = r.source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, label, round_no, winner_ts, loser_ts, winner_ts, winner_wins, loser_wins, (select source_id from ihl_comp_source), source_key
from ihl_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
                        excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

select s.league_code,
       (select count(*) from ihl_standings t join core.season z using (season_id) where z.league_code = s.league_code) as standings,
       (select count(*) from ihl_series r join core.season z using (season_id) where z.league_code = s.league_code) as series,
       (select count(*) from ihl_champions c join core.season z using (season_id) where z.league_code = s.league_code) as champions
from (values ('ihl'), ('ihl2')) s(league_code);
commit;
