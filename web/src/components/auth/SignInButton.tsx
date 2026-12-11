"use client";

import { useState } from "react";
import { setProbed } from "@/lib/auth/hint";

/**
 * Starts Google sign-in, or signs in through the loopback-only preview endpoint.
 */
export function SignInButton({ next, google = true, preview = false }: { next: string; google?: boolean; preview?: boolean }) {
  const [busy, setBusy] = useState<"google" | "preview" | null>(null);
  const start = async (provider: "google" | "preview") => {
    setBusy(provider);
    setProbed(false);
    try {
      if (provider === "preview") {
        const response = await fetch("/api/auth/sign-in/preview", { method: "POST" });
        if (response.ok) {
          location.assign(next);
          return;
        }
      } else {
        const { authClient } = await import("@/lib/auth/client");
        const { error } = await authClient.signIn.social({ provider: "google", callbackURL: next });
        if (!error) return;
      }
    } catch { /* let the reader try again */ }
    setBusy(null);
  };
  return (
    <div className="signin-choices">
      {google ? (
        <button type="button" className="signin-btn" disabled={busy !== null} onClick={() => start("google")}>
          {busy === "google" ? "Opening Google…" : "Continue with Google"}
        </button>
      ) : null}
      {preview ? (
        <button type="button" className="signin-btn" disabled={busy !== null} onClick={() => start("preview")}>
          {busy === "preview" ? "Signing in…" : "Sign in (this Mac)"}
        </button>
      ) : null}
    </div>
  );
}
