import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

/** Run in web/: pnpm test:composingenter. A Japanese input method confirms a word with Enter; a browser marks that key with isComposing, or with keyCode 229. */
const FILES = ["CompareMenu", "PlayerCompareDialog", "H2hPicker", "VenueVisits", "SearchBox"];

test("a field that acts on Enter leaves the composing Enter alone", () => {
  for (const name of FILES) {
    const source = readFileSync(join(import.meta.dirname, "..", "src", "components", `${name}.tsx`), "utf8");
    assert.ok(/nativeEvent\.isComposing/.test(source) && /keyCode [!=]== 229/.test(source), name);
  }
});
