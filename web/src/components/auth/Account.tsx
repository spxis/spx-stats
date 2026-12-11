"use client";

import { useQuery } from "@tanstack/react-query";
import Link from "@/components/Link";
import { createContext, useContext, useEffect, useSyncExternalStore, type ReactNode } from "react";
import { hasHint, setHint } from "@/lib/auth/hint";
import { LanguagePicker } from "../i18n/LanguagePicker";
import { LiveJobProgress } from "../LiveJobProgress";
import { ThemeToggle } from "../ThemeToggle";
import { SignInLink, UserMenu, type MenuUser } from "./UserMenu";

/** What /api/me answers: the signed-in reader and, for an admin, the line the admin bar shows and how many things wait for them. */
export interface Account { user: MenuUser | null; bar: string | null; waiting?: number; alerts?: number }

const NOBODY: Account = { user: null, bar: null };
const AccountContext = createContext<Account>(NOBODY);
const noSubscribe = () => () => {};

/**
 * The signed-in reader, learned in the browser so the page around it can be kept. A kept page always draws the signed-out header
 * and footer; for a browser that carries the hint cookie (lib/auth/hint.ts) the script in <head> hides those at once, and this
 * fetches /api/me and swaps in the account menu. The signed-in pages (/me, /admin, /login) are drawn per request and pass
 * `initial`, so they ask nothing.
 */
export function AccountProvider({ enabled, initial, children }: { enabled: boolean; initial?: Account; children: ReactNode }) {
  const hinted = useSyncExternalStore(noSubscribe, hasHint, () => false);
  const ask = enabled && initial === undefined && hinted;
  const { data } = useQuery({
    queryKey: ["account"],
    queryFn: async ({ signal }) => {
      const res = await fetch("/api/me", { cache: "no-store", credentials: "same-origin", signal });
      // A refused or failed answer says nothing about who is signed in. Keep the hint for a later visit.
      if (!res.ok) throw new Error(String(res.status));
      return res.json() as Promise<Account>;
    },
    enabled: ask,
    staleTime: 30_000,
    retry: 0,
  });
  const found = initial ?? (ask ? data : undefined);
  const account = initial ?? (found?.user ? found : NOBODY);

  // Signed-in pages use the latest account from the server, including a changed admin summary after an approval.
  useEffect(() => {
    if (enabled && found) setHint(found.user !== null);
  }, [enabled, found]);

  return (
    <AccountContext.Provider value={account}>
      {account.user?.admin ? <LiveJobProgress /> : null}
      {children}
    </AccountContext.Provider>
  );
}

export const useAccount = (): Account => useContext(AccountContext);

/** Top right of the header: the account menu for a signed-in reader, else the theme switch and the way in. */
export function HeaderAccount({ version, signIn }: { version: string; signIn: boolean }) {
  const { user, waiting, alerts } = useAccount();
  if (user) return <UserMenu user={user} version={version} waiting={waiting ?? 0} alerts={alerts ?? 0} />;
  return (
    <>
      <span className="anon"><ThemeToggle /></span>
      {signIn ? <span className="anon"><SignInLink /></span> : null}
    </>
  );
}

/** The language choice at the foot of the page; a signed-in reader finds it in the account menu instead. */
export function FooterLanguage() {
  const { user } = useAccount();
  return user ? <span /> : <span className="anon"><LanguagePicker /></span>;
}

/** The version in the footer: a link to the public Releases page. */
export function FooterVersion({ text }: { text: string }) {
  return <Link href="/releases">{text}</Link>;
}

/** A slim notice above the header for signed-in admins when a release waits, a drift fix is proposed or auto-approval is on Hold. */
export function AdminBar(): ReactNode {
  const { bar } = useAccount();
  if (!bar) return null;
  return (
    <div className="adminbar" role="status">
      <Link href="/admin/data">{bar}</Link>
    </div>
  );
}
