-- Verified Ontario junior entrants in the shared national Junior A competition.
begin;
create temp table oj_national_source as select source_id from meta.source where code = 'wikipedia';
insert into ref.league (league_code, sport_code, country_code, notes)
values ('centennial', 'hockey', 'CA', 'Canadian national Junior A championship')
on conflict do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name)
select 'centennial', daterange(null, null), 'Centennial Cup', 'Centennial Cup'
where not exists (select 1 from ref.league_name where league_code = 'centennial');

create temp table oj_national_seed (year int, club text, role text, source_key text);
\copy oj_national_seed from 'db/seed/hockey_ojhl_national.csv' with (format csv, header true)
create unique index on oj_national_seed (year, club);

insert into core.season (league_code, start_year, end_year, label, source_id)
select distinct 'centennial', year - 1, year, year::text, (select source_id from oj_national_source)
from oj_national_seed
on conflict (league_code, start_year) do nothing;

create temp table oj_national as
select n.*, cup.season_id, t.franchise_id, t.franchise_identity_id, i.full_name
from oj_national_seed n
join core.season s on s.league_code = 'ojhl' and s.start_year = n.year - 1
join core.team_season t on t.season_id = s.season_id
join core.franchise_identity i using (franchise_identity_id)
join core.season cup on cup.league_code = 'centennial' and cup.start_year = n.year - 1
where i.full_name = n.club;
create unique index on oj_national (year, club);
do $$
begin
  if (select count(*) from oj_national) <> (select count(*) from oj_national_seed) then
    raise exception 'An Ontario national entrant is missing its league team season';
  end if;
end $$;

-- An earlier tournament load may have created a national-only franchise for
-- a finalist. Move the existing competition team row, preserving its ID.
create temp table oj_national_relinks as
select n.season_id, n.franchise_id, n.franchise_identity_id, old.team_season_id
from oj_national n
join core.team_season old on old.season_id = n.season_id and old.franchise_id <> n.franchise_id
join core.franchise_identity i on i.franchise_identity_id = old.franchise_identity_id
join core.franchise f on f.franchise_id = old.franchise_id
where core.fold_text(i.full_name) = core.fold_text(n.club)
  and f.source_id = (select source_id from oj_national_source)
  and not exists (select 1 from core.team_season t join core.season s using (season_id)
                  where t.franchise_id = old.franchise_id and s.league_code <> 'centennial');
create unique index on oj_national_relinks (season_id, franchise_id);

update core.team_season t set franchise_id = n.franchise_id, franchise_identity_id = n.franchise_identity_id
from oj_national_relinks n
where t.team_season_id = n.team_season_id
  and not exists (select 1 from core.team_season x where x.season_id = n.season_id and x.franchise_id = n.franchise_id);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select franchise_id, season_id, franchise_identity_id, (select source_id from oj_national_source)
from oj_national
on conflict (franchise_id, season_id) do nothing;

insert into core.team_season_affiliation (team_season_id, position, label, parent_league_code, source_id)
select t.team_season_id, 1, 'OJHL', 'ojhl', (select source_id from oj_national_source)
from oj_national n join core.team_season t using (season_id, franchise_id)
on conflict (team_season_id, position) do nothing;

insert into core.award (league_code, code, name, kind, first_season, source_id)
values ('centennial', 'centennial_cup', 'Centennial Cup', 'championship', 1970,
        (select source_id from oj_national_source))
on conflict (code) do nothing;

update core.award_winner w set team_season_id = t.team_season_id
from oj_national n
join core.team_season t using (season_id, franchise_id)
join core.award a on a.code = 'centennial_cup'
where n.role like '%champion' and (w.award_id, w.season_id) = (a.award_id, n.season_id)
  and core.fold_text(w.winner_name) = core.fold_text(n.club)
  and w.team_season_id is distinct from t.team_season_id;

insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select a.award_id, n.season_id, t.team_season_id, n.full_name, (select source_id from oj_national_source), n.source_key
from oj_national n join core.team_season t using (season_id, franchise_id)
join core.award a on a.code = 'centennial_cup'
where n.role like '%champion'
  and not exists (select 1 from core.award_winner w where w.award_id = a.award_id and w.season_id = n.season_id
                  and (w.team_season_id = t.team_season_id or core.fold_text(w.winner_name) = core.fold_text(n.club)))
on conflict (award_id, season_id, winner_name, source_id) do nothing;

select count(*) as appearances, count(*) filter (where role like '%champion') as national_champions from oj_national;
commit;
