import type { Speaker } from "@/lib/i18n/i18n";
import { Rich } from "@/components/i18n/Rich";
import { TeamLogo } from "@/components/TeamLogo";
import { fitOf, type Fit } from "@/lib/logoFit";
import { wornYears, type SheetLogo } from "@/lib/logoSheet";
import "./logosheet.css";


function sourceOf(say: Speaker["say"], l: SheetLogo): string {
  if (l.file.startsWith("sl:")) return "SportsLogos.Net";
  if (l.file.startsWith("commons:")) return "Wikimedia Commons";
  if (l.file.startsWith("en:")) return say("panel.englishWiki");
  return say("panel.other");
}

/** The logo large on a light and a dark page, with the same logo as a circle and a table-size mark. */
function Panels({ url, fit, label }: { url: string; fit: Fit | null; label: string }) {
  return (
    <div className="lc-pair">
      <div className="lc-caption">{label}</div>
      <div className="lc-panels">
        <div className="ls-panel ls-light"><TeamLogo url={url} size={96} shape="square" fit={fit} /><TeamLogo url={url} size={48} shape="circle" fit={fit} /><TeamLogo url={url} fit={fit} /></div>
        <div className="ls-panel ls-dark"><TeamLogo url={url} size={96} shape="square" fit={fit} /><TeamLogo url={url} size={48} shape="circle" fit={fit} /><TeamLogo url={url} fit={fit} /></div>
      </div>
    </div>
  );
}

export function LogoSheet({ say, logos }: { say: Speaker["say"]; logos: SheetLogo[] }) {
  return (
    <div className="lc-grid">
      {logos.map((l) => {
        const name = l.teams[0].name;
        const fit = l.fit ? fitOf(l.fit) : null;
        const status = l.fit?.status;
        return (
          <article className={`lc-card${status === "proposed" ? " lc-wait" : ""}`} key={l.file} id={l.file.replace(/[^A-Za-z0-9_.-]+/g, "-")}>
            <header className="lc-top">
              <div>
                <h3>{name}{l.teams.length > 1 ? <span className="note"> {say("panel.more", { count: l.teams.length - 1 })}</span> : null}</h3>
                <div className="lc-meta">{l.league.toUpperCase()} &middot; {wornYears(l.from, l.to, say)}</div>
              </div>
              <span className={`ls-status ls-${status ?? "none"}`}>{status ? say(status === "proposed" ? "panel.waitingYou" : status === "approved" ? "panel.approved" : "panel.rejected") : say("panel.noFit")}</span>
            </header>
            <Panels url={l.url} fit={null} label={fit ? say("panel.now") : say("panel.shown")} />
            {fit ? <Panels url={l.url} fit={fit} label={status === "approved" ? say("panel.approvedFit") : say("panel.proposedFit")} /> : null}
            {l.fit?.note ? <p className="lc-note">{l.fit.note}</p> : null}
            {status === "proposed" ? (
              <p className="lc-ask">
                {say("panel.logoDecision", { name })}
              </p>
            ) : null}
            <dl className="lc-facts">
              <dt>{say("panel.source")}</dt><dd><a href={l.page ?? l.url} target="_blank" rel="noreferrer" title={l.file}>{sourceOf(say, l)}</a></dd>
              <dt>{say("panel.licence")}</dt><dd>{l.licence ?? say("panel.unknownPerson")}</dd>
              {l.fit ? (
                <>
                  <dt>{say("panel.fit")}</dt>
                  <dd title={say("panel.scale", { scale: l.fit.scale, x: l.fit.dx, y: l.fit.dy, bg: l.fit.bg })}>
                    {l.fit.mark_url ? <Rich text={say("panel.mark")} parts={{ file: <a href={l.fit.mark_page ?? l.fit.mark_url} target="_blank" rel="noreferrer">{say("panel.file")}</a> }} /> : l.fit.wordmark ? say("panel.wordmark") : say("panel.resized")}
                  </dd>
                </>
              ) : null}
            </dl>
          </article>
        );
      })}
    </div>
  );
}
