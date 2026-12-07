-- DS1 only. USHL Anderson Cup winners from English Wikipedia, including shared titles.
alter table legacy_wikipedia_hockey_minor.season
  add column if not exists regular_champions text[];
comment on column legacy_wikipedia_hockey_minor.season.regular_champions is
  'Regular-season trophy winners as matched to that season''s clubs; null when unpublished.';
