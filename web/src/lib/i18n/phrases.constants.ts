/**
 * The words of the site are in web/messages/<language>/<topic>.json, in ICU message format, with English as the source. These are the keys of
 * the English files, so a key that does not exist is a type error. `pnpm i18n` (and every install, dev and build) writes them.
 *
 * Proper names are not messages: team, player and venue names, league codes (NHL, NBA, MLB, NFL, CFL) and official award names are shown as
 * the data gives them.
 */
export type { PhraseKey, PluralBase } from "../../i18n/generated/keys.ts";
