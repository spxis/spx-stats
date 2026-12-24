// Prints the site's message catalogues as plain text JSON: { en: {...}, fr: {...}, ... }, one per folder of web/messages,
// a plural as its `.one` and `.other`. Read-only. Run by batch.py (node runs .ts directly, 22.18 or newer).
import { readdirSync } from "node:fs";
import { MESSAGES_DIR, plainCatalogue } from "../../web/scripts/i18n-messages.ts";

const languages = readdirSync(MESSAGES_DIR, { withFileTypes: true }).filter((e) => e.isDirectory()).map((e) => e.name);
process.stdout.write(JSON.stringify(Object.fromEntries(languages.map((l) => [l, plainCatalogue(l)]))));
