import { createNavigation } from "next-intl/navigation";
import { routing } from "./routing";

/** next-intl's links and router: an address of a public page (without a language) is given the reader's prefix. */
export const { Link, useRouter } = createNavigation(routing);
