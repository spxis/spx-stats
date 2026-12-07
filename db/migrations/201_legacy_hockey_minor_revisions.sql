-- DS1 only. Keep a published regular-season winner apart from the playoff champion.
-- The revision identifies the Wikipedia article used for both results.
alter table legacy_wikipedia_hockey_minor.season
  add column if not exists regular_champions text[],
  add column if not exists revision_id bigint;
