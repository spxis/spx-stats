-- SJHL home arenas from English Wikipedia club and venue histories (CC BY-SA 4.0).
-- Where Wikipedia links a venue's Wikidata item, reuse the venue under that item.
begin;

create temp table sjhl_sources as select code, source_id from meta.source where code in ('wikipedia', 'wikidata');
create temp table sjhl_team as
select s.start_year, ts.team_season_id, ts.franchise_id, i.full_name as club
from core.team_season ts join core.season s using (season_id) join core.franchise_identity i using (franchise_identity_id)
where s.league_code = 'sjhl';

create temp table sjhl_home (club text, first_year int, last_year int, venue text, city text, country text, article_title text, revision_id bigint, qid text);
\copy sjhl_home from 'db/seed/hockey_sjhl_home.csv' with (format csv, header true)

-- Reuse the Wikidata venue id where it exists. Keep a named arena without an item under Wikipedia.
create temp table sjhl_venue_sources as
select h.*, s.source_id, coalesce(h.qid, 'sjhl:venue:' || h.city || ':' || case when h.venue in ('CN Community Centre', 'Melville Communiplex') then 'Communiplex' else h.venue end) as source_key,
       daterange(make_date(h.first_year, 7, 1), case when h.last_year < 9999 then make_date(h.last_year + 1, 7, 1) end) as era
from sjhl_home h join sjhl_sources s on s.code = case when h.qid is null then 'wikipedia' else 'wikidata' end;
create temp table sjhl_existing_venues as
select h.source_id, h.source_key, coalesce(max(v.venue_id) filter (where (v.source_id, v.source_key) = (h.source_id, h.source_key)),
       case when count(distinct v.venue_id) = 1 then min(v.venue_id) end) as venue_id
from sjhl_venue_sources h
left join core.venue v on (v.source_id, v.source_key) = (h.source_id, h.source_key)
  or (v.country_code = h.country and core.fold_text(v.city) = core.fold_text(h.city)
      and exists (select from core.venue_name n where n.venue_id = v.venue_id and core.fold_text(n.name) = core.fold_text(h.venue)))
group by h.source_id, h.source_key;

insert into core.venue (city, country_code, source_id, source_key, kind)
select distinct on (h.source_key) h.city, h.country, h.source_id, h.source_key, 'arena'
from sjhl_venue_sources h join sjhl_existing_venues e using (source_id, source_key)
where e.venue_id is null
order by h.source_key, h.first_year desc, h.venue
on conflict (source_id, source_key) do nothing;

update sjhl_existing_venues e set venue_id = v.venue_id
from core.venue v where (v.source_id, v.source_key) = (e.source_id, e.source_key) and e.venue_id is null;

insert into core.venue_name (venue_id, valid_during, name)
select distinct e.venue_id, p.span, h.venue
from sjhl_venue_sources h join sjhl_existing_venues e using (source_id, source_key)
cross join lateral unnest(datemultirange(h.era) - coalesce((select range_agg(n.valid_during)
  from core.venue_name n where n.venue_id = e.venue_id), '{}'::datemultirange)) p(span);

create temp table sjhl_venues as
select t.team_season_id, t.franchise_id, t.start_year,
       daterange(make_date(t.start_year, 7, 1), make_date(t.start_year + 1, 7, 1)) as span, e.venue_id
from sjhl_team t
join sjhl_venue_sources h on h.club = t.club and t.start_year between h.first_year and h.last_year
join sjhl_existing_venues e using (source_id, source_key);
create unique index on sjhl_venues (team_season_id) where span @> make_date(start_year, 11, 15);

update core.team_season t set home_venue_id = v.venue_id
from sjhl_venues v
where t.team_season_id = v.team_season_id and t.home_venue_id is null and v.venue_id is not null
  and v.span @> make_date(v.start_year, 11, 15);

insert into core.franchise_venue (franchise_id, venue_id, valid_during, source_id)
select x.franchise_id, x.venue_id, p.span, (select source_id from sjhl_sources where code = 'wikipedia')
from (select franchise_id, venue_id, range_agg(span) as spans
      from sjhl_venues where venue_id is not null group by franchise_id, venue_id) x
cross join lateral unnest(x.spans -
  coalesce((select range_agg(v.valid_during) from core.franchise_venue v where v.franchise_id = x.franchise_id), '{}'::datemultirange)) p(span);

select count(*) as club_seasons_with_arenas from sjhl_venues where venue_id is not null;
commit;
