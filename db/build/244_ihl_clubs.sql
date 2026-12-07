-- IHL clubs and league memberships from the English Wikipedia franchise timelines and season tables (CC BY-SA 4.0).
-- Runs after 229 and 233, which supply the franchises that continued in the AHL or ECHL.
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('US', 'United States'), ('CA', 'Canada'), ('RU', 'Russia') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url)
values ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
       ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;
create temp table ihl_source as select source_id from meta.source where code = 'wikipedia';

insert into ref.league (league_code, sport_code, country_code, founded_on, dissolved_on, notes) values
  ('ihl', 'hockey', 'US', date '1945-12-05', null, 'Original International Hockey League, 1945–2001'),
  ('ihl2', 'hockey', 'US', null, date '2010-07-13', 'International Hockey League, 2007–2010, the last three seasons of the United Hockey League')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('ihl', daterange(date '1945-07-01', date '2001-07-01'), 'International Hockey League', 'IHL'),
  ('ihl2', daterange(date '2007-07-01', date '2010-07-01'), 'International Hockey League (2007–2010)', 'IHL')
on conflict do nothing;

insert into core.season (league_code, start_year, end_year, label, source_id)
select league, season, season + 1, season || '-' || right((season + 1)::text, 2), (select source_id from ihl_source)
from legacy_wikipedia_hockey_minor.season where league in ('ihl', 'ihl2')
on conflict (league_code, start_year) do nothing;

create temp table ihl_seed (club text, league text, first_year int, last_year int, franchise text, country text, display text, note text, location text, nickname text);
\copy ihl_seed from 'db/seed/hockey_minor_club.csv' with (format csv, header true)
delete from ihl_seed where league not in ('ihl', 'ihl2');
update ihl_seed set franchise = 'ihl:' || substring(franchise from 5) where franchise like 'new:%';

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from ihl_source), franchise from ihl_seed where franchise like 'ihl:%'
on conflict (source_id, source_key) do nothing;

create temp table ihl_clubs as
select t.league, t.season, t.team_name, s.season_id, f.franchise_id, f.source_key,
       coalesce(nullif(m.display, ''), m.club) as display, m.country, m.location, m.nickname
from legacy_wikipedia_hockey_minor.team_season t
join core.season s on s.league_code = t.league and s.start_year = t.season
left join ihl_seed m on lower(m.club) = lower(t.team_name) and m.league = t.league and t.season between m.first_year and m.last_year
left join core.franchise f on f.source_id = (select source_id from ihl_source) and f.source_key = m.franchise
where t.league in ('ihl', 'ihl2');

do $$
declare missing text;
begin
  select string_agg(season || ' ' || team_name, ', ') into missing from ihl_clubs where franchise_id is null;
  if missing is not null then raise exception 'IHL: club without a franchise: %', missing; end if;
end $$;
-- Also refuses a seed that assigns two competition entries in one league season to the same team season.
create unique index on ihl_clubs (season_id, franchise_id);
create unique index on ihl_clubs (league, season, team_name);

-- Leave existing AHL/ECHL ranges alone. For two relocations the standings combine the two names,
-- while the league's franchise timeline gives the actual move date.
create temp table ihl_eras as
with moves(franchise_key, yr, moved_on, old_city, old_nick, new_city, new_nick) as (values
  ('ihl:DENVERMAVERICKS', 1959, date '1959-12-03', 'Denver', 'Mavericks', 'Minneapolis', 'Millers'),
  ('ihl:COLUMBUS', 1977, date '1977-12-15', 'Dayton', 'Owls', 'Grand Rapids', 'Owls')
), spans as (
  select c.franchise_id, c.display, c.country, c.location, c.nickname,
         daterange(make_date(c.season, 7, 1), make_date(c.season + 1, 7, 1)) as era
  from ihl_clubs c where not exists (select 1 from moves m where m.franchise_key = c.source_key and m.yr = c.season)
  union all
  select c.franchise_id, m.old_city || ' ' || m.old_nick, c.country, m.old_city, m.old_nick,
         daterange(make_date(m.yr, 7, 1), m.moved_on)
  from ihl_clubs c join moves m on m.franchise_key = c.source_key and m.yr = c.season
  union all
  select c.franchise_id, m.new_city || ' ' || m.new_nick, c.country, m.new_city, m.new_nick,
         daterange(m.moved_on, make_date(m.yr + 1, 7, 1))
  from ihl_clubs c join moves m on m.franchise_key = c.source_key and m.yr = c.season
)
select franchise_id, display, country, location, nickname, unnest(range_agg(era)) as era
from spans group by franchise_id, display, country, location, nickname;

update core.franchise_identity i
set full_name = x.display, location = x.location, nickname = x.nickname, country_code = x.country
from ihl_eras x
where i.franchise_id = x.franchise_id and i.valid_during = x.era and i.source_id = (select source_id from ihl_source)
  and (i.full_name, i.location, i.nickname, i.country_code) is distinct from (x.display, x.location, x.nickname, x.country);

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era,
       x.location, x.nickname, x.display, x.country, (select source_id from ihl_source)
from ihl_eras x
cross join lateral unnest(datemultirange(x.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from ihl_source)
from ihl_clubs c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season, 11, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select x.franchise_id, x.league, p.era, (select source_id from ihl_source)
from (select franchise_id, league, range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1))) as seasons
      from ihl_clubs group by franchise_id, league) x
cross join lateral unnest(x.seasons -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

-- Founding date on the club record follows the team's earliest loaded season. The season range
-- does not establish a fold for a club that continued outside the two loaded IHL eras.
update core.franchise f set founded_on = least(f.founded_on, x.first_on)
from (select franchise_id, make_date(min(season), 7, 1) as first_on from ihl_clubs group by franchise_id) x
where f.franchise_id = x.franchise_id and f.founded_on is distinct from least(f.founded_on, x.first_on);

select league, count(distinct season) as seasons, count(distinct franchise_id) as club_entries, count(*) as team_seasons
from ihl_clubs group by league order by league;
commit;
