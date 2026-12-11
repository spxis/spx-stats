"use client";

import { signOut } from "@/lib/auth/client";

export function SignOutButton() {
  return (
    <button type="button" className="signin-btn" onClick={() => void signOut()}>
      Sign out
    </button>
  );
}
