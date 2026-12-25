import Link from "@/components/Link";

/** "Did you mean X?" with X a link; `line` is the message with U+0001 where the name goes. */
export function DidYouMeanLine({ line, word, href, onPick }: { line: string; word: string; href: string; onPick?: () => void }) {
  const [before, after] = line.split("\u0001");
  return (
    <p className="note">
      {before}
      <Link href={href} prefetch={false} onClick={onPick ? (e) => { if (!e.metaKey && !e.ctrlKey && !e.shiftKey) { e.preventDefault(); onPick(); } } : undefined}>{word}</Link>
      {after}
    </p>
  );
}
