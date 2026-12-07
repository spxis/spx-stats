-- AJHL appearances and titles at the national Junior A championship.
-- Run after 363, which links existing national finals to the league franchises.
begin;

create temp table centennial_source as select source_id from meta.source where code = 'wikipedia';
insert into ref.league (league_code, sport_code, country_code, notes)
values ('centennial', 'hockey', 'CA', 'Canadian Junior A national championship, inaugurated in 1971')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('centennial', daterange(null, null), 'Canadian Junior A National Championship', 'Centennial Cup')
on conflict do nothing;

insert into core.season (league_code, start_year, end_year, label, source_id)
select 'centennial', season, season + 1, (season + 1)::text, (select source_id from centennial_source)
from legacy_wikipedia_hockey_minor.season where league = 'centennial_ajhl'
on conflict (league_code, start_year) do nothing;

create temp table ajhl_centennial as
select w.season, w.team_name, nat.season_id, t.franchise_id, t.franchise_identity_id
from legacy_wikipedia_hockey_minor.team_season w
join core.season aj on aj.league_code = 'ajhl' and aj.start_year = w.season
join core.team_season t on t.season_id = aj.season_id
join core.franchise_identity i on i.franchise_identity_id = t.franchise_identity_id and i.full_name = w.team_name
join core.season nat on nat.league_code = 'centennial' and nat.start_year = w.season
where w.league = 'centennial_ajhl';
create unique index on ajhl_centennial (season_id, franchise_id);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select franchise_id, season_id, franchise_identity_id, (select source_id from centennial_source)
from ajhl_centennial
on conflict (franchise_id, season_id) do nothing;

insert into core.team_season_affiliation (team_season_id, position, label, parent_league_code, source_id)
select t.team_season_id, 1, 'AJHL', 'ajhl', (select source_id from centennial_source)
from ajhl_centennial c join core.team_season t using (season_id, franchise_id)
on conflict (team_season_id, position) do nothing;

insert into core.award (league_code, code, name, kind, description, first_season, source_id)
values ('centennial', 'centennial_cup', 'Centennial Cup', 'championship', 'Canadian Junior A national championship trophy',
        1970, (select source_id from centennial_source))
on conflict (code) do nothing;

insert into core.award_name (award_id, seasons, name, source_id)
select a.award_id, int4range(x.first_year, x.next_year), x.name, a.source_id
from core.award a cross join (values
  (1970, 1995, 'Manitoba Centennial Trophy'),
  (1995, 2018, 'Royal Bank Cup'),
  (2018, 2019, 'National Junior A Championship'),
  (2019, null, 'Centennial Cup')
) x(first_year, next_year, name)
where a.code = 'centennial_cup'
on conflict do nothing;

create temp table ajhl_centennial_winners as
select a.award_id, t.season_id, t.team_season_id, c.team_name,
       'wpcentennial:champion:' || w.season as source_key
from legacy_wikipedia_hockey_minor.season w
join ajhl_centennial c on (c.season, c.team_name) = (w.season, w.champion)
join core.team_season t on (t.franchise_id, t.season_id) = (c.franchise_id, c.season_id)
join core.award a on a.code = 'centennial_cup'
where w.league = 'centennial_ajhl';

update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.team_name
from ajhl_centennial_winners c
where w.source_id = (select source_id from centennial_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.team_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, team_name, (select source_id from centennial_source), source_key
from ajhl_centennial_winners c
where not exists (select 1 from core.award_winner w where w.source_id = (select source_id from centennial_source) and w.source_key = c.source_key)
on conflict (award_id, season_id, winner_name, source_id) do nothing;

select count(distinct season_id) as editions, count(*) as ajhl_entries,
       (select count(*) from ajhl_centennial_winners) as ajhl_winners
from ajhl_centennial;
commit;
