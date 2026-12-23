-- One record per person: merge the records that are the same human, and keep a redirect from each old id to the kept one.
-- Several sources each made their own core.person (Wikidata 177, the NHL API 180, Lahman 181, staff 184), so "Alexander Ovechkin" (Wikidata)
-- and "Alex Ovechkin" (NHL API) were listed twice. Run after 184 and before 186; rerunnable (a second run finds nothing to merge).
--
-- Two records are the same person only when ALL of these hold:
--  * the names fit: same family name (accents and punctuation ignored), a first name that is the same, a longer form of the other
--    (Alex, Alexander) or a known short form (Bob, Robert), no different middle initials, and the same Jr/Sr/II suffix unless the
--    birth dates are the same;
--  * nothing contradicts: no two different birth dates (one exception below), no different shooting or batting hand, no two different
--    ids from the SAME source (two Lahman ids are two people, whatever their names), and a league in common;
--  * and there is evidence beyond the name, one of
--      - the same birth date;
--      - a club and season in common (a roster entry, statistics, an award, or being the head coach or captain, for the same team season);
--      - Wikidata (the person's own item, or the item a Wikipedia article title points to) lists a team he played for, the other record
--        has him with that franchise, and the seasons fit his life (at least 15 years after his birth, not after his death);
--      - a Wikidata hockey player and an NHL API player with the very same name once accents are ignored, each the only one of its
--        source with that name (the rule 180 uses, with accents folded);
--      - a birth date typo: the two birth dates differ in exactly one digit (1942-01-25 and 1942-02-25), the names are the same once
--        spaced initials are joined ("L. C. Greenwood" and "L.C. Greenwood"; no nicknames, no dropped middle name), a league is in
--        common and the careers touch (each starts within a season of the other's end: one human split by source era, as the NFL's
--        1972 and 1973 records are). A different league (Chuck Dressen in MLB and the NFL) or careers apart (C.J. Wilson the
--        pitcher and C.J. Wilson the football player) is NOT a typo: two humans. The two dates are the only contradiction this lifts.
-- A record in more than one such pair is left alone. Pairs that fit the names and contradict nothing but have no evidence are NOT
-- merged: they are logged in meta.data_issue ('possible-duplicate:...') for a person to decide.
--
-- Which record is kept: an SPX record where one exists, else the Wikidata record (the build keeps rewriting those from Wikidata), else
-- the one with more data. The kept record fills its empty fields from the other. Where the two birth dates were a typo, the kept
-- record takes the date more independent sources agree on (the vote is described where it is counted below); on a tie the date of the
-- record keyed by Wikidata, else its own; the merge log names both dates, their sources and the reason. Everything that pointed at the old record is moved:
-- every table with a foreign key to core.person (found in pg_constraint at run time), id arrays such as core.game_event.person_ids, external ids.
-- Where the old record's row would clash with one the kept record has on a unique key, the kept record's row stays. Each merge is logged in meta.data_issue
-- ('merge:...') and the old id goes to core.person_redirect (migration 061).
begin;

-- 1. Candidates --------------------------------------------------------------------------------------------------------------
create temp table nick (a text, b text) on commit drop;
insert into nick values
 ('mike','michael'),('bob','robert'),('bobby','robert'),('rob','robert'),('robbie','robert'),('bill','william'),('billy','william'),('will','william'),
 ('willie','william'),('jim','james'),('jimmy','james'),('jamie','james'),('tom','thomas'),('tommy','thomas'),('joe','joseph'),('joey','joseph'),
 ('dave','david'),('dan','daniel'),('danny','daniel'),('chris','christopher'),('tony','anthony'),('steve','steven'),('steve','stephen'),
 ('matt','matthew'),('nick','nicholas'),('nicky','nicholas'),('jon','jonathan'),('jonny','jonathan'),('ben','benjamin'),('andy','andrew'),
 ('drew','andrew'),('ed','edward'),('eddie','edward'),('ted','edward'),('ted','theodore'),('rich','richard'),('rick','richard'),('ricky','richard'),
 ('dick','richard'),('pete','peter'),('ken','kenneth'),('kenny','kenneth'),('fred','frederick'),('freddie','frederick'),('greg','gregory'),
 ('jeff','jeffrey'),('geoff','geoffrey'),('jerry','gerald'),('jerry','jerome'),('larry','lawrence'),('len','leonard'),('lenny','leonard'),
 ('phil','philip'),('phil','phillip'),('ron','ronald'),('ronnie','ronald'),('sam','samuel'),('sandy','alexander'),('al','albert'),('al','alan'),
 ('alex','alexander'),('alec','alexander'),('tim','timothy'),('walt','walter'),('wally','walter'),('zach','zachary'),('zack','zachary'),
 ('josh','joshua'),('jake','jacob'),('jack','john'),('johnny','john'),('hank','henry'),('harry','henry'),('charlie','charles'),('chuck','charles'),
 ('don','donald'),('donnie','donald'),('doug','douglas'),('gene','eugene'),('gord','gordon'),('gordie','gordon'),('herb','herbert'),
 ('lou','louis'),('louie','louis'),('mitch','mitchell'),('nate','nathan'),('nate','nathaniel'),('pat','patrick'),('ray','raymond'),
 ('reg','reginald'),('rod','roderick'),('russ','russell'),('stan','stanley'),('vic','victor'),('vince','vincent'),('vinny','vincent'),
 ('wes','wesley'),('cam','cameron'),('curt','curtis'),('dom','dominic'),('fran','francis'),('frank','francis'),('frankie','francis'),
 ('ty','tyler'),('mikael','michael'),('aleksander','alexander'),('aleksandr','alexander'),('alexandre','alexander'),('alexandr','alexander'),
 ('sasha','alexander'),('sergei','sergey'),('evgeni','evgeny'),('evgeni','yevgeni'),('yevgeny','evgeny'),('yevgeni','evgeny'),
 ('nikolai','nikolay'),('dmitri','dmitry'),('steven','stephen'),('geoff','jeff'),('anthony','antony'),('theo','theoren'),('syl','sylvanus'),
 ('bud','buddy');
insert into nick select b, a from nick;
create index on nick (a, b);

create temp table np on commit drop as
select p.person_id, p.full_name, p.kind, p.birth_date, p.throws_or_shoots as tos, p.bats, core.fold_text(p.full_name) as fn,
       (regexp_match(core.fold_text(p.full_name), ' (jr|sr|ii|iii|iv)$'))[1] as suffix,
       string_to_array(regexp_replace(core.fold_text(p.full_name), ' (jr|sr|ii|iii|iv)$', ''), ' ') as toks,
       regexp_replace(core.fold_text(p.full_name), '\m([a-z]) (?=[a-z]\M)', '\1', 'g') as jn
from core.person p;
alter table np add column g text, add column f text, add column mid text;
update np set g = toks[1], f = toks[cardinality(toks)], mid = case when cardinality(toks) > 2 then toks[2] end;
create index on np (f);
create index on np (person_id);

-- the leagues a person appears in, and the team seasons
create temp table lg on commit drop as
select person_id, array_agg(distinct l) as lg from (
  select rs.person_id, s.league_code as l from core.roster_stint rs join core.team_season ts using (team_season_id) join core.season s using (season_id)
  union select x.person_id, s.league_code from core.player_season_stat x join core.team_season ts using (team_season_id) join core.season s using (season_id)
  union select w.person_id, s.league_code from core.award_winner w join core.season s using (season_id) where w.person_id is not null) z
group by 1;
create index on lg (person_id);

create temp table pts on commit drop as
select distinct person_id, team_season_id from (
  select person_id, team_season_id from core.roster_stint
  union all select person_id, team_season_id from core.player_season_stat
  union all select person_id, team_season_id from core.award_winner where person_id is not null and team_season_id is not null
  union all select head_coach_person_id, team_season_id from core.team_season where head_coach_person_id is not null
  union all select captain_person_id, team_season_id from core.team_season where captain_person_id is not null) z;
create index on pts (team_season_id);
create index on pts (person_id);

-- the franchise and starting year of each team season a person has
create temp table pfy on commit drop as
select p.person_id, ts.franchise_id, se.start_year as yr from pts p join core.team_season ts using (team_season_id) join core.season se using (season_id);
create index on pfy (person_id, franchise_id);

-- the first and last season (start year) of each person's career, for the birth date typo rule
create temp table span on commit drop as select person_id, min(yr) as y0, max(yr) as y1 from pfy group by 1;
create index on span (person_id);

-- two birth dates that differ in exactly one digit of YYYYMMDD
create function pg_temp.one_digit(x date, y date) returns boolean language sql immutable as $$
  select x is not null and y is not null and x <> y
     and (select count(*) from generate_series(1, 8) i where substr(to_char(x, 'YYYYMMDD'), i, 1) <> substr(to_char(y, 'YYYYMMDD'), i, 1)) = 1 $$;

create temp table keys on commit drop as
select x.entity_id as person_id, x.source_id, s.code as source, x.external_key
from core.external_id x join meta.source s using (source_id) where x.entity_kind = 'person';
create index on keys (person_id);
analyze lg; analyze pts; analyze keys; analyze np;

create temp table cand0 on commit drop as
select a.person_id as a, b.person_id as b, coalesce(a.birth_date = b.birth_date, false) as birth_eq,
       coalesce(a.birth_date <> b.birth_date, false) as birth_conf,
       ((a.tos is not null and b.tos is not null and a.tos <> b.tos) or (a.bats is not null and b.bats is not null and a.bats <> b.bats)) as hand_conf,
       (a.suffix is distinct from b.suffix) as suffix_diff, (a.fn = b.fn) as fn_eq,
       (a.jn = b.jn and pg_temp.one_digit(a.birth_date, b.birth_date)) as typo_names
from np a join np b on a.f = b.f and a.person_id < b.person_id
where ((a.g = b.g
        or (least(length(a.g), length(b.g)) >= 3 and greatest(length(a.g), length(b.g)) - least(length(a.g), length(b.g)) >= 2
            and (a.g like b.g || '%' or b.g like a.g || '%'))
        or exists (select 1 from nick n where n.a = a.g and n.b = b.g))
       and (a.mid is null or b.mid is null or left(a.mid, 1) = left(b.mid, 1)))
   or (a.jn = b.jn and pg_temp.one_digit(a.birth_date, b.birth_date));

create temp table cand on commit drop as
select c.*,
       exists (select 1 from keys ka join keys kb on kb.source_id = ka.source_id and kb.external_key <> ka.external_key
                where ka.person_id = c.a and kb.person_id = c.b) as same_src_key,
       exists (select 1 from pts x join pts y using (team_season_id) where x.person_id = c.a and y.person_id = c.b) as overlap,
       coalesce((select la.lg && lb.lg from lg la, lg lb where la.person_id = c.a and lb.person_id = c.b), false) as lg_ok,
       coalesce((select sa.y0 <= sb.y1 + 1 and sb.y0 <= sa.y1 + 1 from span sa, span sb where sa.person_id = c.a and sb.person_id = c.b), false) as touching
from cand0 c;

-- Names fit and nothing contradicts: the pairs a person can look at. A birth date typo (names the same once spaced initials are joined, one
-- digit apart, a league in common, careers touching) is not a contradiction.
create temp table fit on commit drop as
select c.*, (c.birth_conf and c.typo_names and c.touching) as typo from cand c
where (not c.birth_conf or (c.typo_names and c.touching)) and not c.hand_conf and not c.same_src_key and c.lg_ok and (c.birth_eq or not c.suffix_diff);

-- A Wikidata hockey player and an NHL API player with the same name (accents ignored), each alone in its source with that name.
create temp table wd_hockey on commit drop as
select np.person_id, np.fn from np
join keys k on k.person_id = np.person_id and k.source = 'wikidata'
join legacy_people.claim c on c.qid = k.external_key and c.prop = 'P641' and c.value_qid = 'Q41466';
create temp table nhl_p on commit drop as
select np.person_id, np.fn from np join keys k on k.person_id = np.person_id and k.source = 'nhl_api';
create temp table name_pair on commit drop as
select w.person_id as a, n.person_id as b
from wd_hockey w join nhl_p n on n.fn = w.fn and n.person_id <> w.person_id
where (select count(*) from wd_hockey x where x.fn = w.fn) = 1 and (select count(*) from nhl_p x where x.fn = n.fn) = 1
  and not exists (select 1 from keys ka join keys kb on kb.source_id = ka.source_id and kb.external_key <> ka.external_key
                   where ka.person_id = w.person_id and kb.person_id = n.person_id)
  and not exists (select 1 from np a, np b where a.person_id = w.person_id and b.person_id = n.person_id
                   and (coalesce(a.birth_date <> b.birth_date, false) or (a.tos is not null and b.tos is not null and a.tos <> b.tos)));

-- Wikidata lists a team the person played for (P54, no dates). The item is the person's own Wikidata item, or the one a Wikipedia article
-- title points to (an award table's person); a title that is only a name ('name:...') is never used, it could be anyone of that name.
create temp table pq on commit drop as
select k.person_id, k.external_key as qid from keys k where k.source = 'wikidata'
union
select k.person_id, coalesce(i.qid, l.qid) from keys k
left join legacy_people.item i on i.enwiki_title = k.external_key
left join legacy_people.wikipedia_link l on l.title = k.external_key
where k.source = 'wikipedia' and k.external_key not like 'name:%' and coalesce(i.qid, l.qid) is not null;
create index on pq (person_id);

create temp table fname on commit drop as
select franchise_id, core.fold_text(full_name) as nm from core.franchise_identity;
create index on fname (nm);

create temp table wd_fr on commit drop as
select distinct q.person_id, f.franchise_id
from pq q join legacy_people.claim c on c.qid = q.qid and c.prop = 'P54'
join legacy_people.item it on it.qid = c.value_qid
join fname f on f.nm = core.fold_text(it.label);
create index on wd_fr (person_id);

-- the years of birth and death, from the record or from the item
create temp table life on commit drop as
select q.person_id,
       coalesce(extract(year from p.birth_date), (select extract(year from min(c.value_on)) from legacy_people.claim c where c.qid = q.qid and c.prop = 'P569'))::int as born,
       coalesce(extract(year from p.death_date), (select extract(year from min(c.value_on)) from legacy_people.claim c where c.qid = q.qid and c.prop = 'P570'))::int as died
from pq q join core.person p using (person_id);
create index on life (person_id);

create temp table wd_club on commit drop as
select f.a, f.b from fit f
where exists (
  select 1 from (select f.a as w, f.b as o union all select f.b, f.a) s
  join wd_fr on wd_fr.person_id = s.w
  join pfy on pfy.person_id = s.o and pfy.franchise_id = wd_fr.franchise_id
  join life l on l.person_id = s.w
  where (l.born is null or pfy.yr >= l.born + 15) and (l.died is null or pfy.yr <= l.died + 1));

create temp table pair0 on commit drop as
select least(a, b) as a, greatest(a, b) as b, case when birth_eq then 'the same birth date' else 'the same team in the same season' end as why,
       case when birth_eq then 1.0 else 2.0 end as rank
from fit where birth_eq or overlap
union all
select least(a, b), greatest(a, b), 'the same name, birth dates one digit apart (a typo), a league in common and touching careers', 2.5 from fit where typo
union all
select least(a, b), greatest(a, b), 'Wikidata lists the same club and the seasons fit his life', 3.0 from wd_club
union all
select least(a, b), greatest(a, b), 'the same name and sport, the only one of each source', 4.0 from name_pair;
-- the same two records found by more than one rule are one pair; the strongest evidence is the one named
create temp table pair on commit drop as
select distinct on (a, b) a, b, why from pair0 order by a, b, rank;
-- a record in two pairs is ambiguous: left alone
create temp table once on commit drop as
select p from (select a as p from pair union all select b from pair) z group by p having count(*) = 1;
create temp table ok_pair on commit drop as
select pr.a, pr.b, pr.why, coalesce(f.birth_conf, false) as bconf
from pair pr left join fit f on (f.a, f.b) = (pr.a, pr.b)
where pr.a in (select p from once) and pr.b in (select p from once);

-- 2. Which record stays --------------------------------------------------------------------------------------------------------
create temp table score on commit drop as
select p.person_id,
       (case when p.source_id = (select source_id from meta.source where code = 'spx_database') then 1000000 else 0 end)
       + (exists (select 1 from keys k where k.person_id = p.person_id and k.source = 'wikidata'))::int * 100000
       + (select count(*) from jsonb_each(to_jsonb(p)) e where e.value <> 'null'::jsonb) * 100
       + least((select count(*) from pts t where t.person_id = p.person_id), 99) as sc
from core.person p where p.person_id in (select a from ok_pair union select b from ok_pair);

create temp table m on commit drop as
select case when sa.sc > sb.sc or (sa.sc = sb.sc and o.a < o.b) then o.a else o.b end as kept,
       case when sa.sc > sb.sc or (sa.sc = sb.sc and o.a < o.b) then o.b else o.a end as loser, o.why, o.bconf
from ok_pair o join score sa on sa.person_id = o.a join score sb on sb.person_id = o.b;
-- A birth date typo: keep the date that more independent sources agree on. A source votes for a date when it holds a row for this person
-- with exactly that date: Wikidata (the current P569 of either record's item from the Wikidata dump, else the harvested claims), Lahman (the record's Lahman id), and by name (spaced initials joined) the
-- nflverse rosters, SPX's rosters and Wikipedia's rosters. Each source counts once. On a tie, or when no source holds either date, the date of the
-- record keyed by Wikidata stays; if neither is keyed by Wikidata, the kept record's own date stays (both cannot be keyed: two Wikidata ids are
-- two ids of one source, which vetoes the pair). The merge log names both dates, who holds each, and the reason.
create function pg_temp.jn(t text) returns text language sql immutable as
$$ select regexp_replace(core.fold_text(t), '\m([a-z]) (?=[a-z]\M)', '\1', 'g') $$;
create temp table tp on commit drop as
select m.kept, m.loser, ka.birth_date as dk, la.birth_date as dl, ka.jn,
       exists (select 1 from keys where person_id = m.kept and source = 'wikidata') as k_wd,
       exists (select 1 from keys where person_id = m.loser and source = 'wikidata') as l_wd
from m join np ka on ka.person_id = m.kept join np la on la.person_id = m.loser where m.bconf;
create temp table tdates on commit drop as select dk as d from tp union select dl from tp;
create temp table vote (kept bigint, src text, d date) on commit drop;
insert into vote
select tp.kept, 'wikidata', w.d
from tp join pq on pq.person_id in (tp.kept, tp.loser)
  join lateral (
    select case when e ->> 't' ~ '^\+[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T' then substr(e ->> 't', 2, 10)::date end as d
    from legacy_wikidata_dump.person du, jsonb_array_elements(coalesce(du.doc -> 'P569', '[]'::jsonb)) e
    where du.qid = pq.qid and (e ->> 'p')::int >= 11
    union all
    select c.value_on from legacy_people.claim c
    where c.qid = pq.qid and c.prop = 'P569' and c.value_prec >= 11 and not exists (select 1 from legacy_wikidata_dump.person du where du.qid = pq.qid)) w on w.d in (tp.dk, tp.dl);
insert into vote
select tp.kept, 'lahman', make_date(l.birthyear::int, l.birthmonth::int, l.birthday::int)
from tp join keys k on k.person_id in (tp.kept, tp.loser) and k.source = 'lahman'
  join legacy_lahman.people l on l.playerid = k.external_key
where l.birthyear is not null and l.birthmonth is not null and l.birthday is not null
  and make_date(l.birthyear::int, l.birthmonth::int, l.birthday::int) in (tp.dk, tp.dl);
insert into vote
select tp.kept, 'nflverse', r.birth_date from tp join legacy_nflverse.roster r on r.birth_date in (tp.dk, tp.dl) and pg_temp.jn(r.full_name) = tp.jn;
insert into vote
select tp.kept, 'spx', x.d::date from tp join (
    select player_name as n, player_birth_date as d from legacy_spx.tbl_nfl_rosters union all select player_name, player_birth_date from legacy_spx.tbl_mlb_rosters
    union all select player_name, player_birth_date from legacy_spx.tbl_nba_rosters union all select player_name, player_birth_date from legacy_spx.tbl_nhl_rosters
    union all select player_name, player_birthdate from legacy_spx.tbl_nfl_rosters_raw_yahoo union all select player_name, player_birthdate from legacy_spx.tbl_mlb_rosters_raw_yahoo) x
  on x.d::date in (tp.dk, tp.dl) and pg_temp.jn(x.n) = tp.jn;
insert into vote
select tp.kept, 'wikipedia', x.d from tp join (
    select name as n, dob as d from legacy_rosters.wp_roster union all select name, born from legacy_wikipedia_harvest.roster_row) x
  on x.d in (tp.dk, tp.dl) and pg_temp.jn(x.n) = tp.jn;
-- a source that holds both dates (a Wikidata item with two birth claims) contradicts itself and votes for neither
create temp table tally on commit drop as
select tp.kept,
       (select count(distinct src) from vote v where v.kept = tp.kept and v.d = tp.dk
           and not exists (select 1 from vote w where w.kept = v.kept and w.src = v.src and w.d = tp.dl)) as nk,
       (select count(distinct src) from vote v where v.kept = tp.kept and v.d = tp.dl
           and not exists (select 1 from vote w where w.kept = v.kept and w.src = v.src and w.d = tp.dk)) as nl,
       coalesce((select string_agg(distinct src, ', ') from vote v where v.kept = tp.kept and v.d = tp.dk
           and not exists (select 1 from vote w where w.kept = v.kept and w.src = v.src and w.d = tp.dl)), 'none') as sk,
       coalesce((select string_agg(distinct src, ', ') from vote v where v.kept = tp.kept and v.d = tp.dl
           and not exists (select 1 from vote w where w.kept = v.kept and w.src = v.src and w.d = tp.dk)), 'none') as sl,
       coalesce((select string_agg(distinct src, ', ') from vote v where v.kept = tp.kept and v.d = tp.dk
           and exists (select 1 from vote w where w.kept = v.kept and w.src = v.src and w.d = tp.dl)), '') as sboth
from tp;
alter table m add column bd date, add column bd_note text;
update m set bd = case when t.nk > t.nl then tp.dk when t.nl > t.nk then tp.dl
                       when tp.l_wd and not tp.k_wd then tp.dl else tp.dk end,
             bd_note = format('birth dates %s (kept record; held by: %s) and %s (old record; held by: %s)%s; %s is kept: %s', tp.dk, t.sk, tp.dl, t.sl,
                              case when t.sboth <> '' then format(', %s holds both and counts for neither', t.sboth) else '' end,
                              case when t.nk > t.nl then tp.dk when t.nl > t.nk then tp.dl when tp.l_wd and not tp.k_wd then tp.dl else tp.dk end,
                              case when t.nk > t.nl then format('%s source(s) against %s', t.nk, t.nl) when t.nl > t.nk then format('%s source(s) against %s', t.nl, t.nk)
                                   when tp.k_wd or tp.l_wd then format('%s source(s) each, so the date of the record Wikidata keys', t.nk)
                                   else format('%s source(s) each and neither record is keyed by Wikidata, so the date of the record kept', t.nk) end)
from tp join tally t using (kept) where m.kept = tp.kept;

create temp table people_before on commit drop as select count(*) as n from core.person;

-- 3. Log: the merge, and the pairs left for a person to decide -----------------------------------------------------------------
create function pg_temp.pkey(p bigint) returns text language sql stable as $$
  select coalesce((select source || ':' || external_key from keys where person_id = p order by (source = 'wikidata') desc, source, external_key limit 1), 'person:' || p) $$;

insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select (select source_id from meta.source where code = 'spx_stats_derived'), 'person',
       'merge:' || pg_temp.pkey(m.loser) || '+' || pg_temp.pkey(m.kept),
       format('%s (person %s, %s) and %s (person %s, %s) are one person: %s%s',
              l.full_name, m.loser, pg_temp.pkey(m.loser), k.full_name, m.kept, pg_temp.pkey(m.kept), m.why, coalesce(' (' || m.bd_note || ')', '')),
       format('Merged into person %s; the old id %s redirects to it', m.kept, m.loser)
from m join core.person l on l.person_id = m.loser join core.person k on k.person_id = m.kept
where not exists (select 1 from meta.data_issue d where d.entity_kind = 'person'
                   and d.entity_key = 'merge:' || pg_temp.pkey(m.loser) || '+' || pg_temp.pkey(m.kept));

delete from meta.data_issue where entity_kind = 'person' and entity_key like 'possible-duplicate:%';
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select (select source_id from meta.source where code = 'spx_stats_derived'), 'person',
       'possible-duplicate:' || pg_temp.pkey(f.a) || '+' || pg_temp.pkey(f.b),
       format('%s (person %s, %s) and %s (person %s, %s) may be one person: the names fit and nothing contradicts, but there is no shared birth date or team season to confirm it',
              na.full_name, f.a, pg_temp.pkey(f.a), nb.full_name, f.b, pg_temp.pkey(f.b)),
       'Not merged; a person decides'
from fit f join core.person na on na.person_id = f.a join core.person nb on nb.person_id = f.b
where not f.birth_eq and not f.overlap
  and not exists (select 1 from pair p where (p.a, p.b) = (f.a, f.b));
-- pairs with evidence that were left alone because a record sits in two of them
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select (select source_id from meta.source where code = 'spx_stats_derived'), 'person',
       'possible-duplicate:' || pg_temp.pkey(p.a) || '+' || pg_temp.pkey(p.b),
       format('%s (person %s, %s) and %s (person %s, %s) may be one person (%s), but one of them is also paired with another record',
              na.full_name, p.a, pg_temp.pkey(p.a), nb.full_name, p.b, pg_temp.pkey(p.b), p.why),
       'Not merged; a person decides'
from pair p join core.person na on na.person_id = p.a join core.person nb on nb.person_id = p.b
where not exists (select 1 from ok_pair o where (o.a, o.b) = (p.a, p.b));

-- 4. Move everything from the old record to the kept one -----------------------------------------------------------------------
insert into core.person_redirect (old_person_id, person_id, old_name, reason)
select m.loser, m.kept, l.full_name, m.why from m join core.person l on l.person_id = m.loser
on conflict (old_person_id) do update set person_id = excluded.person_id, reason = excluded.reason;
update core.person_redirect r set person_id = m.kept from m where r.person_id = m.loser;

-- A roster entry the kept record already has (same team season and role) is dropped; the rest of the rules below are generic.
delete from core.roster_stint l using m
 where l.person_id = m.loser and exists (select 1 from core.roster_stint k where k.person_id = m.kept and k.team_season_id = l.team_season_id and k.role = l.role);

-- A name period that overlaps one the kept record has stays on the old record and goes with it (exclusion constraint, not a unique key).
update core.person_name s set person_id = m.kept from m
 where s.person_id = m.loser and not exists (select 1 from core.person_name k where k.person_id = m.kept and k.valid_during && s.valid_during);

-- Every other column that points at core.person is found in pg_constraint now, so a table added later is never missed (the person_jersey
-- failure of 2026-10-18). Rule per table: where the loser's row would clash with a row the kept record already has on a unique key
-- (primary key or unique index that includes the person column), the kept record's row stays and the loser's is dropped; every other
-- row is moved to the kept record. core.person_redirect is done above, core.person_name just above.
create temp table repoint_log (tbl text, col text, moved bigint, dropped bigint) on commit drop;
do $$
declare r record; u record; cond text; moved bigint; dropped bigint; n bigint;
begin
  for r in
    select c.conrelid::regclass as tbl, c.conrelid as relid, a.attnum, a.attname as col
    from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'f' and c.confrelid = 'core.person'::regclass and cardinality(c.conkey) = 1
      and c.conrelid not in ('core.person_redirect'::regclass, 'core.person_name'::regclass)
    order by 1, 4
  loop
    dropped := 0;
    for u in
      select i.indexrelid, i.indkey::int2[] as keys from pg_index i
      where i.indrelid = r.relid and i.indisunique and i.indpred is null and i.indexprs is null and r.attnum = any (i.indkey::int2[])
    loop
      select coalesce(string_agg(format('k.%1$I = l.%1$I', at.attname), ' and '), 'true') into cond
      from unnest(u.keys) as kk(attnum) join pg_attribute at on at.attrelid = r.relid and at.attnum = kk.attnum
      where kk.attnum <> r.attnum;
      execute format('delete from %1$s l using m where l.%2$I = m.loser and exists (select 1 from %1$s k where k.%2$I = m.kept and %3$s)', r.tbl, r.col, cond);
      get diagnostics n = row_count;
      dropped := dropped + n;
    end loop;
    execute format('update %1$s s set %2$I = m.kept from m where s.%2$I = m.loser', r.tbl, r.col);
    get diagnostics moved = row_count;
    insert into repoint_log values (r.tbl::text, r.col, moved, dropped);
  end loop;

  -- id arrays (core.game_event.person_ids): no foreign key to find, so every bigint[] column named *person_ids in core; order is kept
  for r in
    select c.oid::regclass as tbl, a.attname as col from pg_attribute a join pg_class c on c.oid = a.attrelid
    where c.relnamespace = 'core'::regnamespace and c.relkind = 'r' and a.attnum > 0 and not a.attisdropped
      and a.attname like '%person\_ids' and a.atttypid = 'bigint[]'::regtype
  loop
    execute format('update %1$s s set %2$I = (select array_agg(coalesce(m.kept, x.v) order by x.ord) from unnest(s.%2$I) with ordinality as x(v, ord) left join m on m.loser = x.v)
                    where s.%2$I && (select array_agg(loser) from m)', r.tbl, r.col);
    get diagnostics moved = row_count;
    insert into repoint_log values (r.tbl::text, r.col, moved, 0);
  end loop;
end $$;
select tbl, col, moved, dropped from repoint_log where moved > 0 or dropped > 0 order by tbl, col;
update core.external_id s set entity_id = m.kept from m where s.entity_kind = 'person' and s.entity_id = m.loser;

-- the kept record fills what it lacks from the old one
update core.person k set
  given_name = coalesce(k.given_name, l.given_name), family_name = coalesce(k.family_name, l.family_name),
  birth_date = coalesce(m.bd, k.birth_date, l.birth_date), birth_place = coalesce(k.birth_place, l.birth_place),
  birth_country_code = coalesce(k.birth_country_code, l.birth_country_code), death_date = coalesce(k.death_date, l.death_date),
  height_cm = coalesce(k.height_cm, l.height_cm), handedness = coalesce(k.handedness, l.handedness), nickname = coalesce(k.nickname, l.nickname),
  nationality_code = coalesce(k.nationality_code, l.nationality_code), bats = coalesce(k.bats, l.bats),
  throws_or_shoots = coalesce(k.throws_or_shoots, l.throws_or_shoots), debut_on = coalesce(k.debut_on, l.debut_on),
  final_game_on = coalesce(k.final_game_on, l.final_game_on), hall_of_fame_year = coalesce(k.hall_of_fame_year, l.hall_of_fame_year),
  birth_name = coalesce(k.birth_name, l.birth_name), known_as = coalesce(k.known_as, l.known_as), name_suffix = coalesce(k.name_suffix, l.name_suffix),
  birth_region = coalesce(k.birth_region, l.birth_region), death_place = coalesce(k.death_place, l.death_place),
  death_country_code = coalesce(k.death_country_code, l.death_country_code), weight_kg = coalesce(k.weight_kg, l.weight_kg),
  college = coalesce(k.college, l.college), high_school = coalesce(k.high_school, l.high_school), is_active = coalesce(k.is_active, l.is_active),
  birth_lat = coalesce(k.birth_lat, l.birth_lat), birth_lon = coalesce(k.birth_lon, l.birth_lon),
  kind = case when k.kind <> 'player' and l.kind = 'player' then 'player' else k.kind end,
  updated_at = now()
from m join core.person l on l.person_id = m.loser
where k.person_id = m.kept;

delete from core.person where person_id in (select loser from m);

-- Birth dates known to be wrong (db/seed/person_birth_fix.csv, each checked against the person's Wikipedia article): the vote above can keep one,
-- and a rerun of 177 writes Wikidata's back. A date changes only where the person still holds the wrong one.
create temp table seed_birth (source text, external_key text, wrong_date date, right_date date, url text) on commit drop;
\copy seed_birth from 'db/seed/person_birth_fix.csv' with (format csv, header true)
create temp table birth_fix on commit drop as
select p.person_id, p.full_name, s.*
from seed_birth s join meta.source src on src.code = s.source
join core.external_id x on x.entity_kind = 'person' and x.source_id = src.source_id and x.external_key = s.external_key
join core.person p on p.person_id = x.entity_id
where p.birth_date = s.wrong_date;
update core.person p set birth_date = f.right_date, updated_at = now() from birth_fix f where p.person_id = f.person_id;
insert into meta.data_issue (source_id, entity_kind, entity_key, issue, resolution)
select (select source_id from meta.source where code = 'spx_stats_derived'), 'person', 'birth-fix:' || f.source || ':' || f.external_key,
       format('%s (person %s) had the birth date %s; %s gives %s', f.full_name, f.person_id, f.wrong_date, f.url, f.right_date),
       format('Birth date set to %s (db/seed/person_birth_fix.csv)', f.right_date)
from birth_fix f
where not exists (select 1 from meta.data_issue d where d.entity_kind = 'person' and d.entity_key = 'birth-fix:' || f.source || ':' || f.external_key);
select count(*) as birth_dates_fixed from birth_fix;

select (select count(*) from m) as merged, (select n from people_before) as people_before, (select count(*) from core.person) as people_after,
       (select count(*) from core.person_redirect) as redirects,
       (select count(*) from meta.data_issue where entity_kind = 'person' and entity_key like 'merge:%') as merges_logged,
       (select count(*) from meta.data_issue where entity_kind = 'person' and entity_key like 'possible-duplicate:%') as possible_duplicates;
select why, count(*) as n from m group by why order by n desc;

commit;
