import NextLink from "next/link";
import type { ComponentProps } from "react";
import { Link as IntlLink } from "@/i18n/navigation";
import { isPagePath } from "@/lib/locale";
import { queryFollowRel } from "@/lib/queryLink";

type Props = Omit<ComponentProps<typeof NextLink>, "locale">;

/**
 * next-intl's link for a public page (the address gets the reader's language), next/link for everything else, with rel=nofollow on addresses
 * the router draws from q/ (lib/queryLink.ts). Prefetch is off unless the caller turns it on (null turns Next's default on): a long table of
 * links must not pull dozens of pages for one reader. The header menu fetches on intent only (IntentLink).
 */
export default function Link({ href, rel, prefetch, ...rest }: Props) {
  const extra = queryFollowRel(href);
  const joined = [rel, extra].filter(Boolean).join(" ") || undefined;
  const Base = typeof href === "string" && isPagePath(href) ? IntlLink : NextLink;
  return <Base href={href as string} rel={joined} prefetch={prefetch === undefined ? false : prefetch} {...rest} />;
}
