import type { Metadata } from "next";
import { Pager } from "@/components/Pager";
import { ReleaseList } from "@/components/ReleaseList";
import { requireAdmin } from "@/lib/auth/user";
import { currentSpeaker } from "@/lib/i18n/currentLocale";
import { SITE_RELEASES } from "@/lib/siteReleases";

export const dynamic = "force-dynamic";
export async function generateMetadata(): Promise<Metadata> {
  const { say } = await currentSpeaker();
  return { title: say("releases.title"), robots: { index: false, follow: false } };
}

const SHOWN = 50;

/** The site's own release records (lib/siteReleases.ts, the list /releases shows), for admins. No database read. */
export default async function AdminReleasesPage({ searchParams }: { searchParams: Promise<{ page?: string }> }) {
  await requireAdmin();
  const { say, dt, fmt } = await currentSpeaker();
  const pages = Math.ceil(SITE_RELEASES.length / SHOWN);
  const page = Math.min(pages, Math.max(1, Number.parseInt((await searchParams).page ?? "", 10) || 1));
  return (
    <>
      <section className="head fade">
        <h1>{say("releases.title")}</h1>
        <p className="note">{say("releases.count", { count: fmt(SITE_RELEASES.length) })} · {say("releases.english")}</p>
      </section>
      <section className="section">
        <ReleaseList rows={SITE_RELEASES.slice((page - 1) * SHOWN, page * SHOWN)} say={say} dt={dt} />
        <Pager page={page} pages={pages} href={(n) => (n > 1 ? `/admin/releases?page=${n}` : "/admin/releases")} label={say("releases.title")} say={say} fmt={fmt} />
      </section>
    </>
  );
}
