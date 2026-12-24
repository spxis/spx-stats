import { getRequestConfig } from "next-intl/server";
import { currentLocale } from "@/lib/i18n/currentLocale";
import { MESSAGES } from "./generated/server";

/** What next-intl's server functions (its Link among them) answer with: the language of the route, or a signed-in reader's. */
export default getRequestConfig(async () => {
  const locale = await currentLocale();
  return { locale, messages: MESSAGES[locale], timeZone: "UTC" };
});
