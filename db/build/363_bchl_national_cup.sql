-- Centennial Cup editions with BCHL entries, from English Wikipedia (CC BY-SA 4.0).
-- The early national brackets included regional rounds. League titles alone are not entries.
begin;

create temp table centennial_source as select source_id from meta.source where code = 'wikipedia';
insert into ref.league (league_code, sport_code, country_code, notes)
values ('centennial', 'hockey', 'CA', 'Canadian national Junior A hockey championship')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('centennial', daterange(null, date '1995-07-01'), 'Manitoba Centennial Trophy', 'Centennial Cup'),
  ('centennial', daterange(date '1995-07-01', date '2018-07-01'), 'Royal Bank Cup', 'Royal Bank Cup'),
  ('centennial', daterange(date '2018-07-01', date '2019-07-01'), 'National Junior A Championship', 'National Junior A'),
  ('centennial', daterange(date '2019-07-01', null), 'Centennial Cup', 'Centennial Cup')
on conflict do nothing;

insert into core.season (league_code, start_year, end_year, label, source_id)
select league, season, season + 1, (season + 1)::text, (select source_id from centennial_source)
from legacy_wikipedia_hockey_minor.season where league = 'centennial'
on conflict (league_code, start_year) do nothing;

create temp table centennial_seed (franchise text, first_year int, last_year int, display text,
                                   location text, nickname text, country text, article_title text);
\copy centennial_seed from 'db/seed/hockey_bchl_club.csv' with (format csv, header true)
create temp table centennial_clubs as
select w.season, w.team_name, s.season_id, w.affiliation, ajhl.franchise is not null as ajhl_match,
       'wpcentennial:club:' || lower(coalesce(w.link_title, w.team_name)) as tournament_key,
       coalesce(b.franchise, ajhl.franchise, known.franchise, 'wpcentennial:club:' || lower(coalesce(w.link_title, w.team_name))) as franchise_key
from legacy_wikipedia_hockey_minor.team_season w
join core.season s on s.league_code = w.league and s.start_year = w.season
left join centennial_seed b on w.affiliation = 'bchl' and b.display = w.team_name and w.season between b.first_year and b.last_year
-- An AJHL league row can identify a finalist after build 380 has run.
left join lateral (
  select min(f.source_key) as franchise
  from core.season a join core.team_season ts using (season_id)
  join core.franchise f using (franchise_id)
  join core.franchise_identity i using (franchise_identity_id)
  where w.affiliation is null and a.league_code = 'ajhl' and a.start_year = w.season and i.full_name = w.team_name
    and f.source_id = (select source_id from centennial_source)
  having count(*) = 1
) ajhl on true
left join lateral (
  select min(m.franchise) as franchise
  from centennial_seed m
  where w.affiliation is null and m.article_title = w.link_title and m.display = w.team_name
  having count(distinct m.franchise) = 1
) known on true
where w.league = 'centennial';

do $$
begin
  if exists (select from centennial_clubs where affiliation = 'bchl' and franchise_key like 'wpcentennial:club:%') then
    raise exception 'A Centennial Cup entrant has no BCHL franchise';
  end if;
end $$;

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from centennial_source), franchise_key
from centennial_clubs where franchise_key like 'wpcentennial:club:%'
on conflict (source_id, source_key) do nothing;

create temp table centennial_entered as
select c.*, f.franchise_id
from centennial_clubs c
join core.franchise f on f.source_key = c.franchise_key and f.source_id = (select source_id from centennial_source);
create unique index on centennial_entered (season_id, franchise_id);

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era, '', '', x.team_name, 'CA',
       (select source_id from centennial_source)
from (select franchise_id, team_name, range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1))) as eras
      from centennial_entered group by franchise_id, team_name) x
cross join lateral unnest(x.eras -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

-- A prior run may have held the same entrant under a tournament-only
-- franchise. Keep its team-season ID so the final and its awards still link.
update core.team_season t set franchise_id = c.franchise_id, franchise_identity_id = i.franchise_identity_id
from centennial_entered c
join core.franchise f on f.source_key = c.tournament_key and f.source_id = (select source_id from centennial_source)
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season + 1, 5, 15)
where (t.season_id, t.franchise_id) = (c.season_id, f.franchise_id)
  and c.ajhl_match and c.franchise_key <> c.tournament_key
  and not exists (select 1 from core.team_season own
                  where (own.season_id, own.franchise_id) = (c.season_id, c.franchise_id));

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from centennial_source)
from centennial_entered c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season + 1, 5, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

create temp table centennial_teams as
select c.*, ts.team_season_id
from centennial_entered c join core.team_season ts using (season_id, franchise_id);

insert into core.team_season_affiliation (team_season_id, position, label, parent_league_code, source_id)
select team_season_id, 1, 'BCHL', 'bchl', (select source_id from centennial_source)
from centennial_teams where affiliation = 'bchl'
on conflict (team_season_id, position) do nothing;

insert into core.award (league_code, code, name, kind, description, first_season, source_id)
values ('centennial', 'centennial_cup', 'Centennial Cup', 'championship', 'National Junior A championship', 1970,
        (select source_id from centennial_source))
on conflict (code) do nothing;

create temp table centennial_champions as
select a.award_id, t.season_id, t.team_season_id, t.team_name,
       'wpcentennial:champion:' || w.season as source_key
from legacy_wikipedia_hockey_minor.season w
join core.award a on a.code = 'centennial_cup'
join centennial_teams t on t.season = w.season and t.team_name = w.champion
where w.league = 'centennial';

update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.team_name
from centennial_champions c
where w.source_id = (select source_id from centennial_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.team_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, team_name, (select source_id from centennial_source), source_key
from centennial_champions c
where not exists (select from core.award_winner w
                  where w.source_id = (select source_id from centennial_source) and w.source_key = c.source_key);

insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select a.season_id, 'Final', w.round_no, a.team_season_id, b.team_season_id, a.team_season_id,
       w.winner_wins, w.loser_wins, (select source_id from centennial_source), 'wpcentennial:final:' || w.season
from legacy_wikipedia_hockey_minor.series w
join centennial_teams a on a.season = w.season and a.team_name = w.winner
join centennial_teams b on b.season = w.season and b.team_name = w.loser
where w.league = 'centennial'
on conflict (source_id, source_key) do update
set higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id, core.series.winner_team_season_id,
       core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id, excluded.winner_team_season_id,
                        excluded.higher_seed_wins, excluded.lower_seed_wins);

select (select count(distinct season_id) from centennial_teams) as editions,
       (select count(*) from centennial_teams where affiliation = 'bchl') as bchl_entries,
       (select count(*) from centennial_champions) as champions;
commit;
