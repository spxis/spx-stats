-- what: team seasons with no conference where the league had conferences that year, or no division where other clubs of that season have one: step 178 (alignment) was not run after the load
-- baseline: 54
select t.team_season_id, s.league_code, s.start_year,
       (t.conference_id is null) as no_conference, (t.division_id is null) as no_division
from core.team_season t
join core.season s using (season_id)
where (t.conference_id is null
       and exists (select 1 from core.conference c where c.league_code = s.league_code and s.start_year between c.first_season and coalesce(c.last_season, 32767))
       and exists (select 1 from core.team_season o where o.season_id = t.season_id and o.conference_id is not null))
   or (t.division_id is null
       -- college football: only some conferences have divisions, so a team lacks a division only when others of its own conference have one
       and exists (select 1 from core.team_season o where o.season_id = t.season_id and o.division_id is not null
                   and (s.league_code <> 'ncaaf' or o.conference_id = t.conference_id))
       -- CCHL club histories sometimes name a division when the league table is absent.
       -- Require that assignment only for the clubs for which a division was published.
       and (s.league_code <> 'cchl' or exists (
         select from core.franchise_identity i join legacy_wikipedia_hockey_minor.standing w on w.team = i.full_name
         where i.franchise_identity_id = t.franchise_identity_id and w.league = 'cchl' and w.season = s.start_year
           and w.division <> 'Overall')))
