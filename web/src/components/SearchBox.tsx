"use client";

import { useQuery } from "@tanstack/react-query";
import { useEffect, useId, useRef, useState, type KeyboardEvent } from "react";
import { useRouter } from "@/i18n/navigation";
import { fold } from "@/lib/fold";
import { positionsText } from "@/lib/people-format";
import { useSpeaker } from "./i18n/LocaleProvider";
import { TeamLogo } from "./TeamLogo";
import { useDebouncedValue } from "./useDebouncedValue";
import "./search.css";
import { localePath } from "@/lib/locale";

interface Suggestion {
  id: number;
  name: string;
  league: string;
  first_season: number | null;
  last_season: number | null;
  url: string;
  position?: string | null;
  positions?: string[] | null;
  active?: boolean;
  matched?: string | null;
  logo?: string | null;
}

const MIN = 2;
const WAIT = 150;

/**
 * The search box of the players and teams lists: an ordinary search form (it submits to the list without script) whose text box suggests while
 * you type, from /api/<kind>/suggest, a combobox over a listbox like the head-to-head picker. Choosing a suggestion opens that player or team;
 * Enter with none chosen runs the full search. Each keystroke waits 150 ms, and a request that is no longer wanted is cancelled; the list stays
 * put while the next one loads, so it does not flicker.
 */
export function SearchBox({ kind, action, name = "q", defaultValue = "", league = "", hidden = {}, placeholder, buttonLabel }: {
  kind: "players" | "teams" | "people";
  action: string;
  name?: string;
  defaultValue?: string;
  league?: string;
  hidden?: Record<string, string>;
  placeholder: string;
  buttonLabel: string;
}) {
  const { say, fmt, locale } = useSpeaker();
  const router = useRouter();
  const uid = useId();
  const root = useRef<HTMLFormElement>(null);
  const [text, setText] = useState(defaultValue);
  const [open, setOpen] = useState(false);

  const key = fold(text);
  const wanted = key.length >= MIN;

  const settled = useDebouncedValue(text, WAIT);
  const { data: items, isFetching, isPlaceholderData } = useQuery({
    queryKey: ["suggestions", kind, league, key],
    queryFn: async ({ signal }) => {
      const res = await fetch(`/api/${kind === "people" ? "admin/people" : kind}/suggest?q=${encodeURIComponent(text.trim())}${league ? `&league=${league}` : ""}`, { signal });
      if (!res.ok) throw new Error(String(res.status));
      return ((await res.json()) as { data: Suggestion[] }).data;
    },
    enabled: wanted && text === settled,
    placeholderData: (previous, query) => query?.queryKey[1] === kind && query?.queryKey[2] === league ? previous : undefined,
  });

  const [active, setActive] = useState<{ items: Suggestion[] | undefined; index: number }>({ items: undefined, index: -1 });
  const at = active.items === items ? active.index : -1;
  const setAt = (index: number) => setActive({ items, index });

  useEffect(() => {
    if (!open) return;
    const away = (e: PointerEvent) => { if (!root.current?.contains(e.target as Node)) setOpen(false); };
    document.addEventListener("pointerdown", away);
    return () => document.removeEventListener("pointerdown", away);
  }, [open]);

  useEffect(() => {
    if (at >= 0) document.getElementById(`${uid}-${at}`)?.scrollIntoView({ block: "nearest" });
  }, [at, uid]);

  const list = wanted ? items ?? [] : [];
  const visible = open && list.length > 0;
  const listId = `${uid}-list`;

  const go = (s: Suggestion) => {
    setOpen(false);
    router.push(s.url);
  };

  const onKey = (e: KeyboardEvent<HTMLInputElement>) => {
    if (e.nativeEvent.isComposing || e.keyCode === 229) return;
    if (e.key === "ArrowDown") {
      e.preventDefault();
      if (!visible) { if (list.length) setOpen(true); return; }
      setAt((at + 1) % list.length);
    } else if (e.key === "ArrowUp") {
      e.preventDefault();
      if (visible) setAt(at <= 0 ? list.length - 1 : at - 1);
    } else if (e.key === "Enter") {
      if (visible && list[at]) { e.preventDefault(); go(list[at]); }
    } else if (e.key === "Escape") {
      if (visible) { e.preventDefault(); setOpen(false); setAt(-1); }
    } else if (e.key === "Tab") {
      setOpen(false);
    }
  };

  const years = (s: Suggestion) =>
    s.first_season == null ? "" : s.active ? `${s.first_season}–${say("search.present")}` : s.last_season != null && s.last_season !== s.first_season ? `${s.first_season}–${s.last_season}` : String(s.first_season);
  const detail = (s: Suggestion) =>
    [s.league, kind === "players" ? positionsText(s.positions, s.position) : "", years(s), s.matched ? say("h2h.pick.formerly", { name: s.matched }) : ""].filter(Boolean).join(" · ");

  return (
    <form action={localePath(locale, action)} method="get" role="search" className="controls sbox" ref={root}>
      {Object.entries(hidden).map(([k, v]) => <input key={k} type="hidden" name={k} value={v} />)}
      <div className="sinput">
        <input
          type="search"
          name={name}
          value={text}
          placeholder={placeholder}
          aria-label={placeholder}
          maxLength={60}
          autoComplete="off"
          autoCapitalize="off"
          spellCheck={false}
          enterKeyHint="search"
          role="combobox"
          aria-expanded={visible}
          aria-controls={listId}
          aria-autocomplete="list"
          aria-activedescendant={visible && at >= 0 ? `${uid}-${at}` : undefined}
          aria-busy={isFetching || undefined}
          onChange={(e) => { setText(e.target.value); setOpen(true); setAt(-1); }}
          onFocus={() => { if (list.length) setOpen(true); }}
          onKeyDown={onKey}
        />
        <ul id={listId} role="listbox" aria-label={placeholder} hidden={!visible} onMouseDown={(e) => e.preventDefault()}>
          {list.map((s, i) => (
            <li
              key={`${s.league}-${s.id}`}
              id={`${uid}-${i}`}
              role="option"
              aria-selected={i === at}
              className={i === at ? "on" : undefined}
              onClick={() => go(s)}
              onMouseMove={() => { if (i !== at) setAt(i); }}
            >
              {kind === "teams" ? <span className="ol"><TeamLogo url={s.logo} size={24} shape="square" /></span> : null}
              <span className="ot">
                <span className="on1">{s.name}</span>
                <span className="on2">{detail(s)}</span>
              </span>
            </li>
          ))}
        </ul>
        <div className="sr-only" role="status">{visible && !isPlaceholderData ? say("search.results", { n: fmt(list.length) }) : ""}</div>
      </div>
      <button type="submit">{buttonLabel}</button>
    </form>
  );
}
