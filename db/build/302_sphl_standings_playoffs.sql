-- SPHL standings and both championship trophies from English Wikipedia (CC BY-SA 4.0).
-- Runs after 300. The Coffey winners are the SPHL article's award table.
begin;

create temp table sphl_comp_source as select source_id from meta.source where code = 'wikipedia';
create temp table sphl_comp_seed (club text, league text, first_year int, last_year int, franchise text,
                                country text, display text, location text, nickname text, article_title text, note text);
\copy sphl_comp_seed from 'db/seed/hockey_sphl_club.csv' with (format csv, header true)
create temp table sphl_comp_teams as
select lower(m.club) as club, s.start_year, s.season_id, ts.team_season_id, f.source_key as franchise_key, i.full_name
from sphl_comp_seed m
join core.season s on s.league_code = m.league and s.start_year between m.first_year and m.last_year
join core.franchise f on f.source_id = (select source_id from sphl_comp_source) and f.source_key = m.franchise
join core.team_season ts on ts.season_id = s.season_id and ts.franchise_id = f.franchise_id
join core.franchise_identity i using (franchise_identity_id);
create unique index on sphl_comp_teams (start_year, club);

create temp table sphl_standings as
select w.*, t.season_id, t.team_season_id,
       coalesce(substring(w.src from 'as of (\d{4}-\d{2}-\d{2})$')::date, s.regular_ends_on, make_date(w.season + 1, 5, 1)) as as_of,
       'wpsphl:standing:' || w.season || ':' || t.franchise_key as source_key,
       case when w.otl is not null or w.sol is not null then coalesce(w.otl, 0) + coalesce(w.sol, 0) end as ot_total,
       w.w + w.l + coalesce(w.t, 0) + coalesce(w.otl, 0) + coalesce(w.sol, 0) as decisions,
       (z.champion is not null or w.season = 2019) as is_final,
       row_number() over (partition by w.season, w.conference, w.division order by w.rank_in_table) as group_rank,
       case when w.division = 'Overall' and w.conference is not null then w.rank_in_table end as conf_rank
from legacy_wikipedia_hockey_minor.standing w
join sphl_comp_teams t on t.start_year = w.season and t.club = lower(w.team)
join core.season s on s.season_id = t.season_id
join legacy_wikipedia_hockey_minor.season z using (league, season)
where w.league = 'sphl' and w.src <> 'group membership'
  and (w.division <> 'Overall' or not exists (
    select 1 from legacy_wikipedia_hockey_minor.standing d
    where (d.league, d.season, d.team) = (w.league, w.season, w.team) and d.division <> 'Overall'
  ));
create unique index on sphl_standings (source_key);

update core.season s set games_per_team = x.gp, ties_allowed = x.ties
from (select season_id, case when season = 2022 then 56 else max(gp) end as gp, coalesce(max(t), 0) > 0 as ties
      from sphl_standings where is_final and season <> 2019 group by season_id, season) x
where s.season_id = x.season_id and (s.games_per_team, s.ties_allowed) is distinct from (x.gp, x.ties);

create temp table sphl_issues as
select 'standing'::text as entity_kind, source_key as entity_key,
       format('SPHL standings: %s is printed with %s games and %s decisions', team, gp, decisions) as issue,
       'Published record retained without the inconsistent games-played total'::text as resolution
from sphl_standings where gp <> decisions
union all
select 'standing', source_key,
       format('SPHL standings: %s has %s points as printed and %s from its record', team, pts, 2 * w + coalesce(t, 0) + coalesce(ot_total, 0)),
       'Kept as published'
from sphl_standings where season < 2026 and pts <> 2 * w + coalesce(t, 0) + coalesce(ot_total, 0)
union all
select 'standing', 'wpsphl:standing:' || season,
       format('SPHL standings: %s totals %s wins, %s losses, %s goals for and %s goals against', season, wins, losses, gf, ga),
       'Kept as published'
from (select season, sum(w) wins, sum(l + coalesce(ot_total, 0)) losses, sum(gf) gf, sum(ga) ga
      from sphl_standings group by season) x
where wins <> losses or gf <> ga
union all
select 'series', 'wpsphl:series:' || season || ':' || page, 'SPHL playoffs: ' || row_text,
       'Retained the published result where its clubs and score match'
from legacy_wikipedia_hockey_minor.unparsed
where league = 'sphl' and page in ('final', 'bracket', 'playoffs', 'champion');

delete from meta.data_issue d
where d.source_id = (select source_id from sphl_comp_source) and d.entity_key like 'wpsphl:%'
  and not exists (select 1 from sphl_issues x where (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select distinct (select source_id from sphl_comp_source), x.entity_kind, x.entity_key, x.issue, x.resolution
from sphl_issues x
where not exists (select 1 from meta.data_issue d where d.source_id = (select source_id from sphl_comp_source)
                  and (x.entity_kind, x.entity_key, x.issue) = (d.entity_kind, d.entity_key, d.issue));

delete from core.standing st
where st.source_id = (select source_id from sphl_comp_source) and st.source_key like 'wpsphl:standing:%'
  and not exists (select 1 from sphl_standings w
                  where w.source_key = st.source_key and (w.as_of = st.as_of or not st.is_final));
insert into core.standing (team_season_id, phase, as_of, source_id, games_played, wins, losses, ties, ot_losses,
                           shootout_losses, points, points_for, points_against, win_pct, points_pct,
                           conference_rank, division_rank, league_rank, is_final, source_key)
select team_season_id, 'regular', as_of, (select source_id from sphl_comp_source),
       case when gp = decisions then gp end, w, l, t, ot_total, sol, pts, gf, ga,
       round(w::numeric / nullif(gp, 0), 4), round(pts::numeric / nullif((case when season < 2026 then 2 else 3 end) * gp, 0), 4),
       conf_rank,
       case when division <> 'Overall' then group_rank end,
       case when division = 'Overall' and conference is null then rank_in_table end,
       is_final, source_key
from sphl_standings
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
values ('sphl', 'sphl_presidents_cup', 'President''s Cup', 'championship', 'SPHL playoff championship',
        2004, (select source_id from sphl_comp_source)),
       ('sphl', 'sphl_coffey_trophy', 'William B. Coffey Trophy', 'team_award',
        'SPHL regular-season championship, originally the Commissioner''s Cup', 2004, (select source_id from sphl_comp_source))
on conflict (code) do nothing;

create temp table sphl_coffey (season integer primary key, club text not null);
\copy sphl_coffey from 'db/seed/hockey_sphl_coffey.csv' with (format csv, header true)
create temp table sphl_champions as
select a.award_id, t.season_id, t.team_season_id, t.full_name,
       'wpsphl:champion:' || w.season as source_key
from legacy_wikipedia_hockey_minor.season w
join core.award a on a.code = 'sphl_presidents_cup'
join sphl_comp_teams t on t.start_year = w.season and t.club = lower(w.champion)
where w.league = 'sphl'
union all
select a.award_id, t.season_id, t.team_season_id, t.full_name, 'wpsphl:coffey:' || w.season
from sphl_coffey w
join core.award a on a.code = 'sphl_coffey_trophy'
join sphl_comp_teams t on t.start_year = w.season and t.club = lower(w.club);

delete from core.award_winner w where w.source_id = (select source_id from sphl_comp_source)
  and (w.source_key like 'wpsphl:champion:%' or w.source_key like 'wpsphl:coffey:%') and not exists (select 1 from sphl_champions c where c.source_key = w.source_key);
update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.full_name
from sphl_champions c
where w.source_id = (select source_id from sphl_comp_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.full_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, full_name, (select source_id from sphl_comp_source), source_key
from sphl_champions c
where not exists (select 1 from core.award_winner w where w.source_id = (select source_id from sphl_comp_source) and w.source_key = c.source_key);

create temp table sphl_series as
select a.season_id, a.team_season_id as winner_ts, b.team_season_id as loser_ts, w.round_no,
       w.round_name as label,
       w.winner_wins, w.loser_wins,
       'wpsphl:series:' || w.season || ':' ||
          least(a.franchise_key, b.franchise_key) || ':' || greatest(a.franchise_key, b.franchise_key) as source_key
from legacy_wikipedia_hockey_minor.series w
join sphl_comp_teams a on a.start_year = w.season and a.club = lower(w.winner)
join sphl_comp_teams b on b.start_year = w.season and b.club = lower(w.loser)
where w.league = 'sphl';
create unique index on sphl_series (source_key);
do $$
begin
  if (select count(*) from sphl_series) <>
     (select count(*) from legacy_wikipedia_hockey_minor.series where league = 'sphl') then
    raise exception 'An SPHL playoff series has no matched club season';
  end if;
  if (select count(*) from sphl_champions) <>
     (select count(*) from legacy_wikipedia_hockey_minor.season where league = 'sphl' and champion is not null)
     + (select count(*) from sphl_coffey) then
    raise exception 'An SPHL award winner has no matched club season';
  end if;
end $$;
delete from core.series r where r.source_id = (select source_id from sphl_comp_source)
  and r.source_key like 'wpsphl:series:%' and not exists (select 1 from sphl_series x where x.source_key = r.source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, label, round_no, winner_ts, loser_ts, winner_ts,
       winner_wins, loser_wins, (select source_id from sphl_comp_source), source_key
from sphl_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
                        excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

select (select count(*) from sphl_standings) as standings,
       (select count(*) from sphl_series) as series,
       (select count(*) from sphl_champions) as champions;
commit;
