import { focusManager } from "@tanstack/react-query";
import { useSyncExternalStore } from "react";

const subscribe = focusManager.subscribe.bind(focusManager);

export function useVisibleTab(): boolean {
  return useSyncExternalStore(subscribe, () => focusManager.isFocused(), () => false);
}
