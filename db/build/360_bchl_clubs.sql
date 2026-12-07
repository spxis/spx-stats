-- British Columbia junior A clubs and league names from English Wikipedia (CC BY-SA 4.0).
-- The league began as Junior A, later competed as Tier II Junior A, and went independent in 2023.
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('CA', 'Canada'), ('US', 'United States') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;

insert into ref.league (league_code, sport_code, country_code, notes)
values ('bchl', 'hockey', 'CA', 'Junior A from 1961; Tier II Junior A after the early 1970s split; independent junior hockey from May 1, 2023.')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('bchl', daterange(date '1961-07-01', date '1963-07-01'), 'Okanagan-Mainline Junior Hockey League', 'OMJHL'),
  ('bchl', daterange(date '1963-07-01', date '1967-07-01'), 'Okanagan Junior Hockey League', 'OJHL'),
  ('bchl', daterange(date '1967-07-01', date '1995-07-01'), 'British Columbia Junior Hockey League', 'BCJHL'),
  ('bchl', daterange(date '1995-07-01', null), 'British Columbia Hockey League', 'BCHL')
on conflict do nothing;

create temp table bchl_source as select source_id from meta.source where code = 'wikipedia';
insert into core.season (league_code, start_year, end_year, label, source_id)
select 'bchl', year, year + 1, year || '-' || right((year + 1)::text, 2), (select source_id from bchl_source)
from generate_series(1961, 2026) as years(year)
on conflict (league_code, start_year) do nothing;

create temp table bchl_seed (franchise text, first_year int, last_year int, display text,
                            location text, nickname text, country text, article_title text);
\copy bchl_seed from 'db/seed/hockey_bchl_club.csv' with (format csv, header true)

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from bchl_source), franchise
from bchl_seed
on conflict (source_id, source_key) do nothing;

create temp table bchl_clubs as
select s.start_year as season, s.season_id, f.franchise_id, m.display, m.location, m.nickname, m.country
from bchl_seed m
join core.season s on s.league_code = 'bchl' and s.start_year between m.first_year and m.last_year
join core.franchise f on f.source_id = (select source_id from bchl_source) and f.source_key = m.franchise;
create unique index on bchl_clubs (season_id, franchise_id);

create temp table bchl_eras as
select franchise_id, display, location, nickname, country,
       unnest(range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1)))) as era
from bchl_clubs
group by franchise_id, display, location, nickname, country;

update core.franchise_identity i
set valid_during = x.era, full_name = x.display, location = x.location, nickname = x.nickname, country_code = x.country
from bchl_eras x
where i.franchise_id = x.franchise_id and lower(i.valid_during) = lower(x.era) and i.source_id = (select source_id from bchl_source)
  and (i.valid_during, i.full_name, i.location, i.nickname, i.country_code) is distinct from
      (x.era, x.display, x.location, x.nickname, x.country);

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era, x.location, x.nickname, x.display, x.country,
       (select source_id from bchl_source)
from bchl_eras x
cross join lateral unnest(datemultirange(x.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from bchl_source)
from bchl_clubs c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season, 11, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select x.franchise_id, 'bchl', p.era, (select source_id from bchl_source)
from (select e.franchise_id,
             range_agg(case when f.source_key in ('bchl:BLACKFALDS', 'bchl:BROOKS', 'bchl:OKOTOKS', 'bchl:SHERWOOD', 'bchl:SPRUCE')
                                  and lower(e.era) = date '2023-07-01'
                            then daterange(date '2024-02-01', upper(e.era)) else e.era end) as eras
      from bchl_eras e join core.franchise f using (franchise_id) group by e.franchise_id) x
cross join lateral unnest(x.eras -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

create temp table bchl_ids (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy bchl_ids from 'db/seed/hockey_bchl_club_ids.csv' with (format csv, header true)
insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', f.franchise_id, w.source_id, x.qid
from bchl_ids x
join core.franchise f on f.source_id = (select source_id from bchl_source) and f.source_key = x.franchise_key
join meta.source w on w.code = 'wikidata'
on conflict do nothing;

select count(distinct franchise_id) as franchises, count(*) as team_seasons from bchl_clubs;
commit;
