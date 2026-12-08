-- Published standings, league playoffs and the 2010 joint Buckland Cup final.
begin;

create temp table oj_source as select source_id, code from meta.source where code in ('wikipedia', 'wikidata');
create temp table oj_seed (club text, league text, first_year int, last_year int, franchise text,
                           country text, display text, article text, location text, nickname text);
\copy oj_seed from 'db/seed/hockey_ojhl_club.csv' with (format csv, header true)
create temp table oj_ids (franchise text, qid text primary key, article_title text, revision_id bigint);
\copy oj_ids from 'db/seed/hockey_ojhl_club_ids.csv' with (format csv, header true)
create temp table oj_teams as
select s.league_code as league, s.start_year as year, s.season_id, ts.team_season_id, seed.club,
       seed.franchise, seed.display
from core.team_season ts join core.season s using (season_id) join core.franchise f using (franchise_id)
join oj_seed seed on seed.league = s.league_code and s.start_year between seed.first_year and seed.last_year
 and (f.source_key = seed.franchise or exists (
   select 1 from oj_ids i join core.external_id x on x.external_key = i.qid and x.entity_kind = 'franchise'
   join oj_source w on w.code = 'wikidata' and x.source_id = w.source_id
   where i.franchise = seed.franchise and x.entity_id = f.franchise_id
 ))
where s.league_code in ('ojhl', 'ojhlcchl');
create unique index on oj_teams (league, year, club);

create temp table oj_standings as
select w.*, t.season_id, t.team_season_id, make_date(w.season + 1, 5, 1) as as_of,
       'wpojhl:standing:' || t.league || ':' || t.year || ':' || t.franchise as source_key,
       w.w + w.l + coalesce(w.t, 0) + coalesce(w.otl, 0) + coalesce(w.sol, 0) as decisions,
       case when w.otl is not null or w.sol is not null then coalesce(w.otl, 0) + coalesce(w.sol, 0) end as extra_losses
from legacy_wikipedia_hockey_minor.standing w
join oj_teams t on (t.league, t.year, t.club) = (w.league, w.season, w.team)
where w.src not like 'group membership:%';
create unique index on oj_standings (source_key);

insert into core.standing (team_season_id, phase, as_of, source_id, games_played, wins, losses, ties, ot_losses,
                           shootout_losses, points, points_for, points_against, win_pct, points_pct,
                           conference_rank, division_rank, league_rank, is_final, source_key)
select team_season_id, 'regular', as_of, (select source_id from oj_source where code = 'wikipedia'),
       case when gp = decisions then gp end, w, l, t, extra_losses, sol, pts, gf, ga,
       case when gp = decisions then round(w::numeric / nullif(gp, 0), 4) end,
       case when gp = decisions then round(pts::numeric / nullif(2 * gp, 0), 4) end,
       case when division = 'Overall' and conference is not null then nullif(rank_in_table, 0) end,
       case when division <> 'Overall' then nullif(rank_in_table, 0) end,
       case when division = 'Overall' and conference is null then nullif(rank_in_table, 0) end,
       true, source_key
from oj_standings
on conflict (team_season_id, phase, as_of, source_id) do update
set games_played = excluded.games_played, wins = excluded.wins, losses = excluded.losses, ties = excluded.ties,
    ot_losses = excluded.ot_losses, shootout_losses = excluded.shootout_losses, points = excluded.points,
    points_for = excluded.points_for, points_against = excluded.points_against, win_pct = excluded.win_pct,
    points_pct = excluded.points_pct, conference_rank = excluded.conference_rank, division_rank = excluded.division_rank,
    league_rank = excluded.league_rank
where core.standing.source_key = excluded.source_key
  and (core.standing.games_played, core.standing.wins, core.standing.losses, core.standing.ties, core.standing.ot_losses,
       core.standing.shootout_losses, core.standing.points, core.standing.points_for, core.standing.points_against,
       core.standing.win_pct, core.standing.points_pct, core.standing.conference_rank, core.standing.division_rank, core.standing.league_rank)
      is distinct from
      (excluded.games_played, excluded.wins, excluded.losses, excluded.ties, excluded.ot_losses,
       excluded.shootout_losses, excluded.points, excluded.points_for, excluded.points_against,
       excluded.win_pct, excluded.points_pct, excluded.conference_rank, excluded.division_rank, excluded.league_rank);
delete from core.standing st
where st.source_id = (select source_id from oj_source where code = 'wikipedia') and st.source_key like 'wpojhl:standing:%'
  and not exists (select 1 from oj_standings w where w.source_key = st.source_key);

insert into core.award (league_code, code, name, kind, first_season, source_id)
select x.league, x.code, x.name, x.kind::core.award_kind, x.first_season,
       (select source_id from oj_source where code = 'wikipedia')
from (values
  ('ojhl', 'ojhl_buckland', 'Frank L. Buckland Trophy', 'championship', 1954),
  ('ojhlcchl', 'ojhlcchl_championship', 'CCHL Championship', 'championship', 2009),
  ('ojhl', 'ojhl_split_buckland', 'Buckland Cup', 'team_award', 2009),
  ('ojhl', 'ojhl_regular', 'Regular-season champion', 'team_award', 1954),
  ('ojhlcchl', 'ojhlcchl_regular', 'Regular-season champion', 'team_award', 2009)
) x(league, code, name, kind, first_season)
on conflict (code) do nothing;

insert into core.award_name (award_id, seasons, name, source_id)
select a.award_id, x.years, x.name, a.source_id
from core.award a cross join (values
  (int4range(1954,1992), 'Central Junior B Championship'),
  (int4range(1992,1993), 'CJAHL Championship'),
  (int4range(1993,1998), 'OPJHL Championship'),
  (int4range(2009,2010), 'OJAHL Championship')
) x(years,name) where a.code = 'ojhl_buckland'
on conflict (award_id, seasons) do nothing;

create temp table oj_winners as
select a.award_id, t.season_id, t.team_season_id, t.display,
       'wpojhl:award:' || a.code || ':' || t.year || ':' || t.franchise as source_key
from legacy_wikipedia_hockey_minor.season w
join oj_teams t on (t.league, t.year) = (w.league, w.season)
join core.award a on (w.champion = t.club and a.code = case t.league when 'ojhl' then 'ojhl_buckland' else 'ojhlcchl_championship' end)
                    or (t.club = any(w.regular_champions) and a.code = t.league || '_regular')
union all
select a.award_id, t.season_id, t.team_season_id, t.display, 'wpojhl:award:ojhl_split_buckland:2009:' || t.franchise
from legacy_wikipedia_hockey_minor.series r
join oj_teams t on (t.league, t.year, t.club) = (r.league, r.season, r.winner)
join core.award a on a.code = 'ojhl_split_buckland'
where r.league = 'ojhl' and r.season = 2009 and r.round_name = 'Buckland Cup Final';

insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, display, (select source_id from oj_source where code = 'wikipedia'), source_key
from oj_winners
on conflict (award_id, season_id, winner_name, source_id) do update
set team_season_id = excluded.team_season_id
where core.award_winner.source_key = excluded.source_key
  and core.award_winner.team_season_id is distinct from excluded.team_season_id;
delete from core.award_winner w
where w.source_id = (select source_id from oj_source where code = 'wikipedia') and w.source_key like 'wpojhl:award:%'
  and not exists (select 1 from oj_winners x where x.source_key = w.source_key);

create temp table oj_series as
select a.season_id, a.team_season_id as winner_ts, b.team_season_id as loser_ts, w.round_no,
       w.round_name || case when w.winner_goals is not null then format(' (%s %s–%s)', w.format, w.winner_goals, w.loser_goals)
                            else '' end as label,
       w.winner_wins, w.loser_wins,
       'wpojhl:series:' || a.league || ':' || w.season || ':' || w.round_name || ':' ||
          least(a.franchise, b.franchise) || ':' || greatest(a.franchise, b.franchise) as source_key
from legacy_wikipedia_hockey_minor.series w
join oj_teams a on (a.league, a.year, a.club) = (w.league, w.season, w.winner)
join oj_teams b on b.year = w.season and b.club = w.loser and b.league = (
  case when w.league = 'ojhl' and w.season = 2009 and w.round_name = 'Buckland Cup Final' then 'ojhlcchl' else w.league end
);
create unique index on oj_series (source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, label, round_no, winner_ts, loser_ts, winner_ts, winner_wins, loser_wins,
       (select source_id from oj_source where code = 'wikipedia'), source_key
from oj_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
                        excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);
delete from core.series r where r.source_id = (select source_id from oj_source where code = 'wikipedia')
  and r.source_key like 'wpojhl:series:%' and not exists (select 1 from oj_series x where x.source_key = r.source_key);

create temp table oj_issues as
select 'standing'::text as entity_kind, st.source_key as entity_key,
       format('%s: Wikipedia prints %s games and %s decisions', st.team, st.gp, st.decisions) as issue,
       'Kept the published record with the game total unset'::text as resolution
from oj_standings st where st.gp <> st.decisions
union all
select 'standing', st.source_key, format('%s: Wikipedia points and decisions disagree (%s points)', st.team, st.pts),
       'Kept as published'
from oj_standings st where st.pts <> 2 * st.w + coalesce(st.t, 0) + coalesce(st.extra_losses, 0)
union all
select case when u.page = 'playoffs' then 'series' else 'season' end,
       'wpojhl:' || u.league || ':' || u.season || ':' || u.page,
       u.row_text, 'See the dated English Wikipedia source in the raw archive'
from legacy_wikipedia_hockey_minor.unparsed u where u.league in ('ojhl', 'ojhlcchl');

insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select distinct (select source_id from oj_source where code = 'wikipedia'), x.entity_kind, x.entity_key, x.issue, x.resolution
from oj_issues x
where not exists (select 1 from meta.data_issue d where d.source_id = (select source_id from oj_source where code = 'wikipedia')
                  and (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));

select (select count(*) from oj_standings) as standings,
       (select count(*) from oj_series) as series,
       (select count(*) from oj_winners) as awards;
commit;
