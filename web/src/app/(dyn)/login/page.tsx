import type { Metadata } from "next";
import { headers } from "next/headers";
import { notFound, redirect } from "next/navigation";
import { SignInButton } from "@/components/auth/SignInButton";
import { authEnabled, googleConfigured } from "@/lib/auth/config";
import { loopbackRequest, previewSignInEnabled } from "@/lib/auth/preview";
import { safeDestination } from "@/lib/auth/redirect";
import { currentUser } from "@/lib/auth/user";
import { currentSpeaker } from "@/lib/i18n/currentLocale";
import { siteClosed } from "@/lib/invite/rules";

export const dynamic = "force-dynamic";
export async function generateMetadata(): Promise<Metadata> {
  const { say } = await currentSpeaker();
  return { title: say("auth.signIn"), robots: { index: false, follow: false } };
}

export default async function LoginPage({ searchParams }: { searchParams: Promise<{ next?: string; error?: string }> }) {
  if (!authEnabled()) notFound();
  const { next, error } = await searchParams;
  const destination = safeDestination(next);
  // While the site is closed (lib/invite/rules.ts) the one place to sign in is the invite page, which also tells a refused account why.
  if (siteClosed(process.env)) redirect(`/invite-only?next=${encodeURIComponent(destination)}${error ? "&error=denied" : ""}`);
  if (await currentUser()) redirect(destination);
  // Only the DS1 preview, and only for a request sent to a loopback host, offers the sign-in that needs no Google client.
  const preview = previewSignInEnabled(process.env) && loopbackRequest(await headers());
  const google = googleConfigured();
  const { say } = await currentSpeaker();
  return (
    <section className="head fade">
      <h1>{say("auth.signIn")}</h1>
      <p className="lede">{say("auth.loginLede")}</p>
      {error ? <p className="note" role="alert">{say("auth.loginError")}</p> : null}
      <SignInButton next={destination} google={google || !preview} preview={preview} />
    </section>
  );
}
