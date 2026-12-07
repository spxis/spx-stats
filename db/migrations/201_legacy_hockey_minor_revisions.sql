-- DS1 only. The Wikipedia revision of the season article both NAHL results come from.
-- The published regular-season winners go in regular_champions (migration 200).
alter table legacy_wikipedia_hockey_minor.season
  add column if not exists revision_id bigint;
