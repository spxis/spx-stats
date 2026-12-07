-- English Wikipedia revision and published regular-season winners for minor hockey; DS1 only.
-- The regular_champions column is also added by earlier junior-league migrations.
alter table legacy_wikipedia_hockey_minor.season
  add column if not exists regular_champions text[],
  add column if not exists revision_id bigint;
