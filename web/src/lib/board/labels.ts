import type { Speaker } from "../i18n/i18n";
import type { PhraseKey } from "../i18n/phrases.constants";

const labels = {
  waiting: "panel.waiting", "in-progress": "panel.progress", done: "panel.done", all: "panel.all",
  open: "panel.waiting", live: "panel.progress", stale: "panel.staleHold", dropped: "panel.dropped",
  feature: "panel.feature", fix: "panel.bug", chore: "panel.chore",
  high: "panel.high", normal: "panel.normal", low: "panel.low",
  small: "panel.small", medium: "panel.medium", large: "panel.large",
} as const satisfies Record<string, PhraseKey>;

export function boardLabel(say: Speaker["say"], value: string) {
  const key = labels[value as keyof typeof labels];
  return key ? say(key) : value;
}
