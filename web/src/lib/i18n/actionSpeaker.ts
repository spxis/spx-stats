import "server-only";
import { cookies, headers } from "next/headers";
import { effectiveLocale, LOCALE_COOKIE_NAME } from "../locale";
import { speaker } from "./speaker";

/** Server actions run outside the page's route segment. */
export async function actionSpeaker() {
  const [jar, incoming] = await Promise.all([cookies(), headers()]);
  return speaker(effectiveLocale(jar.get(LOCALE_COOKIE_NAME)?.value, incoming.get("accept-language")));
}
