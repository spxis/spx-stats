-- Quebec and Maritimes major junior clubs and CHL affiliation from English Wikipedia (CC BY-SA 4.0).
-- Run after the Ontario club build so Cornwall and Montréal reuse their established franchise ids.
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('CA', 'Canada'), ('US', 'United States') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;

insert into ref.league (league_code, sport_code, country_code, founded_on, notes) values
  ('qmjhl', 'hockey', 'CA', null, 'Quebec and Maritimes major junior hockey, founded in 1969'),
  ('chl', 'hockey', 'CA', date '1975-05-09', 'Canadian major junior hockey umbrella and Memorial Cup competition')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('qmjhl', daterange(date '1969-07-01', date '2023-12-14'), 'Quebec Major Junior Hockey League', 'QMJHL'),
  ('qmjhl', daterange(date '2023-12-14', null), 'Quebec Maritimes Junior Hockey League', 'QMJHL'),
  ('chl', daterange(date '1975-05-09', null), 'Canadian Hockey League', 'CHL')
on conflict do nothing;

create temp table qmjhl_source as select source_id from meta.source where code = 'wikipedia';
insert into core.season (league_code, start_year, end_year, label, source_id)
select 'qmjhl', season, season + 1, season || '-' || right((season + 1)::text, 2), (select source_id from qmjhl_source)
from legacy_wikipedia_hockey_minor.season where league = 'qmjhl'
on conflict (league_code, start_year) do nothing;

create temp table qmjhl_seed (club text, league text, first_year int, last_year int, franchise text,
                           country text, display text, note text, location text, nickname text);
\copy qmjhl_seed from 'db/seed/hockey_qmjhl_club.csv' with (format csv, header true)

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from qmjhl_source), m.franchise
from qmjhl_seed m join legacy_wikipedia_hockey_minor.team_season t on t.league = m.league and t.team_name = m.club
  and t.season between m.first_year and m.last_year
on conflict (source_id, source_key) do nothing;

create temp table qmjhl_clubs as
select t.season, t.team_name, s.season_id, f.franchise_id, m.display, m.location, coalesce(m.nickname, '') as nickname, m.country
from legacy_wikipedia_hockey_minor.team_season t
join core.season s on s.league_code = t.league and s.start_year = t.season
left join qmjhl_seed m on m.club = t.team_name and t.season between m.first_year and m.last_year
left join core.franchise f on f.source_id = (select source_id from qmjhl_source) and f.source_key = m.franchise
where t.league = 'qmjhl';
do $$
declare missing text;
begin
  select string_agg(season || ' ' || team_name, ', ') into missing from qmjhl_clubs where franchise_id is null;
  if missing is not null then raise exception 'QMJHL clubs without a franchise: %', missing; end if;
end $$;
create unique index on qmjhl_clubs (season_id, franchise_id);

create temp table qmjhl_eras as
select franchise_id, display, location, nickname, country,
       unnest(range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1)))) as era
from qmjhl_clubs
group by franchise_id, display, location, nickname, country;

-- Earlier Memorial Cup builds can have added fragments of the Cornwall identity.
-- Fill each fragment in place and stop an extension at the next existing identity.
create temp table qmjhl_identity_updates as
select i.franchise_identity_id, x.display, x.location, x.nickname, x.country,
       daterange(lower(i.valid_during), least(upper(x.era), next_identity.starts_on)) as era
from qmjhl_eras x
join core.franchise_identity i on i.franchise_id = x.franchise_id and i.valid_during <@ x.era
left join lateral (
  select min(lower(j.valid_during)) as starts_on
  from core.franchise_identity j
  where j.franchise_id = i.franchise_id and lower(j.valid_during) > lower(i.valid_during)
) next_identity on true
where i.source_id = (select source_id from qmjhl_source);
update core.franchise_identity i
set valid_during = x.era, full_name = x.display, location = x.location, nickname = x.nickname, country_code = x.country
from qmjhl_identity_updates x
where i.franchise_identity_id = x.franchise_identity_id
  and (i.valid_during, i.full_name, i.location, i.nickname, i.country_code) is distinct from
      (x.era, x.display, x.location, x.nickname, x.country);

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era, x.location, x.nickname, x.display, x.country,
       (select source_id from qmjhl_source)
from qmjhl_eras x
cross join lateral unnest(datemultirange(x.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from qmjhl_source)
from qmjhl_clubs c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season, 11, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select x.franchise_id, 'qmjhl', p.era, (select source_id from qmjhl_source)
from (select franchise_id, range_agg(era) as eras from qmjhl_eras group by franchise_id) x
cross join lateral unnest(x.eras -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

-- The CHL is the QMJHL's umbrella, so affiliations coexist with QMJHL membership.
insert into core.team_season_affiliation (team_season_id, position, label, parent_league_code, source_id)
select ts.team_season_id, 1, 'CHL', 'chl', (select source_id from qmjhl_source)
from qmjhl_clubs c join core.team_season ts using (season_id, franchise_id)
where c.season >= 1975
on conflict (team_season_id, position) do nothing;

create temp table qmjhl_ids (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy qmjhl_ids from 'db/seed/hockey_qmjhl_club_ids.csv' with (format csv, header true)
insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', f.franchise_id, w.source_id, x.qid
from qmjhl_ids x
join core.franchise f on f.source_id = (select source_id from qmjhl_source) and f.source_key = x.franchise_key
join meta.source w on w.code = 'wikidata'
on conflict do nothing;

select count(distinct franchise_id) as franchises, count(*) as team_seasons from qmjhl_clubs;
commit;
