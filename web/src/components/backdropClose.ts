import type { MouseEvent, PointerEvent } from "react";

let pressed: EventTarget | null = null;

/**
 * For a modal <dialog>: a press on its backdrop closes it. The press must start there too, because a drag that starts inside (selecting
 * text, moving a map) and ends on the backdrop also arrives as a click whose target is the dialog.
 */
export const backdropClose = {
  onPointerDown: (e: PointerEvent<HTMLDialogElement>) => { pressed = e.target; },
  onClick: (e: MouseEvent<HTMLDialogElement>) => { if (e.target === e.currentTarget && pressed === e.currentTarget) e.currentTarget.close(); },
};
