import { Rich } from "@/components/i18n/Rich";
import { currentSpeaker } from "@/lib/i18n/currentLocale";
import type { Metadata } from "next";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import Link from "@/components/Link";
import { devPageAllowed } from "@/lib/auth/preview";
import { currentUser } from "@/lib/auth/user";

export const dynamic = "force-dynamic";
export async function generateMetadata(): Promise<Metadata> {
  const { say } = await currentSpeaker();
  return { title: say("panel.dev"), robots: { index: false, follow: false } };
}

const ADMIN_PAGES = [
  ["/admin/people", "peopleAdmin.title"],
  ["/admin/people/review", "peopleAdmin.reviewTitle"],
  ["/admin/board", "panel.board"],
  ["/admin/releases", "releases.title"],
  ["/admin/data", "panel.dataTitle", true],
  ["/admin/ops", "ops.title", true],
  ["/admin/runs", "adminNav.runs", true],
  ["/admin/logos", "panel.logoTitle"],
  ["/admin/invites", "invite.admin.title", true],
] as const;

/** Local testing page for agents. A 404 unless `next dev` runs with SPXN_DEV_LOGIN=1 and the request names localhost (lib/auth/preview.ts, devLogin). */
export default async function DevPage() {
  if (!devPageAllowed(process.env, await headers())) notFound();
  const user = await currentUser();
  const { say } = await currentSpeaker();
  return (
    <section className="head fade">
      <h1>{say("panel.dev")}</h1>
      {user ? (
        <p className="lede">{say("panel.signedIn", { email: user.email })} {user.admin ? say("panel.fake") : null}</p>
      ) : (
        <p className="lede"><Rich text={say("panel.devSee")} parts={{ login: <Link href="/login?next=/admin/dev">{say("panel.devLogin")}</Link> }} /></p>
      )}
      <ul>
        {ADMIN_PAGES.map(([href, label, readOnly]) => (
          <li key={href}><a href={href}>{readOnly ? say("panel.readOnly", { label: say(label) }) : say(label)}</a></li>
        ))}
      </ul>
    </section>
  );
}
