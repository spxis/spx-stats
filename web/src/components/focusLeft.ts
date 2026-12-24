import type { FocusEvent } from "react";

/**
 * For a popover's onBlur: the focus moved to something outside it, as Tab does. Not true for a press on the popover's own text, which
 * moves the focus nowhere or to an ancestor that can hold it (<main>).
 */
export function focusLeft({ currentTarget, relatedTarget }: FocusEvent): boolean {
  return !!relatedTarget && !currentTarget.contains(relatedTarget) && !relatedTarget.contains(currentTarget);
}
