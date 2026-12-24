import type { Metadata } from "next";
import { SOCIAL_IMAGES } from "@/lib/brandAssets";
import { DEFAULT_LOCALE, LOCALE_OG, LOCALES, localePath, type Locale } from "@/lib/locale";

/** A public page's own address in this language, and its address in each (x-default is the English one). */
export function pageAlternates(locale: Locale, path: string): NonNullable<Metadata["alternates"]> {
  const languages = Object.fromEntries([...LOCALES.map((l) => [l, localePath(l, path)]), ["x-default", localePath(DEFAULT_LOCALE, path)]]);
  return { canonical: localePath(locale, path), languages };
}

/** Title, description, the addresses (this language's is canonical) and the matching social tags. `path` is the address without a language. */
export function pageMeta(opts: { title: string; description: string; path: string; locale: Locale }): Metadata {
  const locale = LOCALE_OG[opts.locale];
  return {
    title: opts.title,
    description: opts.description,
    alternates: pageAlternates(opts.locale, opts.path),
    openGraph: { title: `${opts.title} · SPXN`, description: opts.description, url: localePath(opts.locale, opts.path), siteName: "SPXN", type: "website", locale, images: [...SOCIAL_IMAGES.openGraph] },
    twitter: { card: "summary_large_image", title: `${opts.title} · SPXN`, description: opts.description, images: [...SOCIAL_IMAGES.twitter] },
  };
}
