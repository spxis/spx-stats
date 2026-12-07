-- Extra fields printed in the FPHL's standings and season summaries. DS1 only.
alter table legacy_wikipedia_hockey_minor.season
  add column if not exists article_source_key text,
  add column if not exists regular_champion text,
  add column if not exists regular_champion_key text;

alter table legacy_wikipedia_hockey_minor.standing
  add column if not exists regulation_wins smallint,
  add column if not exists overtime_wins smallint,
  add column if not exists shootout_wins smallint,
  add column if not exists points_pct numeric(5,4),
  add column if not exists league_rank smallint,
  add column if not exists article_source_key text;
