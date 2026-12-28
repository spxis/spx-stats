-- The original Winnipeg Jets (WHA 1972-79, NHL 1979-96) belong to the franchise of today's Jets, not to the Coyotes.
--
-- On 24 September 2026 the NHL put the original Jets' records with the Winnipeg franchise, beside those of the Atlanta Thrashers. Its records API
-- (records.nhl.com, franchise 35) now starts that franchise in 1979-80, and the Coyotes' (franchise 28) in 1996-97.
--
-- Moves the names, seasons, league memberships, brands, venues and farm-club links of 1972-96 from the Coyotes' franchise to the Jets'. Games,
-- standings, rosters and playoff series hang on the team season, so they follow it. Every row keeps its id. Today's Jets also get their own logo.
-- db/build/145 and db/seed/hockey_club.csv give the same answer, so a rerun of the build keeps it. Rerunnable: a second run changes nothing.
-- Apply with scripts/mac/ds1-apply.sh, then select api.refresh().
begin;

create temp table jets as
select (select entity_id::integer from core.external_id where entity_kind = 'franchise' and external_key = 'team:2' and source_id = s.source_id) as jets,
       (select entity_id::integer from core.external_id where entity_kind = 'franchise' and external_key = 'team:21' and source_id = s.source_id) as coyotes
from meta.source s where s.code = 'spx_database';

update core.team_season ts set franchise_id = j.jets
from jets j, core.season s
where ts.franchise_id = j.coyotes and s.season_id = ts.season_id and s.league_code in ('wha', 'nhl') and s.start_year < 1996;

update core.franchise_identity i set franchise_id = j.jets
from jets j where i.franchise_id = j.coyotes and i.valid_during << daterange(date '1996-07-01', null);

update ingest.row_id_map m set natural_key = j.jets || '/' || split_part(m.natural_key, '/', 2)
from jets j
where m.tbl = 'core.franchise_identity' and m.natural_key in (j.coyotes || '/1972-07-01', j.coyotes || '/1979-07-01')
  and not exists (select 1 from ingest.row_id_map x where x.tbl = m.tbl and x.natural_key = j.jets || '/' || split_part(m.natural_key, '/', 2));

-- League memberships: the WHA years move, and the NHL years are cut at 1996.
update core.franchise_league l set valid_during = daterange(date '1996-07-01', upper(l.valid_during))
from jets j where l.franchise_id = j.coyotes and l.league_code = 'nhl' and lower(l.valid_during) < date '1996-07-01';
update core.franchise_league l set franchise_id = j.jets
from jets j where l.franchise_id = j.coyotes and l.league_code = 'wha';
update core.franchise_league l set valid_during = daterange(date '1979-07-01', upper(l.valid_during))
from jets j where l.franchise_id = j.jets and l.league_code = 'nhl' and lower(l.valid_during) > date '1979-07-01';

-- Brands: a club's first name is open at the start (db/build/175_team_logo_extra.sql), and the first names are now others.
update core.franchise_brand b set valid_during = daterange(date '1999-07-01', upper(b.valid_during))
from jets j where b.franchise_id = j.jets and lower_inf(b.valid_during) and b.valid_during @> date '1999-07-01';
update core.franchise_brand b set franchise_id = j.jets
from jets j where b.franchise_id = j.coyotes and b.valid_during << daterange(date '1996-07-01', null);
update core.franchise_brand b set valid_during = daterange(null, upper(b.valid_during))
from jets j where b.franchise_id = j.coyotes and b.logo_url like '/team-logos/sl/%' and lower(b.valid_during) = date '1996-07-01';

-- Today's club wore the logo of the first one: Wikidata has an item for each and both are called Winnipeg Jets (db/build/175_team_brand.sql now
-- takes the item of the years).
update core.franchise_brand b set logo_url = l.thumb_url, logo_licence = l.licence, logo_page = l.page_url, source_key = l.qid
from jets j, legacy_team_brand.wikipedia_logo l
where b.franchise_id = j.jets and b.source_key = 'Q576406' and lower(b.valid_during) = date '2011-07-01' and l.qid = 'Q472741';

update core.franchise_venue v set franchise_id = j.jets
from jets j where v.franchise_id = j.coyotes and upper(v.valid_during) <= date '1996-07-01';
update core.franchise_home_venue v set franchise_id = j.jets
from jets j where v.franchise_id = j.coyotes and upper(v.valid_during) <= date '1996-07-01';

update core.team_season_affiliation a set parent_franchise_id = j.jets
from jets j, core.team_season ts, core.season s
where a.parent_franchise_id = j.coyotes and ts.team_season_id = a.team_season_id and s.season_id = ts.season_id and s.start_year < 1996;

update core.external_id e set entity_id = j.jets
from jets j, meta.source s
where e.entity_kind = 'franchise' and e.entity_id = j.coyotes and e.external_key = 'team:WIN' and s.source_id = e.source_id and s.code = 'nhl_api';

drop table jets;
commit;
