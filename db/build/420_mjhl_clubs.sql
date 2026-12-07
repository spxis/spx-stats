-- Winnipeg and District League and Manitoba Junior Hockey League, from English Wikipedia (CC BY-SA 4.0).
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('CA', 'Canada') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;

insert into ref.league (league_code, sport_code, country_code, notes)
values ('mjhl', 'hockey', 'CA', 'Manitoba junior hockey. Junior A after the 1970 reorganization.')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('mjhl', daterange(date '1917-07-01', date '1931-07-01'), 'Winnipeg and District League', 'WDL'),
  ('mjhl', daterange(date '1931-07-01', null), 'Manitoba Junior Hockey League', 'MJHL')
on conflict do nothing;

create temp table mjhl_source as select source_id from meta.source where code = 'wikipedia';
insert into core.season (league_code, start_year, end_year, label, source_id, notes)
select 'mjhl', season, season + 1, season || '-' || right((season + 1)::text, 2), (select source_id from mjhl_source),
       case when season >= 1970 then 'Junior A' else 'Junior hockey, Memorial Cup era' end
from legacy_wikipedia_hockey_minor.season where league = 'mjhl'
on conflict (league_code, start_year) do nothing;

create temp table mjhl_seed (club text, first_year int, last_year int, franchise text, country text,
                            location text, nickname text, article text, aliases text);
\copy mjhl_seed from 'db/seed/hockey_mjhl_club.csv' with (format csv, header true)
create temp table mjhl_items (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy mjhl_items from 'db/seed/hockey_mjhl_club_ids.csv' with (format csv, header true)
create temp table mjhl_existing as
select distinct i.franchise_key, f.franchise_id
from mjhl_items i join meta.source w on w.code = 'wikidata'
join core.external_id x on x.source_id = w.source_id and x.entity_kind = 'franchise' and x.external_key = i.qid
join core.franchise f on f.franchise_id = x.entity_id and f.sport_code = 'hockey';
create unique index on mjhl_existing (franchise_key);

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from mjhl_source), m.franchise
from mjhl_seed m join legacy_wikipedia_hockey_minor.team_season t on t.league = 'mjhl' and t.team_name = m.club
  and t.season between m.first_year and m.last_year
where not exists (select 1 from mjhl_existing x where x.franchise_key = m.franchise)
on conflict (source_id, source_key) do nothing;

create temp table mjhl_clubs as
select t.season, t.team_name, s.season_id, coalesce(x.franchise_id, f.franchise_id) as franchise_id,
       m.franchise, coalesce(m.location, '') as location, coalesce(m.nickname, '') as nickname, m.country,
       t.affiliation is distinct from 'Turnbull Cup opponent' as league_member
from legacy_wikipedia_hockey_minor.team_season t
join core.season s on s.league_code = t.league and s.start_year = t.season
left join mjhl_seed m on m.club = t.team_name and t.season between m.first_year and m.last_year
left join mjhl_existing x on x.franchise_key = m.franchise
left join core.franchise f on f.source_id = (select source_id from mjhl_source) and f.source_key = m.franchise
where t.league = 'mjhl';
alter table mjhl_clubs alter franchise_id set not null;
create unique index on mjhl_clubs (season_id, franchise_id);

create temp table mjhl_eras as
select franchise_id, team_name, location, nickname, country,
       unnest(range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1)))) as era
from mjhl_clubs group by franchise_id, team_name, location, nickname, country;

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era, x.location, x.nickname, x.team_name, x.country,
       (select source_id from mjhl_source)
from mjhl_eras x
cross join lateral unnest(datemultirange(x.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from mjhl_source)
from mjhl_clubs c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season, 11, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select x.franchise_id, 'mjhl', p.era, (select source_id from mjhl_source)
from (select franchise_id,
             range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1))) as eras
      from mjhl_clubs where league_member group by franchise_id) x
cross join lateral unnest(x.eras -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select distinct 'franchise', c.franchise_id, w.source_id, x.qid
from mjhl_items x join mjhl_clubs c on c.franchise = x.franchise_key
join meta.source w on w.code = 'wikidata'
on conflict do nothing;

select count(distinct franchise_id) as franchises, count(*) as team_seasons from mjhl_clubs;
commit;
