import { createNavigation } from "next-intl/navigation";
import { routing } from "./routing";

/** next-intl's router: an address of a public page (without a language) is given the reader's prefix. Links are components/Link.tsx. */
export const { useRouter } = createNavigation(routing);
