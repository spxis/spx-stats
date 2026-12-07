-- DS1 only. Reuse the regular-season champion column introduced for USHL.
alter table legacy_wikipedia_hockey_minor.season add column if not exists regular_champions text[];
