-- Central Canada Hockey League histories from English Wikipedia (CC BY-SA 4.0).
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('CA', 'Canada'), ('US', 'United States') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;

insert into ref.league (league_code, sport_code, country_code, notes)
values ('cchl', 'hockey', 'CA', 'Founded in 1961. Junior A with Memorial Cup eligibility through 1969–70, then Tier II Junior A.')
on conflict (league_code) do nothing;

-- Pembroke's history prints only the abbreviation for the league's first three seasons.
-- The 2010–11 article dates the second rename to January, without a day.
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('cchl', daterange('1961-07-01', '1964-07-01'), 'OHDJHL', 'OHDJHL'),
  ('cchl', daterange('1964-07-01', '2009-07-01'), 'Central Junior A Hockey League', 'CJHL'),
  ('cchl', daterange('2009-07-01', '2010-07-01'), 'Central Junior Hockey League', 'CJHL'),
  ('cchl', daterange('2010-07-01', '2011-01-01'), 'Central Hockey League', 'CHL'),
  ('cchl', daterange('2011-01-01', null), 'Central Canada Hockey League', 'CCHL')
on conflict do nothing;

create temp table cchl_sources as select code, source_id from meta.source where code in ('wikipedia', 'wikidata');
insert into core.season (league_code, start_year, end_year, label, notes, source_id)
select 'cchl', y, y + 1, y || '-' || right((y + 1)::text, 2),
       case when y < 1970 then 'Junior A (Memorial Cup era)' else 'Tier II Junior A' end,
       (select source_id from cchl_sources where code = 'wikipedia')
from generate_series(1961, 2026) as years(y)
on conflict (league_code, start_year) do nothing;

create temp table cchl_seed (first_year int, last_year int, franchise_key text, display text, location text, nickname text, article_title text);
\copy cchl_seed from 'db/seed/hockey_cchl_club.csv' with (format csv, header true)
create temp table cchl_ids (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy cchl_ids from 'db/seed/hockey_cchl_club_ids.csv' with (format csv, header true)

-- A verified Wikidata item takes precedence over a CCHL source key for a continuing club.
create temp table cchl_existing as
select i.franchise_key, min(x.entity_id)::integer as franchise_id, count(distinct x.entity_id) as matches
from cchl_ids i
join core.external_id x on x.entity_kind = 'franchise' and x.external_key = i.qid
join cchl_sources s on s.source_id = x.source_id and s.code = 'wikidata'
group by i.franchise_key;
do $$
begin
  if exists (select from cchl_existing where matches > 1) then
    raise exception 'CCHL Wikidata items identify multiple franchises for one club';
  end if;
  if exists (select from cchl_existing e join core.franchise f on f.source_key = e.franchise_key
             join cchl_sources s on s.source_id = f.source_id and s.code = 'wikipedia'
             where f.franchise_id <> e.franchise_id) then
    raise exception 'CCHL club key and Wikidata identify different franchises';
  end if;
end $$;

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from cchl_sources where code = 'wikipedia'), c.franchise_key
from cchl_seed c left join cchl_existing e using (franchise_key)
where e.franchise_id is null
on conflict (source_id, source_key) do nothing;

create temp table cchl_clubs as
select distinct c.franchise_key, coalesce(e.franchise_id, f.franchise_id) as franchise_id
from cchl_seed c left join cchl_existing e using (franchise_key)
left join core.franchise f on f.source_key = c.franchise_key and f.source_id = (select source_id from cchl_sources where code = 'wikipedia');
create unique index on cchl_clubs (franchise_key);
create unique index on cchl_clubs (franchise_id);

insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', c.franchise_id, s.source_id, x.qid
from cchl_ids x join cchl_clubs c using (franchise_key)
cross join cchl_sources s where s.code = 'wikidata'
on conflict do nothing;

create temp table cchl_eras as
select c.franchise_id, m.display, m.location, m.nickname, case when m.location = 'Massena' then 'US' else 'CA' end as country,
       daterange(make_date(m.first_year, 7, 1), make_date(m.last_year + 1, 7, 1)) as era
from cchl_seed m join cchl_clubs c using (franchise_key);

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era, x.location, x.nickname, x.display, x.country,
       (select source_id from cchl_sources where code = 'wikipedia')
from cchl_eras x
cross join lateral unnest(datemultirange(x.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select x.franchise_id, 'cchl', p.era, (select source_id from cchl_sources where code = 'wikipedia')
from (select franchise_id, range_agg(era) as eras from cchl_eras group by franchise_id) x
cross join lateral unnest(x.eras -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select x.franchise_id, s.season_id, i.franchise_identity_id, (select source_id from cchl_sources where code = 'wikipedia')
from core.season s
join cchl_eras x on x.era @> make_date(s.start_year, 11, 15)
join core.franchise_identity i on i.franchise_id = x.franchise_id and i.valid_during @> make_date(s.start_year, 11, 15)
where s.league_code = 'cchl' and s.start_year <> 2020
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

select count(*) as franchises from cchl_clubs;
commit;
