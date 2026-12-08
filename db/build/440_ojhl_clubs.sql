-- Ontario junior club histories, from English Wikipedia (CC BY-SA 4.0) and Wikidata (CC0).
begin;

insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey') on conflict do nothing;
insert into ref.country (country_code, name) values ('CA', 'Canada'), ('US', 'United States') on conflict do nothing;
insert into meta.source (code, name, kind, licence, attribution, url) values
  ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0', 'English Wikipedia contributors, CC BY-SA 4.0', 'https://en.wikipedia.org'),
  ('wikidata', 'Wikidata', 'website', 'CC0', 'Wikidata contributors', 'https://www.wikidata.org')
on conflict (code) do nothing;

insert into ref.league (league_code, sport_code, country_code, notes) values
  ('ojhl', 'hockey', 'CA', 'Junior B from 1954 through 1991–92; Junior A pilot in 1992–93 with Junior B provincial playdowns; Junior A from 1993–94'),
  ('ojhlcchl', 'hockey', 'CA', 'One-season Junior A league formed in the 2009 Ontario split'),
  ('cjhl', 'hockey', 'CA', 'Canadian Junior Hockey League umbrella and national championship')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('ojhl', daterange('1954-07-01', '1992-07-01'), 'Central Junior B Hockey League', 'CJBHL'),
  ('ojhl', daterange('1992-07-01', '1993-07-01'), 'Central Junior A Hockey League', 'CJAHL'),
  ('ojhl', daterange('1993-07-01', '2008-07-01'), 'Ontario Provincial Junior A Hockey League', 'OPJHL'),
  ('ojhl', daterange('2008-07-01', '2009-07-01'), 'Ontario Junior Hockey League', 'OJHL'),
  ('ojhl', daterange('2009-07-01', '2010-07-01'), 'Ontario Junior A Hockey League', 'OJAHL'),
  ('ojhl', daterange('2010-07-01', null), 'Ontario Junior Hockey League', 'OJHL'),
  ('ojhlcchl', daterange('2009-07-01', '2010-07-01'), 'Central Canadian Hockey League', 'CCHL')
on conflict do nothing;

create temp table oj_source as select source_id, code from meta.source where code in ('wikipedia', 'wikidata');
create temp table oj_seed (club text, league text, first_year int, last_year int, franchise text,
                           country text, display text, article text, location text, nickname text);
\copy oj_seed from 'db/seed/hockey_ojhl_club.csv' with (format csv, header true)
create temp table oj_ids (franchise text, qid text primary key, article_title text, revision_id bigint);
\copy oj_ids from 'db/seed/hockey_ojhl_club_ids.csv' with (format csv, header true)

insert into core.season (league_code, start_year, end_year, label, source_id)
select league, season, season + 1, season || '-' || right((season + 1)::text, 2),
       (select source_id from oj_source where code = 'wikipedia')
from legacy_wikipedia_hockey_minor.season where league in ('ojhl', 'ojhlcchl')
on conflict (league_code, start_year) do nothing;

-- A Wikidata-confirmed continuation keeps the franchise already in the database.
create temp table oj_matches as
select i.franchise, min(x.entity_id)::integer as franchise_id
from oj_ids i join core.external_id x on x.external_key = i.qid and x.entity_kind = 'franchise'
join oj_source w on w.code = 'wikidata' and x.source_id = w.source_id
group by i.franchise having count(distinct x.entity_id) = 1;
do $$
begin
  if exists (
    select 1 from oj_ids i join core.external_id x on x.external_key = i.qid and x.entity_kind = 'franchise'
    join oj_source w on w.code = 'wikidata' and x.source_id = w.source_id
    group by i.franchise having count(distinct x.entity_id) > 1
  ) then raise exception 'Conflicting Wikidata franchise matches in the Ontario junior club seed'; end if;
end $$;

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from oj_source where code = 'wikipedia'), m.franchise
from oj_seed m join legacy_wikipedia_hockey_minor.team_season t
  on t.league = m.league and t.team_name = m.club and t.season between m.first_year and m.last_year
where not exists (select 1 from oj_matches x where x.franchise = m.franchise)
on conflict (source_id, source_key) do nothing;

create temp table oj_clubs as
select t.season, t.team_name, t.league, s.season_id,
       coalesce(x.franchise_id, f.franchise_id) as franchise_id, m.franchise,
       m.display, m.location, m.nickname, m.country
from legacy_wikipedia_hockey_minor.team_season t
join core.season s on s.league_code = t.league and s.start_year = t.season
left join oj_seed m on m.league = t.league and m.club = t.team_name and t.season between m.first_year and m.last_year
left join oj_matches x on x.franchise = m.franchise
left join core.franchise f on f.source_id = (select source_id from oj_source where code = 'wikipedia')
                          and f.source_key = m.franchise
where t.league in ('ojhl','ojhlcchl');

do $$
declare missing text;
begin
  select string_agg(season || ' ' || team_name, ', ') into missing from oj_clubs where franchise_id is null;
  if missing is not null then raise exception 'Ontario junior teams without a franchise: %', missing; end if;
end $$;
create unique index on oj_clubs (season_id, franchise_id);

create temp table oj_eras as
select franchise_id, display, location, nickname, country,
       unnest(range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1)))) as era
from oj_clubs
group by franchise_id, display, location, nickname, country;

insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era, x.location, x.nickname, x.display, x.country,
       (select source_id from oj_source where code = 'wikipedia')
from oj_eras x
cross join lateral unnest(datemultirange(x.era) -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from oj_source where code = 'wikipedia')
from oj_clubs c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season, 11, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.franchise_league (franchise_id, league_code, valid_during, source_id)
select x.franchise_id, x.league, p.era, (select source_id from oj_source where code = 'wikipedia')
from (select franchise_id, league, range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1))) as eras
      from oj_clubs group by franchise_id, league) x
cross join lateral unnest(x.eras -
  coalesce((select range_agg(l.valid_during) from core.franchise_league l where l.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select distinct 'franchise', c.franchise_id, w.source_id, x.qid
from oj_ids x join oj_clubs c using (franchise) join oj_source w on w.code = 'wikidata'
on conflict do nothing;

select count(distinct franchise_id) as franchises, count(*) as team_seasons from oj_clubs;
commit;
