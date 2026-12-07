-- National junior championship. Its finals, playdowns and round-robin results have their own seasons.
-- Ontario, WHL, QMJHL, BCHL and SJHL entrants reuse their league franchise and identity. Run after their club builds.
begin;

create temp table memorial_source as select source_id from meta.source where code = 'wikipedia';
insert into ref.league (league_code, sport_code, country_code, notes)
values ('memorial', 'hockey', 'CA', 'National junior hockey championship: Memorial Cup')
on conflict (league_code) do nothing;
insert into ref.league_name (league_code, valid_during, name, short_name)
values ('memorial', daterange(null, null), 'Memorial Cup', 'Memorial Cup')
on conflict do nothing;
insert into core.season (league_code, start_year, end_year, label, source_id)
select 'memorial', season, season + 1, (season + 1)::text, (select source_id from memorial_source)
from legacy_wikipedia_hockey_minor.season where league = 'memorial'
on conflict (league_code, start_year) do nothing;

create temp table memorial_seed (club text, league text, first_year int, last_year int, franchise text,
                                 country text, display text, note text, location text, nickname text);
\copy memorial_seed from 'db/seed/hockey_ohl_club.csv' with (format csv, header true)
create temp table memorial_whl_seed (like memorial_seed);
\copy memorial_whl_seed from 'db/seed/hockey_whl_club.csv' with (format csv, header true)
create temp table memorial_qmjhl_seed (like memorial_seed);
\copy memorial_qmjhl_seed from 'db/seed/hockey_qmjhl_club.csv' with (format csv, header true)

create temp table memorial_bchl_seed (franchise text, first_year int, last_year int, display text,
                                      location text, nickname text, country text, article_title text);
\copy memorial_bchl_seed from 'db/seed/hockey_bchl_club.csv' with (format csv, header true)

create temp table memorial_clubs as
select w.season, w.team_name, s.season_id,
       coalesce(sjhl.franchise, east.franchise, west.franchise, bchl.franchise, old.franchise_key) as franchise_key, old.franchise_key as original_key,
       coalesce(sjhl.country, east.country, west.country, bchl.country, case when w.team_name ~ '^(Everett|Lewiston|Portland|Seattle|Spokane) ' then 'US' else 'CA' end) as country,
       coalesce(sjhl.display, m.display, east.display, west.display, bchl.display, w.team_name) as full_name,
       coalesce(sjhl.location, m.location, east.location, west.location, bchl.location) as location, coalesce(sjhl.nickname, m.nickname, east.nickname, west.nickname, bchl.nickname) as nickname
from legacy_wikipedia_hockey_minor.team_season w
join core.season s on s.league_code = w.league and s.start_year = w.season
left join memorial_seed m on w.affiliation = 'ohl' and w.team_name = m.club and w.season between m.first_year and m.last_year
left join memorial_qmjhl_seed east on w.affiliation = 'qmjhl' and w.affiliation_links = east.club
  and w.season between east.first_year and east.last_year
left join lateral (
  select b.franchise, b.country, b.display, b.location, b.nickname
  from legacy_wikipedia_hockey_minor.team_season c
  join memorial_whl_seed b on b.club = c.team_name and c.season between b.first_year and b.last_year
  where c.league = 'whl' and c.season = w.season and w.affiliation = 'whl'
    and (c.team_name = w.team_name or c.link_title = w.affiliation_links)
) west on true
left join lateral (
  select b.* from memorial_bchl_seed b
  join core.franchise f on f.source_key = b.franchise and f.source_id = (select source_id from memorial_source)
  join core.franchise_identity i on i.franchise_id = f.franchise_id and i.valid_during @> make_date(w.season, 11, 15)
  where w.season between b.first_year and b.last_year
    and (w.affiliation = 'bchl' and b.display = w.team_name
         or w.season = 1967 and b.franchise = 'bchl:PENTICTON' and lower(w.link_title) = 'penticton vees (junior a)')
) bchl on true
left join lateral (
  select f.source_key as franchise, i.country_code as country, i.full_name as display, i.location, i.nickname
  from core.season js join core.team_season t using (season_id)
  join core.franchise f using (franchise_id) join core.franchise_identity i using (franchise_identity_id)
  where js.league_code = 'sjhl' and js.start_year = w.season and i.full_name = w.team_name
    and (w.season, w.team_name) in ((1968, 'Regina Pats'), (1969, 'Weyburn Red Wings'))
) sjhl on true
cross join lateral (
  select coalesce(m.franchise, case w.team_name when 'Cornwall Royals' then 'ohl:SARNIA'
                                             when 'Montreal Junior Canadiens' then 'ohl:MONTREAL' end,
                'wpmemorial:club:' || lower(replace(coalesce(w.link_title, w.team_name), '–', '-'))) as franchise_key
) old
where w.league = 'memorial';

do $$
begin
  if exists (
    select 1 from memorial_clubs c join legacy_wikipedia_hockey_minor.team_season t
      on t.league = 'memorial' and (t.season, t.team_name) = (c.season, c.team_name)
    where (t.affiliation = 'whl' and c.franchise_key = c.original_key)
       or (t.affiliation = 'qmjhl' and not exists (
         select 1 from memorial_qmjhl_seed q where q.club = t.affiliation_links and t.season between q.first_year and q.last_year))
  ) then
    raise exception 'A WHL or QMJHL Memorial Cup entrant has no league franchise mapping';
  end if;
end $$;

insert into core.franchise (sport_code, source_id, source_key)
select distinct 'hockey', (select source_id from memorial_source), franchise_key
from memorial_clubs where franchise_key like 'wpmemorial:club:%'
on conflict (source_id, source_key) do nothing;

create temp table memorial_entered as
select c.*, f.franchise_id
from memorial_clubs c
join core.franchise f on f.source_key = c.franchise_key and f.source_id = (select source_id from memorial_source);
create unique index on memorial_entered (season_id, franchise_id);
create unique index on memorial_entered (season, team_name);

-- The Cup table supplies the names on the ice. Extend a franchise's identity only into dates it does not cover.
insert into core.franchise_identity (franchise_identity_id, franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
overriding system value
select ingest.identity_id_for(x.franchise_id, lower(p.era)), x.franchise_id, p.era,
       coalesce(x.location, ''), coalesce(x.nickname, ''), x.full_name, x.country, (select source_id from memorial_source)
from (select franchise_id, full_name, country, location, nickname,
             range_agg(daterange(make_date(season, 7, 1), make_date(season + 1, 7, 1))) as eras
      from memorial_entered group by franchise_id, full_name, country, location, nickname) x
cross join lateral unnest(x.eras -
  coalesce((select range_agg(i.valid_during) from core.franchise_identity i where i.franchise_id = x.franchise_id), '{}'::datemultirange)) p(era);

-- Keep the tournament team-season ID if an earlier load used a Cup-only franchise.
update core.team_season t
set franchise_id = c.franchise_id, franchise_identity_id = i.franchise_identity_id
from memorial_entered c
join core.franchise old on old.source_key = c.original_key and old.source_id = (select source_id from memorial_source)
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season, 11, 15)
where c.original_key <> c.franchise_key and t.season_id = c.season_id and t.franchise_id = old.franchise_id
  and t.source_id = (select source_id from memorial_source);

insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select c.franchise_id, c.season_id, i.franchise_identity_id, (select source_id from memorial_source)
from memorial_entered c
join core.franchise_identity i on i.franchise_id = c.franchise_id and i.valid_during @> make_date(c.season + 1, 5, 15)
on conflict (franchise_id, season_id) do update set franchise_identity_id = excluded.franchise_identity_id
where core.team_season.franchise_identity_id is distinct from excluded.franchise_identity_id;

create temp table memorial_teams as
select c.*, ts.team_season_id
from memorial_entered c join core.team_season ts using (season_id, franchise_id);

create temp table memorial_series as
select a.season_id, a.team_season_id as winner_ts, b.team_season_id as loser_ts, w.round_no,
       'Memorial Cup ' || w.round_name ||
         case when w.format = 'total goals' then format(' (total goals %s–%s)', w.winner_goals, w.loser_goals) else '' end as label,
       w.winner_wins, w.loser_wins,
       'wpmemorial:series:' || w.season || ':' || w.round_name || ':' ||
         least(a.original_key, b.original_key) || ':' || greatest(a.original_key, b.original_key) as source_key
from legacy_wikipedia_hockey_minor.series w
join memorial_teams a on a.season = w.season and a.team_name = w.winner
join memorial_teams b on b.season = w.season and b.team_name = w.loser
where w.league = 'memorial';
create unique index on memorial_series (source_key);
delete from core.series r where r.source_id = (select source_id from memorial_source)
  and r.source_key like 'wpmemorial:series:%' and not exists (select 1 from memorial_series x where x.source_key = r.source_key);
insert into core.series (season_id, round_label, round_number, higher_seed_team_season_id, lower_seed_team_season_id,
                         winner_team_season_id, higher_seed_wins, lower_seed_wins, source_id, source_key)
select season_id, label, round_no, winner_ts, loser_ts,
       case when winner_wins <> loser_wins or winner_wins is null then winner_ts end, winner_wins, loser_wins,
       (select source_id from memorial_source), source_key
from memorial_series
on conflict (source_id, source_key) do update
set round_label = excluded.round_label, round_number = excluded.round_number,
    higher_seed_team_season_id = excluded.higher_seed_team_season_id, lower_seed_team_season_id = excluded.lower_seed_team_season_id,
    winner_team_season_id = excluded.winner_team_season_id, higher_seed_wins = excluded.higher_seed_wins, lower_seed_wins = excluded.lower_seed_wins
where (core.series.round_label, core.series.round_number, core.series.higher_seed_team_season_id, core.series.lower_seed_team_season_id,
       core.series.winner_team_season_id, core.series.higher_seed_wins, core.series.lower_seed_wins)
      is distinct from (excluded.round_label, excluded.round_number, excluded.higher_seed_team_season_id, excluded.lower_seed_team_season_id,
                        excluded.winner_team_season_id, excluded.higher_seed_wins, excluded.lower_seed_wins);

insert into core.award (league_code, code, name, kind, description, first_season, source_id)
values ('memorial', 'memorial_cup', 'Memorial Cup', 'championship', 'National major junior hockey championship', 1933, (select source_id from memorial_source))
on conflict (code) do nothing;
create temp table memorial_champions as
select a.award_id, t.season_id, t.team_season_id, t.full_name, 'wpmemorial:champion:' || t.season as source_key
from legacy_wikipedia_hockey_minor.season w
join memorial_teams t on t.season = w.season and t.team_name = w.champion
join core.award a on a.code = 'memorial_cup'
where w.league = 'memorial';
delete from core.award_winner w where w.source_id = (select source_id from memorial_source)
  and w.source_key like 'wpmemorial:champion:%'
  and not exists (select 1 from memorial_champions c where c.source_key = w.source_key);
update core.award_winner w set team_season_id = c.team_season_id, winner_name = c.full_name
from memorial_champions c
where w.source_id = (select source_id from memorial_source) and w.source_key = c.source_key
  and (w.team_season_id, w.winner_name) is distinct from (c.team_season_id, c.full_name);
insert into core.award_winner (award_id, season_id, team_season_id, winner_name, source_id, source_key)
select award_id, season_id, team_season_id, full_name, (select source_id from memorial_source), source_key
from memorial_champions c
where not exists (select 1 from core.award_winner w where w.source_id = (select source_id from memorial_source) and w.source_key = c.source_key);

insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select (select source_id from memorial_source), 'series', 'wpmemorial:results:' || w.season,
       'Memorial Cup: ' || w.row_text, 'See the dated tournament result and champions list in the source archive'
from legacy_wikipedia_hockey_minor.unparsed w
where w.league = 'memorial' and w.page = 'results'
  and not exists (select 1 from meta.data_issue d where d.source_id = (select source_id from memorial_source)
                  and d.entity_key = 'wpmemorial:results:' || w.season and d.issue = 'Memorial Cup: ' || w.row_text);

select (select count(*) from memorial_teams) as appearances,
       (select count(*) from memorial_series) as series,
       (select count(*) from memorial_champions) as champions;
commit;
