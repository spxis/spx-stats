-- DS1 only. Share the USHL loader's season-level column when it already exists.
alter table legacy_wikipedia_hockey_minor.season add column if not exists regular_champions text[];
