import { DidYouMeanLine } from "@/components/DidYouMeanLine";
import { currentSpeaker } from "@/lib/i18n/currentLocale";
import { playerSuggestion } from "@/lib/playerIndex";

/** Under "No player matches": the player's name nearest to the search, as a link to searching for it. */
export async function PlayerDidYouMean({ q }: { q: string }) {
  const word = await playerSuggestion(q).catch(() => null);
  if (!word) return null;
  const { say } = await currentSpeaker();
  return <DidYouMeanLine line={say("search.didYouMean", { name: "\u0001" })} word={word} href={`/players?q=${encodeURIComponent(word)}`} />;
}
