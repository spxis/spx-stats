/** Ticket words come from many hands: text only, line breaks kept, web addresses made links. */
export function PlainText({ children }: { children: string }) {
  return (
    <p className="bd-words">
      {children.split(/(https?:\/\/[^\s<>"]+[^\s<>".,;:!?)\]'])/).map((part, i) => (
        i % 2 ? <a key={i} href={part} rel="noreferrer noopener">{part}</a> : part
      ))}
    </p>
  );
}
