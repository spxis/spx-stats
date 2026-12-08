-- MHL entrants and winners in the national Junior A championship.
-- The tournament uses the same seasons and award as the other Junior A leagues.
begin;

create temp table mhl_cup_source as select source_id from meta.source where code = 'wikipedia';
insert into ref.league (league_code, sport_code, country_code, notes)
values ('centennial', 'hockey', 'CA', 'National Junior A hockey championship')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('centennial', daterange(date '1970-07-01', date '1995-07-01'), 'Manitoba Centennial Cup', 'Centennial Cup'),
  ('centennial', daterange(date '1995-07-01', date '2018-07-01'), 'Royal Bank Cup', 'Royal Bank Cup'),
  ('centennial', daterange(date '2018-07-01', date '2019-07-01'), 'National Junior A Championship', 'National Junior A'),
  ('centennial', daterange(date '2019-07-01', null), 'Centennial Cup', 'Centennial Cup')
on conflict do nothing;

insert into core.season (league_code, start_year, end_year, label, source_id)
select 'centennial', w.season, w.season + 1, (w.season + 1)::text, (select source_id from mhl_cup_source)
from legacy_wikipedia_hockey_minor.season w where w.league = 'centennial_mhl'
on conflict (league_code, start_year) do nothing;

create temp table mhl_cup_seed (club text, first_year int, last_year int, franchise text, country text,
                                location text, nickname text, article text, aliases text);
\copy mhl_cup_seed from 'db/seed/hockey_mhl_club.csv' with (format csv, header true)
create temp table mhl_cup_items (franchise_key text, qid text primary key, article_title text, revision_id bigint);
\copy mhl_cup_items from 'db/seed/hockey_mhl_club_ids.csv' with (format csv, header true)

create temp table mhl_cup_teams as
select w.season, w.team_name, cup.season_id, t.franchise_id, t.franchise_identity_id
from legacy_wikipedia_hockey_minor.team_season w
join core.season cup on cup.league_code = 'centennial' and cup.start_year = w.season
join core.season league on league.league_code = 'mhl' and league.start_year = w.season
join core.team_season t on t.season_id = league.season_id
join core.franchise f on f.franchise_id = t.franchise_id
join mhl_cup_seed c on c.club = w.team_name and w.season between c.first_year and c.last_year
where w.league = 'centennial_mhl' and
      ((f.source_id = (select source_id from mhl_cup_source) and f.source_key = c.franchise)
       or exists (select 1 from mhl_cup_items i join meta.source src on src.code = 'wikidata'
                  join core.external_id x on x.entity_kind = 'franchise' and x.source_id = src.source_id and x.external_key = i.qid
                  where i.franchise_key = c.franchise and x.entity_id = f.franchise_id));
create unique index on mhl_cup_teams (season, team_name);
do $$
begin
  if exists (select 1 from legacy_wikipedia_hockey_minor.team_season w
             where w.league = 'centennial_mhl'
               and not exists (select 1 from mhl_cup_teams t where (t.season, t.team_name) = (w.season, w.team_name))) then
    raise exception 'An MHL Centennial Cup entrant has no matching league franchise';
  end if;
end $$;

-- Keep the tournament team-season ID when an earlier load created a Cup-only franchise.
create temp table mhl_cup_previous as
select n.season_id, n.franchise_id, n.franchise_identity_id, old.team_season_id
from mhl_cup_teams n
join core.team_season old on old.season_id = n.season_id and old.franchise_id <> n.franchise_id
join core.franchise_identity i on i.franchise_identity_id = old.franchise_identity_id
join core.franchise f on f.franchise_id = old.franchise_id
where old.source_id = (select source_id from mhl_cup_source)
  and f.source_id = (select source_id from mhl_cup_source)
  and core.fold_text(i.full_name) = core.fold_text(n.team_name)
  and not exists (select 1 from core.franchise_league h where h.franchise_id = old.franchise_id)
  and not exists (select 1 from core.team_season canonical
                  where (canonical.season_id, canonical.franchise_id) = (n.season_id, n.franchise_id));
create unique index on mhl_cup_previous (season_id, franchise_id);
update core.team_season t
set franchise_id = p.franchise_id, franchise_identity_id = p.franchise_identity_id
from mhl_cup_previous p
where t.team_season_id = p.team_season_id;

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select franchise_id, season_id, franchise_identity_id, (select source_id from mhl_cup_source)
from mhl_cup_teams
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

insert into core.team_season_affiliation (team_season_id, position, label, parent_league_code, source_id)
select t.team_season_id, 1, 'MHL', 'mhl', (select source_id from mhl_cup_source)
from mhl_cup_teams c join core.team_season t using (season_id, franchise_id)
on conflict (team_season_id, position) do nothing;

insert into core.award (league_code, code, name, kind, first_season, source_id)
values ('centennial', 'centennial_cup', 'Centennial Cup', 'championship', 1970, (select source_id from mhl_cup_source))
on conflict (code) do nothing;
insert into core.award_name (award_id, seasons, name, source_id)
select a.award_id, v.seasons, v.name, (select source_id from mhl_cup_source)
from core.award a cross join (values
  (int4range(1970, 1995), 'Manitoba Centennial Cup'),
  (int4range(1995, 2018), 'Royal Bank Cup'),
  (int4range(2018, 2019), 'National Junior A Championship')
) v(seasons, name)
where a.code = 'centennial_cup'
on conflict do nothing;

insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select a.award_id, c.season_id, t.team_season_id, c.team_name,
       (select source_id from mhl_cup_source), 'wpcentennial:champion:' || c.season
from legacy_wikipedia_hockey_minor.season w
join mhl_cup_teams c on (c.season, c.team_name) = (w.season, w.champion)
join core.team_season t using (season_id, franchise_id)
join core.award a on a.code = 'centennial_cup'
where w.league = 'centennial_mhl'
  and not exists (select 1 from core.award_winner aw
                  where aw.award_id = a.award_id and aw.team_season_id = t.team_season_id
                    and aw.source_id = (select source_id from mhl_cup_source))
on conflict (award_id, season_id, winner_name, source_id) do update set team_season_id = excluded.team_season_id
where core.award_winner.team_season_id is distinct from excluded.team_season_id;

select count(*) as appearances, count(distinct season_id) as editions from mhl_cup_teams;
commit;
