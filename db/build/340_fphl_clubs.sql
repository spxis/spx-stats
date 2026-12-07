-- Federal Hockey League and Federal Prospects Hockey League clubs from English Wikipedia (CC BY-SA 4.0).
-- The league timeline and club histories distinguish relocations, replacements and gaps in play.
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('CA', 'Canada'), ('US', 'United States') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;

insert into ref.league (league_code, sport_code, country_code, notes)
values ('fphl', 'hockey', 'US', 'Independent Single-A minor professional hockey. First season 2010–11 as the Federal Hockey League. Sometimes branded Federal Professional Hockey League from 2015 to 2018.')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('fphl', daterange(null, date '2019-07-01'), 'Federal Hockey League', 'FHL'),
  ('fphl', daterange(date '2019-07-01', null), 'Federal Prospects Hockey League', 'FPHL')
on conflict do nothing;

create temp table fphl_source as select source_id from meta.source where code = 'wikipedia';
create temp table fphl_seed (franchise_key text, name text, city text, nickname text, country text,
  first_season int, last_season int, starts_on date, ends_on date, article_title text, revision_id bigint);
\copy fphl_seed from 'db/seed/hockey_fphl_club.csv' with (format csv, header true)

insert into core.season (league_code, start_year, end_year, label, source_id)
select distinct 'fphl', y, y + 1, y || '-' || right((y + 1)::text, 2), (select source_id from fphl_source)
from fphl_seed cross join lateral generate_series(first_season, last_season) y
on conflict (league_code, start_year) do nothing;

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from fphl_source), franchise_key from fphl_seed
on conflict (source_id, source_key) do nothing;

create temp table fphl_eras as
select f.franchise_id, x.name, x.city, x.nickname, x.country, x.first_season, x.last_season,
       daterange(coalesce(x.starts_on, make_date(x.first_season, 7, 1)),
                 coalesce(x.ends_on, make_date(x.last_season + 1, 7, 1))) as era
from fphl_seed x
join core.franchise f on f.source_id = (select source_id from fphl_source) and f.source_key = x.franchise_key;

update core.franchise_identity i
set valid_during = x.era, full_name = x.name, location = x.city, nickname = x.nickname, country_code = x.country
from fphl_eras x
where i.franchise_id = x.franchise_id and lower(i.valid_during) = lower(x.era) and i.source_id = (select source_id from fphl_source)
  and (i.valid_during, i.full_name, i.location, i.nickname, i.country_code)
      is distinct from (x.era, x.name, x.city, x.nickname, x.country);

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era, x.city, x.nickname, x.name, x.country,
       (select source_id from fphl_source)
from fphl_eras x
cross join lateral unnest(datemultirange(x.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

-- Use the November identity where possible, as for the AHL and ECHL. A club that played
-- only before or after that date keeps its participating identity.
insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select distinct on (x.franchise_id, s.season_id) x.franchise_id, s.season_id, i.franchise_identity_id,
       (select source_id from fphl_source)
from fphl_eras x
join core.season s on s.league_code = 'fphl' and s.start_year between x.first_season and x.last_season
join core.franchise_identity i on i.franchise_id = x.franchise_id and lower(i.valid_during) = lower(x.era)
order by x.franchise_id, s.season_id, x.era @> make_date(s.start_year, 11, 15) desc, lower(x.era)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select x.franchise_id, 'fphl', p.era, (select source_id from fphl_source)
from (select franchise_id, range_agg(era) as eras from fphl_eras group by franchise_id) x
cross join lateral unnest(x.eras -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

create temp table fphl_ids (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy fphl_ids from 'db/seed/hockey_fphl_club_ids.csv' with (format csv, header true)
insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', f.franchise_id, w.source_id, x.qid
from fphl_ids x
join core.franchise f on f.source_id = (select source_id from fphl_source) and f.source_key = x.franchise_key
join meta.source w on w.code = 'wikidata'
on conflict do nothing;

select count(distinct franchise_id) as franchises, count(*) as identities from fphl_eras;
commit;
