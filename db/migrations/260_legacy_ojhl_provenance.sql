-- DS1 only. Reuse the columns introduced by the USHL and NAHL loads.
alter table legacy_wikipedia_hockey_minor.season
  add column if not exists regular_champions text[],
  add column if not exists revision_id bigint;
