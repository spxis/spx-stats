import type { Locale as SiteLocale } from "@/lib/locale";
import type { Messages as EnglishMessages } from "./generated/messages";

declare module "next-intl" {
  interface AppConfig {
    Locale: SiteLocale;
    Messages: EnglishMessages;
  }
}
