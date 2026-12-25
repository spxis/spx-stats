import type { Metadata } from "next";
import Link from "next/link";
import { requireUser } from "@/lib/auth/user";
import { currentSpeaker } from "@/lib/i18n/currentLocale";

export const dynamic = "force-dynamic";
export async function generateMetadata(): Promise<Metadata> {
  const { say } = await currentSpeaker();
  return { title: say("auth.profile"), robots: { index: false, follow: false } };
}

export default async function ProfilePage() {
  const user = await requireUser("/me/profile");
  const { say } = await currentSpeaker();
  return (
    <>
      <section className="head fade">
        <h1>{say("auth.profile")}</h1>
        <p className="lede">{say("auth.profileLede")}</p>
      </section>
      <section className="section profile">
        {user.image ? (
          // eslint-disable-next-line @next/next/no-img-element -- a Google avatar URL, not ours to optimise
          <img src={user.image} alt="" width={96} height={96} referrerPolicy="no-referrer" className="profile-img" />
        ) : null}
        <dl>
          <dt>{say("auth.name")}</dt>
          <dd>{user.name ?? say("auth.notShared")}</dd>
          <dt>{say("auth.email")}</dt>
          <dd>{user.email}</dd>
          <dt>{say("auth.role")}</dt>
          <dd>{user.admin ? say("auth.admin") : say("auth.member")}</dd>
          <dt>{say("auth.signedInWith")}</dt>
          <dd>Google</dd>
        </dl>
        <p className="note"><Link href="/me/settings">{say("auth.settings")}</Link></p>
      </section>
    </>
  );
}
