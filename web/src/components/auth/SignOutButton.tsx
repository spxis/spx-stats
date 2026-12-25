"use client";

import { signOut } from "next-auth/react";
import { setHint } from "@/lib/auth/hint";
import { useSpeaker } from "../i18n/LocaleProvider";

export function SignOutButton() {
  const { say } = useSpeaker();
  return (
    <button type="button" className="signin-btn" onClick={() => { setHint(false); void signOut({ callbackUrl: "/" }); }}>
      {say("auth.signOut")}
    </button>
  );
}
