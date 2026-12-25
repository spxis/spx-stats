"use client";

import NextLink from "next/link";
import { useLocale } from "next-intl";
import type { ComponentProps } from "react";
import { localePath } from "@/lib/locale";
import { queryFollowRel } from "@/lib/queryLink";

type Props = Omit<ComponentProps<typeof NextLink>, "locale">;

/**
 * next/link that gives the address of a public page the reader's language, with rel=nofollow on addresses the router draws from q/
 * (lib/queryLink.ts). Prefetch is off unless the caller turns it on (null turns Next's default on): a long table of links must not pull
 * dozens of pages for one reader. The header menu fetches on intent only (IntentLink). A Client Component, not next-intl's Link: that one
 * writes its settings beside every link into a server-rendered page, and a long table is a few hundred links.
 */
export default function Link({ href, rel, prefetch, ...rest }: Props) {
  const locale = useLocale();
  const extra = queryFollowRel(href);
  const joined = [rel, extra].filter(Boolean).join(" ") || undefined;
  return <NextLink href={typeof href === "string" ? localePath(locale, href) : href} rel={joined} prefetch={prefetch === undefined ? false : prefetch} {...rest} />;
}
