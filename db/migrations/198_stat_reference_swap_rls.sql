-- api.swap_stat_reference() (migration 120) puts a freshly built table in place of api.stat_reference at every api.refresh().
-- The new table came with row-level security off and no policy, so each refresh undid migrations 149 and 197 and Supabase's
-- advisor reported the table again (rls_disabled_in_public). The swap now turns row-level security on and creates the read
-- policy on the table it puts in place, in the same short lock. Nothing else in the function changes. Visitors keep SELECT only.
-- The live table is fixed at the end, so it does not wait for the next refresh. Rerunnable. DS1 and production.
create or replace function api.swap_stat_reference() returns void
language plpgsql security definer set search_path = pg_catalog as $$
declare
  live_kind "char";
  missing text;
  old_lock text := current_setting('lock_timeout');
begin
  if to_regclass('api.stat_reference_build') is null then
    raise exception 'api.swap_stat_reference: api.stat_reference_build does not exist';
  end if;
  select string_agg(l, ',' order by l) into missing
  from unnest(api.stat_reference_leagues()) l
  where not exists (select 1 from api.stat_reference_build b where b.league = l);
  if missing is not null then
    raise exception 'api.swap_stat_reference: build is missing league(s) %; not swapping', missing;
  end if;
  select c.relkind into live_kind
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'api' and c.relname = 'stat_reference';
  if live_kind is not null and live_kind not in ('r', 'm') then
    raise exception 'api.swap_stat_reference: api.stat_reference is not a table or materialized view';
  end if;
  perform set_config('lock_timeout', '5s', true);
  if live_kind = 'm' then
    execute 'alter materialized view api.stat_reference rename to stat_reference_old';
  elsif live_kind = 'r' then
    execute 'alter table api.stat_reference rename to stat_reference_old';
  end if;
  execute 'alter table api.stat_reference_build rename to stat_reference';
  if live_kind = 'm' then
    execute 'drop materialized view api.stat_reference_old';
  elsif live_kind = 'r' then
    execute 'drop table api.stat_reference_old';
  end if;
  execute 'alter index api.stat_reference_build_key rename to stat_reference_key';
  execute $c$comment on table api.stat_reference is 'The league around a player, per season: rate metrics as 11 percentile points and an average (players who played enough), total metrics as the 20 best season totals. Table filled league by league (migration 120) and swapped in; api.refresh() / api.refresh_one fill it without a long lock.'$c$;
  execute 'grant select on api.stat_reference to anon, authenticated';
  execute 'alter table api.stat_reference enable row level security';
  execute 'drop policy if exists stat_reference_read on api.stat_reference';
  execute 'create policy stat_reference_read on api.stat_reference for select to anon, authenticated using (true)';
  execute 'analyze api.stat_reference';
  perform set_config('lock_timeout', old_lock, true);
end
$$;

revoke all on function api.swap_stat_reference() from public, anon, authenticated;
comment on function api.swap_stat_reference() is 'Puts api.stat_reference_build in place of api.stat_reference in one short lock, with row-level security on and its read policy. Refuses an incomplete fill.';

-- The live table, when it is a table (a database still on the materialized view of 064 gets it at its first swap).
do $$
begin
  if exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
             where n.nspname = 'api' and c.relname = 'stat_reference' and c.relkind = 'r') then
    alter table api.stat_reference enable row level security;
    if not exists (select 1 from pg_policies
                   where schemaname = 'api' and tablename = 'stat_reference' and policyname = 'stat_reference_read') then
      create policy stat_reference_read on api.stat_reference for select to anon, authenticated using (true);
    end if;
  end if;
end $$;
