-- Saskatchewan Junior Hockey League club eras, English Wikipedia (CC BY-SA 4.0)
-- and linked Wikidata items (CC0). The earlier 1948–66 league is separate.
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('CA', 'Canada'), ('US', 'United States') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;

insert into ref.league (league_code, sport_code, country_code, notes) values
  ('sjhl', 'hockey', 'CA', 'Junior A in 1968–70 and Tier II Junior A from the 1970 realignment')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('sjhl', daterange(date '1968-07-01', date '1973-07-01'), 'Saskatchewan Amateur Junior Hockey League', 'SAJHL'),
  ('sjhl', daterange(date '1973-07-01', date '1980-07-01'), 'Saskatchewan Junior Hockey League', 'SJHL'),
  ('sjhl', daterange(date '1980-07-01', date '1987-07-01'), 'Saskatchewan Amateur Junior Hockey League', 'SAJHL'),
  ('sjhl', daterange(date '1987-07-01', null), 'Saskatchewan Junior Hockey League', 'SJHL')
on conflict do nothing;

create temp table sjhl_source as select source_id from meta.source where code = 'wikipedia';
insert into core.season (league_code, start_year, end_year, label, source_id)
select league, season, season + 1, season || '-' || right((season + 1)::text, 2), (select source_id from sjhl_source)
from legacy_wikipedia_hockey_minor.season where league = 'sjhl'
on conflict (league_code, start_year) do nothing;

create temp table sjhl_seed (first_year int, last_year int, franchise_key text, name text, city text,
                            nickname text, country text, article text, revision_id bigint, qid text);
\copy sjhl_seed from 'db/seed/hockey_sjhl_club.csv' with (format csv, header true)
create temp table sjhl_keys as
select m.franchise_key, coalesce(linked.source_key, m.franchise_key) as source_key
from (select distinct franchise_key from sjhl_seed) m
left join lateral (
  select min(f.source_key) as source_key
  from sjhl_seed e join core.external_id x on x.external_key = e.qid and x.entity_kind = 'franchise'
  join meta.source w on w.source_id = x.source_id and w.code = 'wikidata'
  join core.franchise f on f.franchise_id = x.entity_id and f.sport_code = 'hockey'
  where e.franchise_key = m.franchise_key
  having count(distinct f.franchise_id) = 1
) linked on true;

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from sjhl_source), k.source_key
from sjhl_keys k
where not exists (select 1 from core.franchise f where f.sport_code = 'hockey' and f.source_key = k.source_key)
on conflict (source_id, source_key) do nothing;

create temp table sjhl_clubs as
select s.start_year, s.season_id, f.franchise_id, m.name, m.city, m.nickname, m.country,
       m.first_year, m.last_year
from sjhl_seed m join sjhl_keys k using (franchise_key)
join core.franchise f on f.sport_code = 'hockey' and f.source_key = k.source_key
join core.season s on s.league_code = 'sjhl' and s.start_year between m.first_year and m.last_year;
create unique index on sjhl_clubs (season_id, franchise_id);

create temp table sjhl_eras as
select distinct franchise_id, name, city, nickname, country,
       daterange(make_date(first_year, 7, 1), case when last_year < 9999 then make_date(last_year + 1, 7, 1) end) as era
from sjhl_clubs;

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(e.franchise_id, lower(p.era)), e.franchise_id, p.era, e.city, e.nickname, e.name, e.country,
       (select source_id from sjhl_source)
from sjhl_eras e
cross join lateral unnest(datemultirange(e.era) - coalesce((select range_agg(i.valid_during)
  from core.franchise_identity i where i.franchise_id = e.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from sjhl_source)
from sjhl_clubs c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.start_year, 11, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select e.franchise_id, 'sjhl', p.era, (select source_id from sjhl_source)
from (select franchise_id, range_agg(era) as eras from sjhl_eras group by franchise_id) e
cross join lateral unnest(e.eras - coalesce((select range_agg(l.valid_during)
  from core.franchise_league l where l.franchise_id = e.franchise_id), '{}'::datemultirange)) p(era);

insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select distinct 'franchise', f.franchise_id, w.source_id, m.qid
from sjhl_seed m join sjhl_keys k using (franchise_key)
join core.franchise f on f.sport_code = 'hockey' and f.source_key = k.source_key
join meta.source w on w.code = 'wikidata'
where m.qid is not null
on conflict do nothing;

select count(distinct franchise_id) as franchises, count(*) as club_seasons from sjhl_clubs;
commit;
