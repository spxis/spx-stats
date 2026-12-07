-- United States Hockey League clubs and dated identities from English Wikipedia (CC BY-SA 4.0).
-- Runs after the AHL and IHL club builds, which supply Milwaukee and Des Moines.
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('CA', 'Canada'), ('US', 'United States') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;

insert into ref.league (league_code, sport_code, country_code, founded_on, notes) values
  ('ushl', 'hockey', 'US', null, 'Senior hockey from 1961, all-junior from 1979, USA Hockey Tier I from 2002–03')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('ushl', daterange(date '1961-07-01', null), 'United States Hockey League', 'USHL')
on conflict do nothing;

create temp table ushl_source as select source_id from meta.source where code = 'wikipedia';
insert into core.season (league_code, start_year, end_year, label, notes, source_id)
select 'ushl', season, season + 1, season || '-' || right((season + 1)::text, 2),
       case when season < 1977 then 'Senior hockey'
            when season < 1979 then 'Senior and junior hockey'
            when season < 2002 then 'Tier II junior hockey' else 'Tier I junior hockey' end,
       (select source_id from ushl_source)
from legacy_wikipedia_hockey_minor.season where league = 'ushl'
on conflict (league_code, start_year) do nothing;

create temp table ushl_seed (club text, league text, first_year int, last_year int, franchise text,
                           country text, display text, note text, location text, nickname text);
\copy ushl_seed from 'db/seed/hockey_ushl_club.csv' with (format csv, header true)

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from ushl_source), m.franchise
from ushl_seed m join legacy_wikipedia_hockey_minor.team_season t on t.league = m.league and t.team_name = m.club
  and t.season between m.first_year and m.last_year
where m.franchise like 'ushl:%'
on conflict (source_id, source_key) do nothing;

create temp table ushl_clubs as
select t.season, t.team_name, s.season_id, f.franchise_id, m.display, coalesce(m.location, '') as location, coalesce(m.nickname, '') as nickname, m.country
from legacy_wikipedia_hockey_minor.team_season t
join core.season s on s.league_code = t.league and s.start_year = t.season
left join ushl_seed m on m.club = t.team_name and t.season between m.first_year and m.last_year
left join core.franchise f on f.source_id = (select source_id from ushl_source) and f.source_key = m.franchise
where t.league = 'ushl';
do $$
declare missing text;
begin
  select string_agg(season || ' ' || team_name, ', ') into missing from ushl_clubs where franchise_id is null;
  if missing is not null then raise exception 'USHL clubs without a franchise: %', missing; end if;
end $$;
create unique index on ushl_clubs (season_id, franchise_id);

create temp table ushl_eras as
select franchise_id, display, location, nickname, country,
       unnest(range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1)))) as era
from ushl_clubs
group by franchise_id, display, location, nickname, country;

update core.franchise_identity i
set valid_during = x.era, full_name = x.display, location = x.location, nickname = x.nickname, country_code = x.country
from ushl_eras x
where i.franchise_id = x.franchise_id and lower(i.valid_during) = lower(x.era) and i.source_id = (select source_id from ushl_source)
  and (i.valid_during, i.full_name, i.location, i.nickname, i.country_code) is distinct from
      (x.era, x.display, x.location, x.nickname, x.country);

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era, x.location, x.nickname, x.display, x.country,
       (select source_id from ushl_source)
from ushl_eras x
cross join lateral unnest(datemultirange(x.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from ushl_source)
from ushl_clubs c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season, 11, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select x.franchise_id, 'ushl', p.era, (select source_id from ushl_source)
from (select franchise_id, range_agg(era) as eras from ushl_eras group by franchise_id) x
cross join lateral unnest(x.eras -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

create temp table ushl_ids (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy ushl_ids from 'db/seed/hockey_ushl_club_ids.csv' with (format csv, header true)
insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', f.franchise_id, w.source_id, x.qid
from ushl_ids x
join core.franchise f on f.source_id = (select source_id from ushl_source) and f.source_key = x.franchise_key
join meta.source w on w.code = 'wikidata'
on conflict do nothing;

select count(distinct franchise_id) as franchises, count(*) as team_seasons from ushl_clubs;
commit;
