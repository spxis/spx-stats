"use client";

import Link from "@/components/Link";
import { useRouter } from "next/navigation";
import { useEffect, useId, useRef, useState } from "react";
import { setHint } from "@/lib/auth/hint";
import { useSpeaker } from "../i18n/LocaleProvider";
import { LanguagePicker } from "../i18n/LanguagePicker";
import { ThemeToggle } from "../ThemeToggle";
import { focusLeft } from "../focusLeft";

export type MenuUser = { name: string | null; email: string; image: string | null; admin: boolean };

/**
 * The way in, shown to signed-out visitors when sign-in is configured. Returns to the page it was clicked on. A kept page is drawn
 * once for everyone, so the page to return to is read from the browser when the link is used, not when it is drawn.
 */
export function SignInLink() {
  const { say } = useSpeaker();
  const router = useRouter();
  return (
    <Link
      className="signin-link"
      href="/login"
      onClick={(e) => {
        const path = location.pathname;
        if (path === "/login" || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || e.button !== 0) return;
        e.preventDefault();
        router.push(`/login?next=${encodeURIComponent(path)}`);
      }}
    >
      {say("auth.signIn")}
    </Link>
  );
}

/**
 * Top-right account menu: who you are, Profile, Settings, one Admin link for admins (the tab bar of the admin shell leads to every admin page),
 * version, Sign out. `waiting` is how many things wait for the admin (pending releases, a drift fix, failed releases), from the admin summary the
 * banner reads, and `alerts` the number of open job alerts; the Admin link shows both added up: "Admin (3)".
 */
export function UserMenu({ user, version, waiting = 0, alerts = 0 }: { user: MenuUser; version: string; waiting?: number; alerts?: number }) {
  const { say } = useSpeaker();
  const [open, setOpen] = useState(false);
  const root = useRef<HTMLDivElement>(null);
  const trigger = useRef<HTMLButtonElement>(null);
  const uid = useId();

  useEffect(() => {
    if (!open) return;
    const away = (e: MouseEvent) => { if (!root.current?.contains(e.target as Node)) setOpen(false); };
    const esc = (e: KeyboardEvent) => { if (e.key === "Escape") { setOpen(false); trigger.current?.focus(); } };
    document.addEventListener("mousedown", away);
    document.addEventListener("keydown", esc);
    return () => {
      document.removeEventListener("mousedown", away);
      document.removeEventListener("keydown", esc);
    };
  }, [open]);

  const label = user.name || user.email;
  return (
    <div className="usermenu" ref={root} onBlur={(e) => { if (focusLeft(e)) setOpen(false); }}>
      <button ref={trigger} type="button" id={`${uid}-btn`} className="usermenu-btn" aria-expanded={open} aria-controls={open ? `${uid}-pop` : undefined} onClick={() => setOpen(!open)}>
        {user.image ? (
          // eslint-disable-next-line @next/next/no-img-element -- a Google avatar URL, not ours to optimise
          <img src={user.image} alt="" width={26} height={26} referrerPolicy="no-referrer" />
        ) : (
          <span className="usermenu-initial" aria-hidden="true">{label.slice(0, 1).toUpperCase()}</span>
        )}
        <span className="usermenu-name">{label}</span>
      </button>
      {open ? (
        <div className="usermenu-pop" id={`${uid}-pop`} role="group" aria-labelledby={`${uid}-btn`} onClick={(e) => { if ((e.target as HTMLElement).closest("a")) setOpen(false); }}>
          <div className="usermenu-who">
            <b>{user.name || user.email}</b>
            {user.name ? <span>{user.email}</span> : null}
          </div>
          <Link href="/me/profile">{say("auth.profile")}</Link>
          <Link href="/me/settings">{say("auth.settings")}</Link>
          <div className="usermenu-lang"><LanguagePicker /></div>
          <div className="usermenu-lang"><ThemeToggle /></div>
          {user.admin ? (
            <>
            <div className="usermenu-sec">
              <Link href="/admin">{waiting + alerts > 0 ? say("menu.adminWaiting", { count: waiting + alerts }) : say("menu.admin")}</Link>
            </div>
            </>
          ) : null}
          <div className="usermenu-sec">
            <span className="note">{say("auth.version", { version })}</span>
            {user.admin ? <Link href="/admin/board?tab=done">{say("auth.whatsNew")}</Link> : null}
          </div>
          <button type="button" onClick={() => { setHint(false); void import("next-auth/react").then(({ signOut }) => signOut({ callbackUrl: "/" })); }}>{say("auth.signOut")}</button>
        </div>
      ) : null}
    </div>
  );
}
