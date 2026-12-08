-- Maritime junior standings, playoffs and champions from English Wikipedia (CC BY-SA 4.0).
begin;

create temp table mhl_source as select source_id from meta.source where code = 'wikipedia';
create temp table mhl_seed (club text, first_year int, last_year int, franchise text, country text,
                            location text, nickname text, article text, aliases text);
\copy mhl_seed from 'db/seed/hockey_mhl_club.csv' with (format csv, header true)
create temp table mhl_items (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy mhl_items from 'db/seed/hockey_mhl_club_ids.csv' with (format csv, header true)

create temp table mhl_teams as
select distinct m.club, s.start_year, s.season_id, t.team_season_id, m.franchise
from mhl_seed m
join core.season s on s.league_code = 'mhl' and s.start_year between m.first_year and m.last_year
join core.team_season t on t.season_id = s.season_id
join core.franchise f on f.franchise_id = t.franchise_id
where (f.source_id = (select source_id from mhl_source) and f.source_key = m.franchise)
   or exists (select 1 from mhl_items h
              join meta.source w on w.code = 'wikidata'
              join core.external_id x on x.source_id = w.source_id and x.entity_kind = 'franchise' and x.external_key = h.qid
              where h.franchise_key = m.franchise and x.entity_id = f.franchise_id);
create unique index on mhl_teams (start_year, club);

create temp table mhl_standings as
select w.*, t.team_season_id,
       coalesce(s.regular_ends_on, make_date(w.season + 1, 5, 1)) as as_of,
       'wpmhl:standing:' || w.season || ':' || t.franchise as source_key,
       case when w.otl is not null or w.sol is not null then coalesce(w.otl, 0) + coalesce(w.sol, 0) end as ot_total,
       w.w + w.l + coalesce(w.t, 0) + coalesce(w.otl, 0) + coalesce(w.sol, 0) as decisions
from legacy_wikipedia_hockey_minor.standing w
join mhl_teams t on (t.start_year, t.club) = (w.season, w.team)
join core.season s on s.season_id = t.season_id
where w.league = 'mhl' and (w.w is not null or w.l is not null);

create temp table mhl_issues as
select 'standing'::text as kind, source_key as key,
       format('%s has %s games and %s decisions at %s', team, gp, decisions, src) as issue,
       'Kept the published record without the inconsistent games-played total'::text as resolution
from mhl_standings where gp <> decisions
union all
select case when page = 'standings' then 'standing' else 'series' end,
       'wpmhl:' || page || ':' || season, row_text, 'See the archived Wikipedia revisions'
from legacy_wikipedia_hockey_minor.unparsed where league = 'mhl';
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select distinct (select source_id from mhl_source), x.kind, x.key, x.issue, x.resolution
from mhl_issues x
where not exists (select 1 from meta.data_issue d where d.source_id = (select source_id from mhl_source)
                  and (x.kind, x.key, x.issue) = (d.entity_kind, d.entity_key, d.issue));

insert into core.standing (team_season_id, phase, as_of, source_id, games_played, wins, losses, ties, ot_losses,
                           shootout_losses, points, points_for, points_against, overtime_wins, shootout_wins,
                           points_pct, division_rank, league_rank, is_final, source_key)
select team_season_id, 'regular', as_of, (select source_id from mhl_source),
       case when gp = decisions then gp end, w, l, t, ot_total, sol, pts, gf, ga, overtime_wins, shootout_wins, points_pct,
       case when division <> 'Overall' then nullif(rank_in_table, 0) end,
       coalesce(printed_league_rank, case when division = 'Overall' then nullif(rank_in_table, 0) end),
       season <> 2020, source_key
from mhl_standings
on conflict (team_season_id, phase, as_of, source_id) do update
set games_played = excluded.games_played, wins = excluded.wins, losses = excluded.losses, ties = excluded.ties,
    ot_losses = excluded.ot_losses, shootout_losses = excluded.shootout_losses, points = excluded.points,
    points_for = excluded.points_for, points_against = excluded.points_against, overtime_wins = excluded.overtime_wins,
    shootout_wins = excluded.shootout_wins, points_pct = excluded.points_pct,
    division_rank = excluded.division_rank, league_rank = excluded.league_rank, is_final = excluded.is_final
where core.standing.source_key = excluded.source_key
  and (core.standing.games_played, core.standing.wins, core.standing.losses, core.standing.ties, core.standing.ot_losses,
       core.standing.shootout_losses, core.standing.points, core.standing.points_for, core.standing.points_against,
       core.standing.overtime_wins, core.standing.shootout_wins, core.standing.points_pct,
       core.standing.division_rank, core.standing.league_rank, core.standing.is_final)
      is distinct from
      (excluded.games_played, excluded.wins, excluded.losses, excluded.ties, excluded.ot_losses,
       excluded.shootout_losses, excluded.points, excluded.points_for, excluded.points_against,
       excluded.overtime_wins, excluded.shootout_wins, excluded.points_pct,
       excluded.division_rank, excluded.league_rank, excluded.is_final);

insert into core.award (league_code, code, name, kind, first_season, source_id) values
  ('mhl', 'mhl_championship', 'Metalfab MHL Cup', 'championship', 1967, (select source_id from mhl_source)),
  ('mhl', 'mhl_regular_season', 'Regular-season championship', 'team_award', null, (select source_id from mhl_source))
on conflict (code) do nothing;

insert into core.award_name (award_id, seasons, name, source_id)
select a.award_id, int4range(v.first_year, v.end_year), v.name, (select source_id from mhl_source)
from core.award a cross join (values
  (1967, 1976, 'Metro Valley Jr. B Championship'),
  (1976, 1991, 'Metro Valley Jr. A Championship'),
  (1991, 2006, 'Callaghan Cup'),
  (2006, 2018, 'Kent Cup'),
  (2018, 2022, 'Canadian Tire Cup')
) v(first_year, end_year, name)
where a.code = 'mhl_championship'
on conflict do nothing;

create temp table mhl_champions as
select a.award_id, t.season_id, t.team_season_id, t.club,
       'wpmhl:champion:' || w.season as source_key
from legacy_wikipedia_hockey_minor.season w
join mhl_teams t on (t.start_year, t.club) = (w.season, w.champion)
join core.award a on a.code = 'mhl_championship'
where w.league = 'mhl'
union all
select a.award_id, t.season_id, t.team_season_id, t.club,
       'wpmhl:regular:' || w.season || ':' || t.franchise
from legacy_wikipedia_hockey_minor.season w
cross join lateral unnest(w.regular_champions) as rc(club)
join mhl_teams t on (t.start_year, t.club) = (w.season, rc.club)
join core.award a on a.code = 'mhl_regular_season'
where w.league = 'mhl';

delete from core.award_winner w
where w.source_id = (select source_id from mhl_source)
  and (w.source_key like 'wpmhl:champion:%' or w.source_key like 'wpmhl:regular:%')
  and not exists (select from mhl_champions c where c.source_key = w.source_key);
update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.club
from mhl_champions c
where w.source_id = (select source_id from mhl_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.club);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, club, (select source_id from mhl_source), source_key
from mhl_champions c
where not exists (select 1 from core.award_winner w where w.source_id = (select source_id from mhl_source) and w.source_key = c.source_key);

create temp table mhl_series as
select a.season_id, a.team_season_id as winner_ts, b.team_season_id as loser_ts, w.round_no,
       w.round_name as label,
       w.winner_wins, w.loser_wins, w.format,
       'wpmhl:series:' || w.season || ':' ||
          least(a.franchise, b.franchise) || ':' || greatest(a.franchise, b.franchise) as source_key
from legacy_wikipedia_hockey_minor.series w
join mhl_teams a on (a.start_year, a.club) = (w.season, w.winner)
join mhl_teams b on (b.start_year, b.club) = (w.season, w.loser)
where w.league = 'mhl';
create unique index on mhl_series (source_key);
delete from core.series r where r.source_id = (select source_id from mhl_source)
  and r.source_key like 'wpmhl:series:%' and not exists (select 1 from mhl_series x where x.source_key = r.source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, label, round_no, winner_ts, loser_ts, case when format is distinct from 'unfinished' then winner_ts end,
       winner_wins, loser_wins, (select source_id from mhl_source), source_key
from mhl_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
                        excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

select (select count(*) from mhl_standings) as standings,
       (select count(*) from mhl_series) as series,
       (select count(*) from mhl_champions where source_key like 'wpmhl:champion:%') as champions,
       (select count(*) from mhl_champions where source_key like 'wpmhl:regular:%') as regular_champions;
commit;
