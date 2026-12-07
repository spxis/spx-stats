-- Season-dated NHL affiliations and home arenas of the two IHL eras. Runs after 244.
-- Wikipedia club and season articles (CC BY-SA 4.0), Wikidata item ids (CC0).
begin;

create temp table ihl_sources as select code, source_id from meta.source where code in ('wikipedia', 'wikidata');
create temp table ihl_team as
select s.league_code, s.start_year, ts.team_season_id, f.franchise_id, f.source_key as franchise_key, i.full_name
from core.team_season ts
join core.season s using (season_id)
join core.franchise f using (franchise_id)
join core.franchise_identity i on i.franchise_identity_id = ts.franchise_identity_id
where s.league_code in ('ihl', 'ihl2');

create temp table ihl_ids (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy ihl_ids from 'db/seed/hockey_ihl_club_ids.csv' with (format csv, header true)
insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', t.franchise_id, (select source_id from ihl_sources where code = 'wikidata'), x.qid
from ihl_ids x
join (select distinct franchise_key, franchise_id from ihl_team) t using (franchise_key)
on conflict do nothing;

create temp table ihl_home (franchise_key text, first_year int, last_year int, venue text, city text, country text, article_title text, qid text);
\copy ihl_home from 'db/seed/hockey_ihl_home.csv' with (format csv, header true)

-- Reuse the Wikidata venue id where it exists. Keep a named arena without an item under Wikipedia.
create temp table ihl_venue_sources as
select h.*, s.source_id, coalesce(h.qid, 'ihl:venue:' || h.city || ':' || h.venue) as source_key,
       daterange(case when h.franchise_key = 'ihl:DENVERMAVERICKS' and h.venue = 'Minneapolis Arena' then date '1959-12-03'
                      when h.franchise_key = 'ihl:COLUMBUS' and h.venue = 'DeltaPlex Arena' then date '1977-12-15'
                      else make_date(h.first_year, 7, 1) end,
                 case when h.franchise_key = 'ihl:DENVERMAVERICKS' and h.venue = 'Denver Coliseum' then date '1959-12-03'
                      when h.franchise_key = 'ihl:COLUMBUS' and h.venue = 'Hara Arena' then date '1977-12-15'
                      else make_date(h.last_year + 1, 7, 1) end) as era
from ihl_home h join ihl_sources s on s.code = case when h.qid is null then 'wikipedia' else 'wikidata' end;
insert into core.venue (city, country_code, source_id, source_key, kind)
select distinct on (h.source_key) h.city, h.country, h.source_id, h.source_key, 'arena'
from ihl_venue_sources h
where not exists (select 1 from core.venue v join core.venue_name n using (venue_id)
                  where core.fold_text(n.name) = core.fold_text(h.venue)
                    and core.fold_text(v.city) = core.fold_text(h.city) and v.country_code = h.country)
order by h.source_key, h.first_year desc, h.venue
on conflict (source_id, source_key) do nothing;

insert into core.venue_name (venue_id, valid_during, name)
select distinct on (v.venue_id) v.venue_id, daterange(null, null), h.venue
from ihl_venue_sources h join core.venue v using (source_id, source_key)
where not exists (select 1 from core.venue_name n where n.venue_id = v.venue_id)
order by v.venue_id, h.first_year desc, h.venue;

create temp table ihl_venues as
select t.team_season_id, t.franchise_id, t.start_year, h.venue,
       h.era * daterange(make_date(t.start_year, 7, 1), make_date(t.start_year + 1, 7, 1)) as span,
       coalesce(by_id.venue_id, by_name.venue_id) as venue_id
from ihl_team t
join ihl_venue_sources h on h.franchise_key = t.franchise_key and t.start_year between h.first_year and h.last_year
left join core.venue by_id on by_id.source_key = h.source_key and by_id.source_id = h.source_id
left join lateral (
  select min(v.venue_id) as venue_id from core.venue v join core.venue_name n using (venue_id)
  where core.fold_text(n.name) = core.fold_text(h.venue) and core.fold_text(v.city) = core.fold_text(h.city) and v.country_code = h.country
  having count(distinct v.venue_id) = 1
) by_name on true;
create unique index on ihl_venues (team_season_id) where span @> make_date(start_year, 11, 15);

update core.team_season t set home_venue_id = v.venue_id
from ihl_venues v
where t.team_season_id = v.team_season_id and t.home_venue_id is null and v.venue_id is not null
  and v.span @> make_date(v.start_year, 11, 15);

insert into core.franchise_venue (franchise_id, venue_id, valid_during, source_id)
select x.franchise_id, x.venue_id, p.span, (select source_id from ihl_sources where code = 'wikipedia')
from (select franchise_id, venue_id, range_agg(span) as spans
      from ihl_venues where venue_id is not null group by franchise_id, venue_id) x
cross join lateral unnest(x.spans -
  coalesce((select range_agg(v.valid_during) from core.franchise_venue v where v.franchise_id = x.franchise_id), '{}'::datemultirange)) p(span);

-- The season article is used when it prints an affiliate. Otherwise use a dated club history.
-- The two sources disagree about the 2000–01 Moose. Keep the season table's Detroit entry and flag the difference.
create temp table ihl_affiliation (franchise_key text, first_year int, last_year int, label text, nhl_name text, article_title text);
\copy ihl_affiliation from 'db/seed/hockey_ihl_affiliation.csv' with (format csv, header true)
create temp table ihl_aff_article as
select t.team_season_id, t.start_year, t.full_name, t.league_code, p.pos::smallint as pos,
       btrim(p.label) as label, nullif(btrim(l.name), '') as nhl_name
from ihl_team t
join legacy_wikipedia_hockey_minor.team_season w on w.league = t.league_code and w.season = t.start_year
  and core.fold_text(w.team_name) = core.fold_text(t.full_name)
cross join lateral unnest(string_to_array(w.affiliation, '/')) with ordinality p(label, pos)
left join lateral unnest(string_to_array(w.affiliation_links, '/')) with ordinality l(name, pos) on l.pos = p.pos
where btrim(p.label) <> '';

create temp table ihl_aff_resolved as
with candidate as (
  select * from ihl_aff_article
  union all
  select t.team_season_id, t.start_year, t.full_name, t.league_code,
         row_number() over (partition by t.team_season_id order by a.label)::smallint,
         a.label, a.nhl_name
  from ihl_team t
  join ihl_affiliation a on a.franchise_key = t.franchise_key and t.start_year between a.first_year and a.last_year
  where not exists (select 1 from ihl_aff_article p where p.team_season_id = t.team_season_id)
)
select a.*, parent.franchise_id, parent.abbreviation
from candidate a
left join lateral (
  select min(i.franchise_id) as franchise_id, min(i.abbreviation) as abbreviation
  from core.franchise_identity i
  join core.franchise_league m on m.franchise_id = i.franchise_id and m.league_code = 'nhl'
    and m.valid_during @> make_date(a.start_year, 11, 15)
  where i.valid_during @> make_date(a.start_year, 11, 15)
    and (case when a.nhl_name is null then i.abbreviation = a.label
              else exists (select 1 from core.franchise_identity any_era where any_era.franchise_id = i.franchise_id
                           and core.fold_text(any_era.full_name) = core.fold_text(a.nhl_name)) end)
    and a.label <> 'independent'
  having count(distinct i.franchise_id) = 1
) parent on true;

insert into core.team_season_affiliation (team_season_id, position, label, parent_league_code, parent_franchise_id, source_id)
select team_season_id, pos, coalesce(abbreviation, label), case when franchise_id is not null then 'nhl' end,
       franchise_id, (select source_id from ihl_sources where code = 'wikipedia')
from ihl_aff_resolved
on conflict (team_season_id, position) do update
set label = excluded.label, parent_league_code = excluded.parent_league_code, parent_franchise_id = excluded.parent_franchise_id
where (core.team_season_affiliation.label, core.team_season_affiliation.parent_league_code, core.team_season_affiliation.parent_franchise_id)
      is distinct from (excluded.label, excluded.parent_league_code, excluded.parent_franchise_id);

delete from meta.data_issue where source_id = (select source_id from ihl_sources where code = 'wikipedia') and issue like 'IHL affiliation:%';
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select (select source_id from ihl_sources where code = 'wikipedia'), 'team_season', league_code || ':' || start_year || ':' || full_name,
       'IHL affiliation: ' || coalesce(nhl_name, label) || ' could not be tied to exactly one NHL franchise', 'Kept the published label'
from ihl_aff_resolved where franchise_id is null and label <> 'independent'
union all
select (select source_id from ihl_sources where code = 'wikipedia'), 'team_season', 'ihl:2000:Manitoba Moose',
       'IHL affiliation: the 2000–01 standings name Detroit, while the Moose club history calls the team independent', 'Kept the season article label'
where exists (select 1 from ihl_aff_article where league_code = 'ihl' and start_year = 2000 and full_name = 'Manitoba Moose' and label = 'DET');

select (select count(*) from ihl_venues where venue_id is not null and span @> make_date(start_year, 11, 15)) as venue_assignments,
       (select count(*) from ihl_venues where venue_id is null) as venues_unresolved,
       count(*) as affiliations, count(franchise_id) as nhl_links
from ihl_aff_resolved;
commit;
