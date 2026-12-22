"use client";

import { useQuery } from "@tanstack/react-query";
import { useRouter } from "next/navigation";
import { ARCHIVE_STALE_MS } from "@/lib/clientJson";
import { useSeen } from "./useSeen";

/**
 * A drawing (an SVG file) written into the page when it comes into view, not carried in the page's HTML. Used for the road to the final: its SVG is about 17 KB,
 * and a string a page gives is sent twice (as markup and as data), so the page fetches the file instead, once, and only for a reader who scrolls to it. The box keeps
 * the drawing's shape (`ratio`, width over height) from the first byte, so nothing moves when it arrives. The drawing is written into the page, not shown as an
 * image, so it takes the page's colours, light and dark (the file carries Taisen's own stylesheet, which follows the page's light and dark); it is decorative, and the table beside it says the same (a drawing with `links`, a bracket, is not hidden from assistive technology, since its boxes are links).
 */
export function RoadArt({ src, ratio, className, links }: { src: string; ratio: number; className?: string; links?: boolean }) {
  const [box, seen] = useSeen<HTMLDivElement>("300px 0px");
  const { data: svg } = useQuery({
    queryKey: ["road-svg", src],
    queryFn: async ({ signal }) => {
      const res = await fetch(src, { signal });
      if (!res.ok) throw new Error(String(res.status));
      const text = await res.text();
      if (!text.startsWith("<svg")) throw new Error("no SVG");
      return text;
    },
    enabled: seen,
    staleTime: ARCHIVE_STALE_MS,
  });
  const router = useRouter();
  // `links`: the drawing's own links (a bracket's boxes) open the way the page's links do, in the page and not as a new load of the whole site. A click with a
  // modifier key, a middle click or a link to another site is left to the browser.
  const open = (e: React.MouseEvent) => {
    if (!links || e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    const a = (e.target as Element).closest?.("a[href]");
    const href = a?.getAttribute("href");
    if (!href || !href.startsWith("/") || href.startsWith("//") || a?.getAttribute("target")) return;
    e.preventDefault();
    router.push(href);
  };
  return (
    <div ref={box} className={className} style={{ aspectRatio: String(ratio) }} aria-hidden={links ? undefined : "true"}
      onClick={links ? open : undefined} dangerouslySetInnerHTML={svg ? { __html: svg } : undefined} />
  );
}
