-- BCHL source revisions and explicit regular-season champions. DS1 only.
-- The USHL and NAHL loaders use the same types.
alter table legacy_wikipedia_hockey_minor.season
  add column if not exists regular_champions text[],
  add column if not exists revision_id bigint;
