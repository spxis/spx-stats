-- CCHL home arenas from dated English Wikipedia club histories (CC BY-SA 4.0).
-- Where Wikipedia links a venue's Wikidata item, reuse the venue under that item.
begin;

create temp table cchl_sources as select code, source_id from meta.source where code in ('wikipedia', 'wikidata');
create temp table cchl_ids (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy cchl_ids from 'db/seed/hockey_cchl_club_ids.csv' with (format csv, header true)
create temp table cchl_existing as
select i.franchise_key, min(x.entity_id) as franchise_id
from cchl_ids i
join core.external_id x on x.external_key = i.qid and x.entity_kind = 'franchise'
join cchl_sources s on s.source_id = x.source_id and s.code = 'wikidata'
group by i.franchise_key;

create temp table cchl_team as
select s.start_year, ts.team_season_id, f.franchise_id, coalesce(e.franchise_key, f.source_key) as franchise_key
from core.team_season ts join core.season s using (season_id) join core.franchise f using (franchise_id)
left join cchl_existing e using (franchise_id)
where s.league_code = 'cchl';

create temp table cchl_home (franchise_key text, first_year int, last_year int, venue text, city text, country text, article_title text, qid text);
\copy cchl_home from 'db/seed/hockey_cchl_home.csv' with (format csv, header true)

-- Reuse the Wikidata venue id where it exists. Keep a named arena without an item under Wikipedia.
create temp table cchl_venue_sources as
select h.*, s.source_id, coalesce(h.qid, 'cchl:venue:' || h.city || ':' || h.venue) as source_key,
       daterange(make_date(h.first_year, 7, 1), make_date(h.last_year + 1, 7, 1)) as era
from cchl_home h join cchl_sources s on s.code = case when h.qid is null then 'wikipedia' else 'wikidata' end;
insert into core.venue (city, country_code, source_id, source_key, kind)
select distinct on (h.source_key) h.city, h.country, h.source_id, h.source_key, 'arena'
from cchl_venue_sources h
where not exists (select 1 from core.venue v join core.venue_name n using (venue_id)
                  where core.fold_text(n.name) = core.fold_text(h.venue)
                    and core.fold_text(v.city) = core.fold_text(h.city) and v.country_code = h.country)
order by h.source_key, h.first_year desc, h.venue
on conflict (source_id, source_key) do nothing;

insert into core.venue_name (venue_id, valid_during, name)
select distinct on (v.venue_id) v.venue_id, daterange(null, null), h.venue
from cchl_venue_sources h join core.venue v using (source_id, source_key)
where not exists (select 1 from core.venue_name n where n.venue_id = v.venue_id)
order by v.venue_id, h.first_year desc, h.venue;

create temp table cchl_venues as
select t.team_season_id, t.franchise_id, t.start_year, h.venue,
       h.era * daterange(make_date(t.start_year, 7, 1), make_date(t.start_year + 1, 7, 1)) as span,
       coalesce(by_id.venue_id, by_name.venue_id) as venue_id
from cchl_team t
join cchl_venue_sources h on h.franchise_key = t.franchise_key and t.start_year between h.first_year and h.last_year
left join core.venue by_id on by_id.source_key = h.source_key and by_id.source_id = h.source_id
left join lateral (
  select min(v.venue_id) as venue_id from core.venue v join core.venue_name n using (venue_id)
  where core.fold_text(n.name) = core.fold_text(h.venue) and core.fold_text(v.city) = core.fold_text(h.city) and v.country_code = h.country
  having count(distinct v.venue_id) = 1
) by_name on true;
create unique index on cchl_venues (team_season_id) where span @> make_date(start_year, 11, 15);

update core.team_season t set home_venue_id = v.venue_id
from cchl_venues v
where t.team_season_id = v.team_season_id and t.home_venue_id is null and v.venue_id is not null
  and v.span @> make_date(v.start_year, 11, 15);

insert into core.franchise_venue (franchise_id, venue_id, valid_during, source_id)
select x.franchise_id, x.venue_id, p.span, (select source_id from cchl_sources where code = 'wikipedia')
from (select franchise_id, venue_id, range_agg(span) as spans
      from cchl_venues where venue_id is not null group by franchise_id, venue_id) x
cross join lateral unnest(x.spans -
  coalesce((select range_agg(v.valid_during) from core.franchise_venue v where v.franchise_id = x.franchise_id), '{}'::datemultirange)) p(span);

select count(*) as club_seasons_with_arenas from cchl_venues where venue_id is not null;
commit;
