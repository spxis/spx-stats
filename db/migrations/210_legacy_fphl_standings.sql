-- Extra fields printed in the FPHL's standings and season summaries. DS1 only.
-- The regular-season champion itself goes in regular_champions (migration 200). The printed rank is
-- printed_league_rank, because build 256 derives a league_rank of its own beside every legacy standing column.
alter table legacy_wikipedia_hockey_minor.season
  add column if not exists article_source_key text,
  add column if not exists regular_champion_key text;

alter table legacy_wikipedia_hockey_minor.standing
  add column if not exists regulation_wins smallint,
  add column if not exists overtime_wins smallint,
  add column if not exists shootout_wins smallint,
  add column if not exists points_pct numeric(5,4),
  add column if not exists printed_league_rank smallint,
  add column if not exists article_source_key text;
