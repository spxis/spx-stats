-- NAHL, its GLJHL and NAJHL eras, and the clubs of the AFHL/AWHL merger partner.
-- English Wikipedia club histories, season articles and league timelines (CC BY-SA 4.0).
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('US', 'United States'), ('CA', 'Canada') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;
create temp table nahl_sources as select code, source_id from meta.source where code in ('wikipedia', 'wikidata');

insert into ref.league (league_code, sport_code, country_code, notes) values
  ('nahl', 'hockey', 'US', 'Tier II junior hockey. Began as the GLJHL in 1975 and continued as the NAJHL in 1984.'),
  ('awhl', 'hockey', 'US', 'Tier II Junior A. Founded in 1992 as the AFHL, first listed season 1993–94. Merged into the NAHL in 2003.')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('nahl', daterange('1975-07-01', '1984-07-01'), 'Great Lakes Junior Hockey League', 'GLJHL'),
  ('nahl', daterange('1984-07-01', '1992-07-01'), 'North American Junior Hockey League', 'NAJHL'),
  ('nahl', daterange('1992-07-01', null), 'North American Hockey League', 'NAHL'),
  ('awhl', daterange('1992-07-01', '1998-07-01'), 'American Frontier Hockey League', 'AFHL'),
  ('awhl', daterange('1998-07-01', '2003-07-01'), 'America West Hockey League', 'AWHL')
on conflict do nothing;

insert into core.season (league_code, start_year, end_year, label, source_id)
select league, year, year + 1, year || '-' || right((year + 1)::text, 2),
       (select source_id from nahl_sources where code = 'wikipedia')
from (select league, season as year from legacy_wikipedia_hockey_minor.season where league = 'nahl'
      union all
      select 'awhl', generate_series(1993, 2002)) x
on conflict (league_code, start_year) do nothing;

create temp table nahl_seed (league text, first_year int, last_year int, franchise_key text,
                             display text, location text, nickname text, country text, aliases text);
\copy nahl_seed from 'db/seed/hockey_nahl_club.csv' with (format csv, header true)

create temp table nahl_ids (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy nahl_ids from 'db/seed/hockey_nahl_club_ids.csv' with (format csv, header true)

-- Reuse the USHL franchise where its published history explicitly continues the same NAHL club.
-- A source key already established by this build always wins on a rerun.
create temp table nahl_existing as
select i.franchise_key, min(f.franchise_id) as franchise_id
from nahl_ids i
join core.external_id x on x.external_key = i.qid and x.entity_kind = 'franchise'
  and x.source_id = (select source_id from nahl_sources where code = 'wikidata')
join core.franchise f on f.franchise_id = x.entity_id and f.source_key like 'ushl:%'
where i.franchise_key in ('nahl:YOUNGSTOWN', 'nahl:USNTDP', 'nahl:BARONS2', 'nahl:DANVILLE')
  and not exists (select 1 from core.franchise own where own.source_key = i.franchise_key
                  and own.source_id = (select source_id from nahl_sources where code = 'wikipedia'))
group by i.franchise_key
having count(distinct f.franchise_id) = 1;
create unique index on nahl_existing (franchise_key);

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from nahl_sources where code = 'wikipedia'), x.franchise_key
from nahl_seed x
where exists (select 1 from core.season s where s.league_code = x.league and s.start_year between x.first_year and coalesce(x.last_year, s.start_year))
  and not exists (select 1 from nahl_existing e where e.franchise_key = x.franchise_key)
on conflict (source_id, source_key) do nothing;

insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', e.franchise_id, (select source_id from nahl_sources where code = 'wikipedia'), e.franchise_key
from nahl_existing e
on conflict do nothing;

create temp table nahl_franchises as
select f.source_key as franchise_key, f.franchise_id
from core.franchise f where f.source_id = (select source_id from nahl_sources where code = 'wikipedia')
  and f.source_key ~ '^(nahl|awhl):'
union all
select franchise_key, franchise_id from nahl_existing;
create unique index on nahl_franchises (franchise_key);

create temp table nahl_clubs as
select x.*, s.start_year, s.season_id, f.franchise_id
from nahl_seed x join nahl_franchises f using (franchise_key)
join core.season s on s.league_code = x.league and s.start_year between x.first_year and coalesce(x.last_year, s.start_year);
create unique index on nahl_clubs (season_id, franchise_id);

do $$
declare missing text;
begin
  select string_agg(w.season || ' ' || w.team_name, ', ') into missing
  from legacy_wikipedia_hockey_minor.team_season w
  where w.league = 'nahl' and not exists (
    select 1 from nahl_clubs x
    cross join lateral unnest(string_to_array(concat_ws('|', x.display, x.aliases), '|')) a(name)
    where x.league = w.league and x.start_year = w.season
      and regexp_replace(core.fold_text(a.name), '[^a-z0-9]', '', 'g') =
          regexp_replace(core.fold_text(w.team_name), '[^a-z0-9]', '', 'g')
  );
  if missing is not null then raise exception 'NAHL clubs without a franchise: %', missing; end if;
end $$;

create temp table nahl_memberships as
select franchise_id, league,
       range_agg(daterange(make_date(first_year, 7, 1),
                            case when last_year is not null then make_date(last_year + 1, 7, 1) end)) spans
from (select distinct franchise_id, league, first_year, last_year from nahl_clubs) x
group by franchise_id, league;

-- The league timeline gives the dates of the Saginaw move and the Grand Rapids rename.
-- Kansas City had a named club in 2020–21 that remained dormant the entire season.
create temp table nahl_eras as
with dated as (
  select distinct franchise_id, franchise_key, display, location, nickname, country,
         case when franchise_key = 'nahl:CAPITAL' and first_year = 1996 then date '1995-12-01'
              else make_date(first_year, 7, 1) end first_day,
         case when franchise_key = 'nahl:CAPITAL' and last_year = 1995 then date '1995-12-01'
              when franchise_key = 'nahl:CAPITAL' and last_year = 1999 then date '1999-12-01'
              when last_year is not null then make_date(last_year + 1, 7, 1) end last_day
  from nahl_clubs
  union all
  select franchise_id, franchise_key, 'Grand Rapids Rockets', 'Grand Rapids', 'Rockets', 'US', '1999-12-01', '2000-07-01'
  from nahl_franchises where franchise_key = 'nahl:CAPITAL'
  union all
  select franchise_id, franchise_key, 'Kansas City Scouts', 'Shawnee', 'Scouts', 'US', '2020-07-01', '2021-07-01'
  from nahl_franchises where franchise_key = 'nahl:WRANGLERS'
)
select franchise_id, display, location, nickname, country, unnest(range_agg(daterange(first_day, last_day))) era
from dated group by franchise_id, display, location, nickname, country;

-- Retain the IDs of established identities; fill gaps around another league's identities.
update core.franchise_identity i
set valid_during = x.era, full_name = x.display, location = coalesce(x.location, ''), nickname = coalesce(x.nickname, ''), country_code = x.country
from nahl_eras x
where i.franchise_id = x.franchise_id and lower(i.valid_during) = lower(x.era)
  and i.source_id = (select source_id from nahl_sources where code = 'wikipedia')
  and not exists (select 1 from nahl_existing e where e.franchise_id = i.franchise_id)
  and (i.valid_during, i.full_name, i.location, i.nickname, i.country_code) is distinct from
      (x.era, x.display, coalesce(x.location, ''), coalesce(x.nickname, ''), x.country);

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era, coalesce(x.location, ''), coalesce(x.nickname, ''),
       x.display, x.country, (select source_id from nahl_sources where code = 'wikipedia')
from nahl_eras x
cross join lateral unnest(datemultirange(x.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from nahl_sources where code = 'wikipedia')
from nahl_clubs c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.start_year, 11, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select x.franchise_id, x.league, p.era, (select source_id from nahl_sources where code = 'wikipedia')
from nahl_memberships x
cross join lateral unnest(x.spans -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', f.franchise_id, (select source_id from nahl_sources where code = 'wikidata'), x.qid
from nahl_ids x join nahl_franchises f using (franchise_key)
on conflict do nothing;

select league, count(distinct franchise_id) as franchises, count(*) as team_seasons from nahl_clubs group by league order by league;
commit;
