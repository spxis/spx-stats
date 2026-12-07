-- SJHL entrants in the English Wikipedia Memorial, Centennial and Royal Bank Cup editions.
-- Run after 250 and any other Centennial Cup builds. Keep their tournament team-season IDs.
begin;

create temp table sjhl_source as select source_id from meta.source where code = 'wikipedia';
create temp table sjhl_national (edition int, competition text, club text, result text, article text, revision_id bigint,
                                primary key (edition, competition, club));
\copy sjhl_national from 'db/seed/hockey_sjhl_national.csv' with (format csv, header true)

insert into ref.league (league_code, sport_code, country_code, notes) values
  ('memorial', 'hockey', 'CA', 'Canadian national junior hockey championship'),
  ('centennial', 'hockey', 'CA', 'Canadian national Junior A hockey championship')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('memorial', daterange(null, null), 'Memorial Cup', 'Memorial Cup'),
  ('centennial', daterange(date '1970-07-01', date '1995-07-01'), 'Manitoba Centennial Trophy', 'Centennial Cup'),
  ('centennial', daterange(date '1995-07-01', date '2018-07-01'), 'Royal Bank Cup', 'RBC Cup'),
  ('centennial', daterange(date '2018-07-01', date '2019-07-01'), 'National Junior A Championship', 'National Junior A'),
  ('centennial', daterange(date '2019-07-01', null), 'Centennial Cup', 'Centennial Cup')
on conflict do nothing;

insert into core.season (league_code, start_year, end_year, label, source_id)
select distinct competition, edition - 1, edition, edition::text, (select source_id from sjhl_source)
from sjhl_national
on conflict (league_code, start_year) do nothing;

create temp table sjhl_entrants as
select n.*, c.season_id, t.franchise_id, t.franchise_identity_id
from sjhl_national n join core.season c on (c.league_code, c.start_year) = (n.competition, n.edition - 1)
join core.season s on s.league_code = 'sjhl' and s.start_year = n.edition - 1
join core.team_season t on t.season_id = s.season_id
join core.franchise_identity i on i.franchise_identity_id = t.franchise_identity_id and i.full_name = n.club;
create unique index on sjhl_entrants (season_id, franchise_id);
do $$
begin
  if (select count(*) from sjhl_entrants) <> (select count(*) from sjhl_national) then
    raise exception 'An SJHL national entrant has no league franchise';
  end if;
end $$;

-- Earlier tournament builds may have created an event-only club for an SJHL finalist.
-- Move that team season to the resolved franchise in place, preserving bracket links.
with old_entry as (
  select e.season_id, e.franchise_id, e.franchise_identity_id, min(t.team_season_id) as team_season_id
  from sjhl_entrants e join core.team_season t using (season_id)
  join core.franchise f on f.franchise_id = t.franchise_id and f.source_key like ('wp' || e.competition || ':%')
  join core.franchise_identity i on i.franchise_identity_id = t.franchise_identity_id
  where (core.fold_text(i.full_name) = core.fold_text(e.club)
         or (e.club = 'North Battleford North Stars' and i.full_name = 'Battlefords North Stars'))
    and not exists (select from core.team_season placed where (placed.season_id, placed.franchise_id) = (e.season_id, e.franchise_id))
  group by e.season_id, e.franchise_id, e.franchise_identity_id
  having count(*) = 1
)
update core.team_season t set franchise_id = o.franchise_id, franchise_identity_id = o.franchise_identity_id
from old_entry o where t.team_season_id = o.team_season_id;

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select franchise_id, season_id, franchise_identity_id, (select source_id from sjhl_source)
from sjhl_entrants on conflict (franchise_id, season_id) do nothing;

insert into core.team_season_affiliation (team_season_id, position, label, parent_league_code, source_id)
select t.team_season_id, 1, case when e.result = 'regional playdown' then 'SJHL (regional playdown)' else 'SJHL' end,
       'sjhl', (select source_id from sjhl_source)
from sjhl_entrants e join core.team_season t using (season_id, franchise_id)
on conflict (team_season_id, position) do nothing;

insert into core.award (league_code, code, name, kind, first_season, source_id)
select 'centennial', 'centennial_cup', 'Centennial Cup', 'championship', 1970, (select source_id from sjhl_source)
where not exists (select 1 from core.award where league_code = 'centennial' and kind = 'championship')
on conflict (code) do nothing;

insert into core.award_name (award_id, seasons, name, source_id)
select c.award_id, e.seasons, e.name, (select source_id from sjhl_source)
from (select award_id from core.award where league_code = 'centennial' and kind = 'championship' order by award_id limit 1) c
cross join (values (int4range(1970, 1995), 'Manitoba Centennial Trophy'), (int4range(1995, 2018), 'Royal Bank Cup'),
                   (int4range(2018, 2019), 'National Junior A Championship'), (int4range(2019, null), 'Centennial Cup')) e(seasons, name)
on conflict do nothing;

update core.award_winner w set team_season_id = t.team_season_id
from sjhl_entrants e join core.team_season t using (season_id, franchise_id)
join core.award a on a.league_code = e.competition and a.kind = 'championship'
where e.result = 'champion' and w.award_id = a.award_id and w.season_id = e.season_id
  and w.source_id = (select source_id from sjhl_source) and w.team_season_id is null
  and core.fold_text(w.winner_name) = core.fold_text(e.club);

insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select a.award_id, e.season_id, t.team_season_id, e.club, (select source_id from sjhl_source),
       'wpsjhl:national-champion:' || e.edition
from sjhl_entrants e join core.team_season t using (season_id, franchise_id)
join lateral (select award_id from core.award where league_code = e.competition and kind = 'championship' order by award_id limit 1) a on true
where e.result = 'champion'
  and not exists (select from core.award_winner w where w.award_id = a.award_id and w.season_id = e.season_id
    and (w.team_season_id = t.team_season_id or core.fold_text(w.winner_name) = core.fold_text(e.club)))
on conflict (award_id, season_id, winner_name, source_id) do nothing;

select competition, count(distinct edition) as editions, count(*) as entries,
       count(*) filter (where result = 'champion') as champions,
       count(*) filter (where result = 'regional playdown') as regional_playdowns
from sjhl_entrants group by competition order by competition;
commit;
