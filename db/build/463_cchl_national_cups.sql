-- Published CCHL entries in the national junior playdowns and tournament fields.
-- Use the existing competition seasons and the club's CCHL franchise.
begin;

create temp table cchl_cup_source as select source_id from meta.source where code = 'wikipedia';
insert into ref.league (league_code, sport_code, country_code, notes) values
  ('memorial', 'hockey', 'CA', 'National junior hockey championship: Memorial Cup'),
  ('centennial', 'hockey', 'CA', 'Canadian Junior A national championship')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name) values
  ('memorial', daterange(null, null), 'Memorial Cup', 'Memorial Cup'),
  ('centennial', daterange(null, '1995-07-01'), 'Manitoba Centennial Cup', 'Centennial Cup'),
  ('centennial', daterange('1995-07-01', '2018-07-01'), 'Royal Bank Cup', 'Royal Bank Cup'),
  ('centennial', daterange('2018-07-01', '2019-07-01'), 'National Junior A Championship', 'National Junior A'),
  ('centennial', daterange('2019-07-01', null), 'Centennial Cup', 'Centennial Cup')
on conflict do nothing;

insert into core.season (league_code, start_year, end_year, label, source_id)
select replace(w.league, '_cchl', ''), season, season + 1, (season + 1)::text, (select source_id from cchl_cup_source)
from legacy_wikipedia_hockey_minor.season w where w.league in ('centennial_cchl', 'memorial_cchl')
on conflict (league_code, start_year) do nothing;

create temp table cchl_cup_entries as
select s.season_id, w.season as start_year, s.league_code, t.franchise_id, t.franchise_identity_id,
       w.team_name, w.link_title, w.affiliation as result
from legacy_wikipedia_hockey_minor.team_season w
join core.season s on (s.league_code, s.start_year) = (replace(w.league, '_cchl', ''), w.season)
join core.season local on (local.league_code, local.start_year) = ('cchl', w.season)
join core.team_season t on t.season_id = local.season_id
join core.franchise_identity i on i.franchise_identity_id = t.franchise_identity_id and i.full_name = w.team_name
where w.league in ('centennial_cchl', 'memorial_cchl');
create unique index on cchl_cup_entries (season_id, franchise_id);

do $$
begin
  if (select count(*) from cchl_cup_entries) <> (
    select count(*) from legacy_wikipedia_hockey_minor.team_season where league in ('centennial_cchl', 'memorial_cchl')
  ) then
    raise exception 'A national CCHL entry has no league club';
  end if;
end $$;

-- An earlier competition build may have made a Cup-only franchise for the
-- printed club. Update its team season in place to retain series and title links.
create temp table cchl_cup_aliases as
select e.season_id, e.franchise_id, e.franchise_identity_id, t.team_season_id
from cchl_cup_entries e
join core.team_season t on t.season_id = e.season_id and t.franchise_id <> e.franchise_id
join core.franchise f on f.franchise_id = t.franchise_id
left join core.franchise_identity i on i.franchise_identity_id = t.franchise_identity_id
where t.source_id = (select source_id from cchl_cup_source)
  and f.source_id = t.source_id
  and f.source_key ~ '^(wpmemorial|wpcentennial|centennial):club:'
  and (
    f.source_key in (
      'wpmemorial:club:' || lower(e.team_name),
      'wpmemorial:club:' || lower(e.link_title),
      'wpcentennial:club:' || lower(e.team_name),
      'centennial:club:' || lower(e.team_name)
    )
    or regexp_replace(lower(i.full_name), '[^a-z0-9]', '', 'g') =
       regexp_replace(lower(e.team_name), '[^a-z0-9]', '', 'g')
    or (e.league_code = 'centennial' and e.start_year = 1975
        and f.source_key in ('wpcentennial:club:clarence castors', 'centennial:club:clarence castors'))
  );
create unique index on cchl_cup_aliases (season_id, franchise_id);

update core.team_season t
set franchise_id = x.franchise_id, franchise_identity_id = x.franchise_identity_id
from cchl_cup_aliases x
where t.team_season_id = x.team_season_id;

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select franchise_id, season_id, franchise_identity_id, (select source_id from cchl_cup_source)
from cchl_cup_entries
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is null;

insert into core.team_season_affiliation (team_season_id, position, label, parent_league_code, source_id)
select t.team_season_id, free.position, 'CCHL', 'cchl', (select source_id from cchl_cup_source)
from cchl_cup_entries e join core.team_season t using (season_id, franchise_id)
cross join lateral (
  select min(position) as position from generate_series(1, 4) p(position)
  where not exists (select from core.team_season_affiliation a where a.team_season_id = t.team_season_id and a.position = p.position)
) free
where free.position is not null
  and not exists (select from core.team_season_affiliation a where a.team_season_id = t.team_season_id and a.parent_league_code = 'cchl')
on conflict (team_season_id, position) do nothing;

insert into core.award (league_code, code, name, kind, description, first_season, source_id)
values ('centennial', 'centennial_cup', 'Centennial Cup', 'championship', 'Canadian Junior A national champion',
        1970, (select source_id from cchl_cup_source))
on conflict (code) do nothing;

create temp table cchl_cup_titles as
select e.season_id, t.team_season_id, e.team_name, e.start_year
from cchl_cup_entries e join core.team_season t using (season_id, franchise_id)
where e.league_code = 'centennial' and e.result = 'Champion';

-- Reuse a national title inserted by another league's national-final build.
update core.award_winner w set team_season_id = t.team_season_id
from cchl_cup_titles t join core.award a on a.league_code = 'centennial' and a.kind = 'championship'
where w.award_id = a.award_id and w.season_id = t.season_id
  and w.team_season_id is null and core.fold_text(w.winner_name) = core.fold_text(t.team_name);

insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select a.award_id, t.season_id, t.team_season_id, t.team_name, (select source_id from cchl_cup_source),
       'wpcchl:centennial:' || t.start_year
from cchl_cup_titles t join core.award a on a.code = 'centennial_cup'
where not exists (
  select from core.award_winner w join core.award aw using (award_id)
  where w.season_id = t.season_id and aw.league_code = 'centennial' and aw.kind = 'championship'
);

select league_code, count(*) as appearances,
       count(*) filter (where result = 'Champion') as champions
from cchl_cup_entries group by league_code order by league_code;
commit;
