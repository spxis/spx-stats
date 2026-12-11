"use client";

import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";

function newClient() {
  return new QueryClient({
    defaultOptions: {
      // Let a failed offline read reach the existing error UI instead of waiting for a reconnect.
      queries: { staleTime: 3 * 60_000, refetchOnWindowFocus: false, retry: 1, networkMode: "always" },
    },
  });
}

let browserClient: QueryClient | undefined;

export function AppQueryProvider({ children }: { children: ReactNode }) {
  // Server renders get their own cache. The browser keeps one through navigation and Suspense retries.
  const client = typeof window === "undefined" ? newClient() : (browserClient ??= newClient());
  return <QueryClientProvider client={client}>{children}</QueryClientProvider>;
}
