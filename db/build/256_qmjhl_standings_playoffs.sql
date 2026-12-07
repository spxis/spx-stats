-- QMJHL standings and championship playoffs from English Wikipedia (CC BY-SA 4.0).
-- Runs after 254. Date a current snapshot as printed and retain historically incomplete records.
begin;

create temp table qmjhl_comp_source as select source_id from meta.source where code = 'wikipedia';
create temp table qmjhl_comp_seed (club text, league text, first_year int, last_year int, franchise text,
                                country text, display text, note text, location text, nickname text);
\copy qmjhl_comp_seed from 'db/seed/hockey_qmjhl_club.csv' with (format csv, header true)
create temp table qmjhl_comp_teams as
select m.club, s.start_year, s.season_id, ts.team_season_id, f.source_key as franchise_key, i.full_name
from qmjhl_comp_seed m
join core.season s on s.league_code = m.league and s.start_year between m.first_year and m.last_year
join core.franchise f on f.source_id = (select source_id from qmjhl_comp_source) and f.source_key = m.franchise
join core.team_season ts on ts.season_id = s.season_id and ts.franchise_id = f.franchise_id
join core.franchise_identity i using (franchise_identity_id);
create unique index on qmjhl_comp_teams (start_year, club);

create temp table qmjhl_standings as
select w.*, t.season_id, t.team_season_id,
       coalesce(substring(w.src from 'as of (\d{4}-\d{2}-\d{2})$')::date, s.regular_ends_on, make_date(w.season + 1, 5, 1)) as as_of,
       'wpqmjhl:standing:' || w.season || ':' || t.franchise_key as source_key,
       case when w.otl is not null or w.sol is not null then coalesce(w.otl, 0) + coalesce(w.sol, 0) end as ot_total,
       w.w + w.l + coalesce(w.t, 0) + coalesce(w.otl, 0) + coalesce(w.sol, 0) as decisions,
       (w.src in ('standings table', 'conference standings table') or z.champion is not null) as is_final,
       case when w.division <> 'Overall' then w.rank_in_table end as division_rank,
       case when w.division = 'Overall' and w.conference is not null then w.rank_in_table end as conference_rank,
       coalesce(c.rank_in_table, case when w.division = 'Overall' and w.conference is null then w.rank_in_table end) as league_rank
from legacy_wikipedia_hockey_minor.standing w
join qmjhl_comp_teams t on t.start_year = w.season and t.club = w.team
join core.season s on s.season_id = t.season_id
join legacy_wikipedia_hockey_minor.season z using (league, season)
left join legacy_wikipedia_hockey_minor.standing c
  on (c.league, c.season, c.team) = (w.league, w.season, w.team) and c.division = 'Overall'
  and c.conference is null and w.division <> 'Overall'
where w.league = 'qmjhl' and w.src <> 'group membership'
  and (w.division <> 'Overall' or not exists (
    select 1 from legacy_wikipedia_hockey_minor.standing d
    where (d.league, d.season, d.team) = (w.league, w.season, w.team) and d.division <> 'Overall'
  ));
create unique index on qmjhl_standings (source_key);

update core.season s set games_per_team = x.gp, ties_allowed = x.ties
from (select season_id, max(gp) as gp, coalesce(max(t), 0) > 0 as ties
      from qmjhl_standings where is_final and season not in (1984, 2019, 2020) group by season_id) x
where s.season_id = x.season_id and (s.games_per_team, s.ties_allowed) is distinct from (x.gp, x.ties);

create temp table qmjhl_issues as
select 'standing'::text as entity_kind, source_key as entity_key,
       format('QMJHL standings: %s is printed with %s games and %s decisions', team, gp, decisions) as issue,
       'Published record retained without the inconsistent games-played total'::text as resolution
from qmjhl_standings where gp <> decisions
union all
select 'standing', source_key,
       format('QMJHL standings: %s has %s points as printed and %s from its record', team, pts, 2 * w + coalesce(t, 0) + coalesce(ot_total, 0)),
       'Kept as published'
from qmjhl_standings where pts <> 2 * w + coalesce(t, 0) + coalesce(ot_total, 0)
union all
select 'standing', 'wpqmjhl:standing:' || season,
       format('QMJHL standings: %s totals %s wins, %s losses, %s goals for and %s goals against', season, wins, losses, gf, ga),
       'Kept as published'
from (select season, sum(w) wins, sum(l + coalesce(ot_total, 0)) losses, sum(gf) gf, sum(ga) ga
      from qmjhl_standings group by season) x
where season <> 2026 and (wins <> losses or gf <> ga)
union all
select case when page = 'standings' then 'standing' else 'series' end,
       'wpqmjhl:' || case when page = 'standings' then 'standing:' else 'series:' end || season || ':' || page,
       'QMJHL ' || case when page = 'standings' then 'standings: ' else 'playoffs: ' end || row_text,
       case when page = 'final' then 'Kept the Gilles-Courteau Trophy article result'
            when page = 'games' then 'Game details remain in the source archive'
            else 'Retained the published result where its clubs and score match' end
from legacy_wikipedia_hockey_minor.unparsed
where league = 'qmjhl' and page in ('final', 'bracket', 'playoffs', 'champion', 'games', 'standings');

delete from meta.data_issue d
where d.source_id = (select source_id from qmjhl_comp_source) and d.entity_key like 'wpqmjhl:%'
  and not exists (select 1 from qmjhl_issues x where (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select distinct (select source_id from qmjhl_comp_source), x.entity_kind, x.entity_key, x.issue, x.resolution
from qmjhl_issues x
where not exists (select 1 from meta.data_issue d where d.source_id = (select source_id from qmjhl_comp_source)
                  and (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));

delete from core.standing st
where st.source_id = (select source_id from qmjhl_comp_source) and st.source_key like 'wpqmjhl:standing:%'
  and not exists (select 1 from qmjhl_standings w
                  where w.source_key = st.source_key and (w.as_of = st.as_of or not st.is_final));
insert into core.standing (team_season_id, phase, as_of, source_id, games_played, wins, losses, ties, ot_losses,
                           shootout_losses, points, points_for, points_against, win_pct, points_pct,
                           conference_rank, division_rank, league_rank, is_final, source_key)
select team_season_id, 'regular', as_of, (select source_id from qmjhl_comp_source),
       case when gp = decisions then gp end, w, l, t, ot_total, sol, pts, gf, ga,
       round(w::numeric / nullif(gp, 0), 4), round(pts::numeric / nullif(2 * gp, 0), 4),
       conference_rank, division_rank, league_rank,
       is_final, source_key
from qmjhl_standings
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
values ('qmjhl', 'qmjhl_gilles_courteau_trophy', 'Gilles-Courteau Trophy', 'championship', 'QMJHL playoff championship, originally the President’s Cup',
        1969, (select source_id from qmjhl_comp_source))
on conflict (code) do nothing;

create temp table qmjhl_champions as
select a.award_id, t.season_id, t.team_season_id, t.full_name,
       'wpqmjhl:champion:' || w.season as source_key
from legacy_wikipedia_hockey_minor.season w
join core.award a on a.code = 'qmjhl_gilles_courteau_trophy'
join qmjhl_comp_teams t on t.start_year = w.season and t.club = w.champion
where w.league = 'qmjhl';

delete from core.award_winner w where w.source_id = (select source_id from qmjhl_comp_source)
  and w.source_key like 'wpqmjhl:champion:%' and not exists (select 1 from qmjhl_champions c where c.source_key = w.source_key);
update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.full_name
from qmjhl_champions c
where w.source_id = (select source_id from qmjhl_comp_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.full_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, full_name, (select source_id from qmjhl_comp_source), source_key
from qmjhl_champions c
where not exists (select 1 from core.award_winner w where w.source_id = (select source_id from qmjhl_comp_source) and w.source_key = c.source_key);

create temp table qmjhl_series as
select a.season_id, a.team_season_id as winner_ts, b.team_season_id as loser_ts, w.round_no,
       w.round_name || case when w.winner_goals is not null then format(' (%s %s–%s)', w.format, w.winner_goals, w.loser_goals)
                            when w.format = 'default' then ' (default)' else '' end as label,
       w.winner_wins, w.loser_wins,
       'wpqmjhl:series:' || w.season || ':' || w.round_name || ':' ||
          least(a.franchise_key, b.franchise_key) || ':' || greatest(a.franchise_key, b.franchise_key) as source_key
from legacy_wikipedia_hockey_minor.series w
join qmjhl_comp_teams a on a.start_year = w.season and a.club = w.winner
join qmjhl_comp_teams b on b.start_year = w.season and b.club = w.loser
where w.league = 'qmjhl';
create unique index on qmjhl_series (source_key);
delete from core.series r where r.source_id = (select source_id from qmjhl_comp_source)
  and r.source_key like 'wpqmjhl:series:%' and not exists (select 1 from qmjhl_series x where x.source_key = r.source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, label, round_no, winner_ts, loser_ts, case when label not like '%(voided)%' then winner_ts end,
       winner_wins, loser_wins, (select source_id from qmjhl_comp_source), source_key
from qmjhl_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
                        excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

select (select count(*) from qmjhl_standings) as standings,
       (select count(*) from qmjhl_series) as series,
       (select count(*) from qmjhl_champions) as champions;
commit;
