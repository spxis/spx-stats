-- SPHL clubs and franchise moves from English Wikipedia (CC BY-SA 4.0).
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('US', 'United States') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;

insert into ref.league (league_code, sport_code, country_code, notes) values
  ('sphl', 'hockey', 'US', 'Single-A independent professional hockey. Began in 2004 with surviving clubs from the SEHL and WHA2 and expansion clubs.')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('sphl', daterange(date '2004-07-01', date '2023-08-01'), 'Southern Professional Hockey League', 'SPHL'),
  ('sphl', daterange(date '2023-08-01', null), 'SPHL', 'SPHL')
on conflict do nothing;

create temp table sphl_source as select source_id from meta.source where code = 'wikipedia';
insert into core.season (league_code, start_year, end_year, label, source_id)
select 'sphl', season, season + 1, season || '-' || right((season + 1)::text, 2), (select source_id from sphl_source)
from legacy_wikipedia_hockey_minor.season where league = 'sphl'
on conflict (league_code, start_year) do nothing;

create temp table sphl_seed (club text, league text, first_year int, last_year int, franchise text,
                           country text, display text, location text, nickname text, article_title text, note text);
\copy sphl_seed from 'db/seed/hockey_sphl_club.csv' with (format csv, header true)

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from sphl_source), m.franchise
from sphl_seed m join legacy_wikipedia_hockey_minor.team_season t on t.league = m.league and lower(t.team_name) = lower(m.club)
  and t.season between m.first_year and m.last_year
on conflict (source_id, source_key) do nothing;

create temp table sphl_clubs as
select t.season, t.team_name, s.season_id, f.franchise_id, m.display, m.location, coalesce(m.nickname, '') as nickname, m.country
from legacy_wikipedia_hockey_minor.team_season t
join core.season s on s.league_code = t.league and s.start_year = t.season
left join sphl_seed m on m.league = t.league and lower(m.club) = lower(t.team_name) and t.season between m.first_year and m.last_year
left join core.franchise f on f.source_id = (select source_id from sphl_source) and f.source_key = m.franchise
where t.league = 'sphl';
do $$
declare missing text;
begin
  select string_agg(season || ' ' || team_name, ', ') into missing from sphl_clubs where franchise_id is null;
  if missing is not null then raise exception 'SPHL clubs without a franchise: %', missing; end if;
end $$;
create unique index on sphl_clubs (season_id, franchise_id);

create temp table sphl_eras as
select franchise_id, display, location, nickname, country,
       unnest(range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1)))) as era
from sphl_clubs
group by franchise_id, display, location, nickname, country;

update core.franchise_identity i
set valid_during = x.era, full_name = x.display, location = x.location, nickname = x.nickname, country_code = x.country
from sphl_eras x
where i.franchise_id = x.franchise_id and lower(i.valid_during) = lower(x.era) and i.source_id = (select source_id from sphl_source)
  and (i.valid_during, i.full_name, i.location, i.nickname, i.country_code) is distinct from
      (x.era, x.display, x.location, x.nickname, x.country);

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era, x.location, x.nickname, x.display, x.country,
       (select source_id from sphl_source)
from sphl_eras x
cross join lateral unnest(datemultirange(x.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from sphl_source)
from sphl_clubs c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season, 11, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select x.franchise_id, 'sphl', p.era, (select source_id from sphl_source)
from (select franchise_id, range_agg(era) as eras from sphl_eras group by franchise_id) x
cross join lateral unnest(x.eras -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

update core.franchise f set notes = m.note
from sphl_seed m
where f.source_id = (select source_id from sphl_source) and f.source_key = m.franchise
  and m.note is not null and f.notes is distinct from m.note;

create temp table sphl_ids (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy sphl_ids from 'db/seed/hockey_sphl_club_ids.csv' with (format csv, header true)
insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', f.franchise_id, w.source_id, x.qid
from sphl_ids x
join core.franchise f on f.source_id = (select source_id from sphl_source) and f.source_key = x.franchise_key
join meta.source w on w.code = 'wikidata'
on conflict do nothing;

select count(distinct franchise_id) as franchises, count(*) as team_seasons from sphl_clubs;
commit;
