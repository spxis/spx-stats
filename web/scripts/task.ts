import { spawnSync } from "node:child_process";
import { join } from "node:path";

/**
 * `pnpm task`, run in web/. `status` is a summary of every board (scripts/ticketStatus.ts); everything else is
 * `sumilabu-task` on this project's board, and `pnpm task --board <key>` on another. `pnpm task --help` lists the commands.
 */
const args = process.argv.slice(2);
if (args[0] === "status") {
  await (await import("./ticketStatus.ts")).runStatus(args.slice(1));
} else {
  process.exitCode = spawnSync(join(import.meta.dirname, "../node_modules/.bin/sumilabu-task"), ["--board", "spx-stats", ...args], { stdio: "inherit" }).status ?? 1;
}
