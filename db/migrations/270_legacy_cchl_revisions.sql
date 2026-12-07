-- DS1 only. Reuse the USHL regular champions and minor-hockey source revision columns.
alter table legacy_wikipedia_hockey_minor.season
  add column if not exists regular_champions text[],
  add column if not exists revision_id bigint;
