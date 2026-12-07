-- Alberta junior A clubs from the dated English Wikipedia histories (CC BY-SA 4.0).
-- Land the BCHL club build first to share the five transferred franchises.
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('CA', 'Canada') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;

insert into ref.league (league_code, sport_code, country_code, notes) values
  ('ajhl', 'hockey', 'CA', 'Alberta Junior Hockey League, Junior A since its 1963–64 playoff-only inaugural season; second tier of Canadian junior hockey after the major-junior split in 1970'),
  ('cjhl', 'hockey', 'CA', 'Canadian Junior Hockey League, the Junior A umbrella formed in November 1993')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('ajhl', daterange(null, null), 'Alberta Junior Hockey League', 'AJHL'),
  ('cjhl', daterange(date '1993-11-01', date '2008-07-01'), 'Canadian Junior A Hockey League', 'CJAHL'),
  ('cjhl', daterange(date '2008-07-01', null), 'Canadian Junior Hockey League', 'CJHL')
on conflict do nothing;

create temp table ajhl_sources as select code, source_id from meta.source where code in ('wikipedia', 'wikidata');
create temp table ajhl_seed (club text, first_year int, last_year int, franchise text,
                             location text, nickname text, article_title text, revision_id bigint);
\copy ajhl_seed from 'db/seed/hockey_ajhl_club.csv' with (format csv, header true)

create temp table ajhl_ids (franchise text, qid text primary key, article_title text, revision_id bigint);
\copy ajhl_ids from 'db/seed/hockey_ajhl_club_ids.csv' with (format csv, header true)

insert into core.season (league_code, start_year, end_year, label, source_id)
select 'ajhl', y, y + 1, y || '-' || right((y + 1)::text, 2), (select source_id from ajhl_sources where code = 'wikipedia')
from generate_series(1963, (select max(last_year) from ajhl_seed)) y
on conflict (league_code, start_year) do nothing;

-- The five transfers have an article item in both leagues. Adopt an existing external ID
-- when there is no AJHL franchise yet. All older identities then attach to that same ID.
create temp table ajhl_keys as
select a.franchise, coalesce(own.franchise_id, known.entity_id::integer) as franchise_id
from (select distinct franchise from ajhl_seed) a
left join core.franchise own on own.source_key = 'ajhl:' || a.franchise
  and own.source_id = (select source_id from ajhl_sources where code = 'wikipedia')
left join ajhl_ids x on x.franchise = a.franchise and x.article_title in
  ('Blackfalds Bulldogs', 'Brooks Bandits', 'Okotoks Oilers', 'Sherwood Park Crusaders', 'Spruce Grove Saints')
left join core.external_id known on known.entity_kind = 'franchise' and known.external_key = x.qid
  and known.source_id = (select source_id from ajhl_sources where code = 'wikidata');
create unique index on ajhl_keys (franchise);
create unique index on ajhl_keys (franchise_id);

insert into core.franchise (sport_code, source_id, source_key)
select 'hockey', (select source_id from ajhl_sources where code = 'wikipedia'), 'ajhl:' || franchise
from ajhl_keys where franchise_id is null
on conflict (source_id, source_key) do nothing;
update ajhl_keys k set franchise_id = f.franchise_id
from core.franchise f
where k.franchise_id is null and f.source_key = 'ajhl:' || k.franchise
  and f.source_id = (select source_id from ajhl_sources where code = 'wikipedia');

create temp table ajhl_eras as
select f.franchise_id, a.club, a.location, a.nickname, a.first_year, a.last_year,
       daterange(make_date(a.first_year, 7, 1),
                 case when a.last_year = 2023 and a.franchise in ('BULLDOGS','BANDITS','OILERS','CRUSADERS','SAINTS')
                      then date '2024-02-01' else make_date(a.last_year + 1, 7, 1) end) as era
from ajhl_seed a join ajhl_keys f using (franchise);

-- Existing identity ranges (including the BCHL side of the transfer) take precedence.
insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(a.franchise_id, lower(p.era)), a.franchise_id, p.era, a.location, a.nickname, a.club, 'CA',
       (select source_id from ajhl_sources where code = 'wikipedia')
from ajhl_eras a
cross join lateral unnest(datemultirange(a.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = a.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select a.franchise_id, s.season_id, i.franchise_identity_id, (select source_id from ajhl_sources where code = 'wikipedia')
from ajhl_eras a
join core.season s on s.league_code = 'ajhl' and s.start_year between a.first_year and a.last_year
join core.franchise_identity i on i.franchise_id = a.franchise_id and i.valid_during @> make_date(s.start_year, 11, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select a.franchise_id, 'ajhl', p.era, (select source_id from ajhl_sources where code = 'wikipedia')
from (select franchise_id, range_agg(era) as eras from ajhl_eras group by franchise_id) a
cross join lateral unnest(a.eras -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = a.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season_affiliation (team_season_id, position, label, parent_league_code, source_id)
select t.team_season_id, 1, case when s.start_year < 2008 then 'CJAHL' else 'CJHL' end,
       'cjhl', (select source_id from ajhl_sources where code = 'wikipedia')
from core.team_season t join core.season s using (season_id)
where s.league_code = 'ajhl' and s.start_year >= 1993
on conflict (team_season_id, position) do nothing;

insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', a.franchise_id, (select source_id from ajhl_sources where code = 'wikidata'), x.qid
from ajhl_ids x join ajhl_keys a using (franchise)
on conflict do nothing;

select count(*) as ajhl_franchises from ajhl_keys;
select count(*) as ajhl_club_seasons from core.team_season join core.season using (season_id) where league_code = 'ajhl';
commit;
