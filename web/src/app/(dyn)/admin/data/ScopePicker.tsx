"use client";

import { useSpeaker } from "@/components/i18n/LocaleProvider";
import { useState } from "react";
import { SourcePicker } from "@/components/SourcePicker";
import { MAIN_FIVE } from "@/lib/liveRequest";

const CHOICES = [
  { value: "all", text: "panel.sports" },
  { value: "main5", text: "panel.mainFive" },
  { value: "league", text: "panel.oneSport" },
  { value: "day", text: "panel.today" },
  { value: "game", text: "panel.oneGame" },
] as const;

/**
 * What the scores update dialog adds to its sentence: how much to update (a sport, the main five, today's games, one game) and which sources to read.
 * Plain form fields inside the dialog's form, so they go with the confirmed request. Today's games and one game update only the unofficial live scores;
 * the other choices also run the scores update that settles the permanent record, as the request always did.
 */
export function ScopePicker() {
  const { say } = useSpeaker();
  const [pick, setPick] = useState<string>("all");
  const live = pick === "day" || pick === "game";
  return (
    <>
      <fieldset className="src-pick">
        <legend>{say("panel.update")}</legend>
        {CHOICES.map((c) => (
          <label key={c.value}><input type="radio" name="granularity" value={c.value} checked={pick === c.value} onChange={() => setPick(c.value)} /> <span>{say(c.text)}</span></label>
        ))}
        {pick === "league" || pick === "day" ? (
          <label>{say("panel.sport")} <select name="league" defaultValue="nhl">{MAIN_FIVE.map((l) => <option key={l} value={l}>{l.toUpperCase()}</option>)}</select></label>
        ) : null}
        {pick === "game" ? <label>{say("panel.gameNumber")} <input name="game" inputMode="numeric" pattern="[0-9]{1,10}" required placeholder={say("panel.gameHint")} /></label> : null}
      </fieldset>
      <p className="note">
        {live
          ? say("panel.liveOnly")
          : say("panel.liveFirst")}
      </p>
      <SourcePicker leagues={null} />
    </>
  );
}
