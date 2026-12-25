import type { Metadata } from "next";
import { SignOutButton } from "@/components/auth/SignOutButton";
import { LanguagePicker } from "@/components/i18n/LanguagePicker";
import { ThemeToggle } from "@/components/ThemeToggle";
import { requireUser } from "@/lib/auth/user";
import { currentSpeaker } from "@/lib/i18n/currentLocale";

export const dynamic = "force-dynamic";
export async function generateMetadata(): Promise<Metadata> {
  const { say } = await currentSpeaker();
  return { title: say("auth.settings"), robots: { index: false, follow: false } };
}

export default async function SettingsPage() {
  const user = await requireUser("/me/settings");
  const { say } = await currentSpeaker();
  return (
    <>
      <section className="head fade">
        <h1>{say("auth.settings")}</h1>
        <p className="lede">{say("auth.settingsLede")}</p>
      </section>
      <section className="section">
        <h2>{say("auth.language")}</h2>
        <LanguagePicker />
      </section>
      <section className="section">
        <h2>{say("auth.theme")}</h2>
        <div><ThemeToggle /></div>
      </section>
      <section className="section">
        <h2>{say("auth.account")}</h2>
        <p className="note">{say("auth.signedInAs", { email: user.email })}</p>
        <SignOutButton />
      </section>
    </>
  );
}
