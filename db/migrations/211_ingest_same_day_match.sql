-- A game reported under a new key on its own day is matched again (NHL, NBA, NFL, CFL).
--
-- A game's key names its home side. When the two clubs' articles stop agreeing on who was home, the key changes, the chain under the old key still
-- held the game, and the bulk step made a second one: the duplicate-game check then failed the whole league on every run.
--
-- A football game (NFL, CFL) that moved a day or more is matched to the game under its old key: two football clubs never meet twice in three days.
-- Before, the old key held the game and the result was added as a second one.
--
-- ingest.match_game is the original of migration 044 with those two changes. Rerunnable.
-- Apply with scripts/mac/ds1-apply.sh (run.py --apply applies it itself, after 162).
begin;

create or replace function ingest.match_game(p_league text, p_season integer, p_hf integer, p_af integer, p_date date, p_ref text, p_status text,
                                             out o_game_id bigint, out o_pass smallint)
language plpgsql stable set search_path = pg_catalog, pg_temp
as $$
declare sid integer; d smallint := ingest.daily_source(); hk text := ingest.franchise_key(p_hf); ak text := ingest.franchise_key(p_af);
begin
  select season_id into sid from core.season where league_code = p_league and start_year = p_season;
  if sid is null then return; end if;
  select g.game_id into o_game_id from core.game g where g.season_id = sid and g.source_id = d and g.source_key = p_ref;
  if found then o_pass := 0; return; end if;
  select g.game_id into o_game_id from core.external_id e join core.game g on g.game_id = e.entity_id
   where e.source_id = d and e.entity_kind = 'game' and e.external_key = p_ref and g.season_id = sid;
  if found then o_pass := 0; return; end if;
  select c.game_id, c.p into o_game_id, o_pass
  from (
    select g.game_id, g.game_date, g.status,
           case when g.game_date = p_date and h.franchise_id = p_hf then 1
                when abs(g.game_date - p_date) <= 1 and h.franchise_id = p_hf and g.status <> 'cancelled' then 2
                when abs(g.game_date - p_date) <= 1 and g.status <> 'cancelled' then 3
                when g.status not in ('final', 'forfeit', 'cancelled') and abs(g.game_date - p_date) <= 3 then 4
                when g.status = 'postponed' and p_status in ('scheduled', 'in_progress', 'final') and g.game_date <= p_date then 5
           end::smallint as p
    from core.game g
    join core.team_season h on h.team_season_id = g.home_team_season_id
    join core.team_season a on a.team_season_id = g.away_team_season_id
    where g.season_id = sid and g.phase in ('regular', 'playoffs')
      and ((h.franchise_id = p_hf and a.franchise_id = p_af) or (h.franchise_id = p_af and a.franchise_id = p_hf))
  ) c
  where c.p is not null
    -- held by another chain of observations. Outside MLB two clubs meet at most once a day, so on the report's own day it is the same game under another key
    and ((p_league <> 'mlb' and c.game_date = p_date) or (p_league in ('nfl', 'cfl') and c.p <= 4) or not exists (
      select 1 from ingest.game_observation o
      where o.league = p_league and o.season = p_season and o.game_date = c.game_date and o.game_ref <> p_ref and o.status <> 'postponed'
        and o.observation_id = (select max(o2.observation_id) from ingest.game_observation o2 where o2.game_ref = o.game_ref)
        and (   exists (select 1 from core.game g2 where g2.game_id = c.game_id and g2.source_id = d and g2.source_key = o.game_ref)
             or exists (select 1 from core.external_id e2 where e2.source_id = d and e2.entity_kind = 'game' and e2.entity_id = c.game_id and e2.external_key = o.game_ref)
             or (c.p >= 2 and ((o.home_key = hk and o.away_key = ak) or (o.home_key = ak and o.away_key = hk))))))
  order by c.p, case when c.p = 1 then (c.status = 'final')::int * -1 end, abs(c.game_date - p_date), c.game_id
  limit 1;
end $$;

commit;
