"use client";

import { useQuery } from "@tanstack/react-query";
import Link from "@/components/Link";
import { useEffect, useRef, useSyncExternalStore } from "react";
import { SoccerFlag } from "@/components/SoccerFlag";
import { SoccerSquadTable } from "@/components/SoccerSquadTable";
import { useSpeaker } from "@/components/i18n/LocaleProvider";
import { ARCHIVE_STALE_MS, readJson } from "@/lib/clientJson";
import { teamName } from "@/lib/soccerNames";
import { soccerTeamPath } from "@/lib/soccerPath";
import { squadPath, squadRowsPath, type SquadLabels, type SquadLine } from "@/lib/soccerSquad";
import "./soccer.css";

/** One team of the picker as the page sends it: [anchor (`squad-<code>`), slug, name, flag]. */
export type PickerTeam = [anchor: string, slug: string, name: string, flag: string | null];

const subscribe = (notify: () => void) => {
  window.addEventListener("hashchange", notify);
  return () => window.removeEventListener("hashchange", notify);
};
const hashNow = () => window.location.hash.replace(/^#/, "");

/**
 * The squads of a tournament: a grid of the teams and, under it, the squad of the one chosen, so the choice and its table are on one screen. The choice is
 * the address's fragment (`#squad-<code>`, the same address the strip under the heading and the map in its corner lead to), so a page that stays kept
 * and drawn once for everyone still has a link to each squad. A squad is fetched from its own kept address the first time its team is chosen and
 * stays here after (a few kilobytes of JSON). Each team in the grid is a real link to the squad's own page, which is what a reader without script follows.
 */
export function SquadPicker({ year, teams, labels, texts }: {
  year: number; teams: readonly PickerTeam[]; labels: SquadLabels;
  texts: { loading: string; failed: string; open: string; choose: string; aria: string };
}) {
  const { locale } = useSpeaker();
  const hash = useSyncExternalStore(subscribe, hashNow, () => "");
  const chosen = teams.find((t) => t[0] === hash) ?? null;
  const panel = useRef<HTMLDivElement>(null);
  const pressed = useRef(false);
  const slug = chosen?.[1] ?? null;

  const href = slug ? squadRowsPath(year, slug) : "";
  const { data: lines, isError, isFetching, refetch } = useQuery({
    queryKey: ["json", href, "lines"],
    queryFn: async ({ signal }) => {
      const body = await readJson<{ lines?: SquadLine[] }>(href, signal);
      if (!Array.isArray(body.lines)) throw new Error("no squad");
      return body.lines;
    },
    enabled: !!slug,
    staleTime: ARCHIVE_STALE_MS,
  });

  // An address that names a team (the strip's links, the map's jump) brings the squads into view; a press in the grid does not move the page.
  useEffect(() => {
    if (!slug) return;
    if (pressed.current) pressed.current = false;
    else panel.current?.scrollIntoView({ block: "start" });
  }, [slug]);

  function choose(e: React.MouseEvent, anchor: string) {
    if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || e.button !== 0) return;
    e.preventDefault();
    pressed.current = true;
    if (hash === anchor && isError) void refetch({ cancelRefetch: false });
    window.history.replaceState(null, "", `#${anchor}`);
    window.dispatchEvent(new HashChangeEvent("hashchange"));
  }

  const label = (t: PickerTeam) => teamName({ name: t[2], slug: t[1], flag: t[3] }, locale);
  return (
    <>
      <nav className="sqpick" aria-label={texts.aria}>
        <ul>
          {teams.map((t) => (
            <li key={t[0]}>
              <Link prefetch={false} href={squadPath(year, t[1])} aria-current={chosen === t ? "true" : undefined} onClick={(e) => choose(e, t[0])}>
                <SoccerFlag code={t[3]} />
                <span>{label(t)}</span>
              </Link>
            </li>
          ))}
        </ul>
      </nav>
      <div className="sqpanel" ref={panel} aria-live="polite">
        {chosen ? (
          <>
            <h3><SoccerFlag code={chosen[3]} name={label(chosen)} /> <Link href={soccerTeamPath(chosen[1])} prefetch={false}>{label(chosen)}</Link></h3>
            {lines ? <SoccerSquadTable lines={lines} labels={labels} /> : (
              <p className="note">
                {isError && !isFetching ? <>{texts.failed} <Link href={squadPath(year, chosen[1])} prefetch={false}>{texts.open}</Link></> : texts.loading}
              </p>
            )}
          </>
        ) : <p className="note">{texts.choose}</p>}
      </div>
    </>
  );
}
