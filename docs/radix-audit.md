# Radix Primitives audit: hand-built dialogs, menus, popovers, tooltips, tabs, sliders

Step 1 of the Radix audit: a reading of `web/src` to see what Radix would fix. Nothing was installed, built or changed.

**How this was done.** Every finding comes from READING the code. No VoiceOver, no keyboard walk-through and no browser test
was run, so each "problem" is a likely one until someone tests it. Bundle sizes were not measured. `@radix-ui/*` is not a
dependency today (`web/package.json` has no Radix entry), and the styling is plain CSS classes (`app/globals.css`, `h2h.css`,
`datepicker.css`, `yearrange.css`), not Tailwind components, so a swap keeps the existing class names on Radix parts.

## What is already good (so we do not "fix" it)

- **Native `<dialog>` with `showModal()`** is used for every modal (Confirm, Live refresh, the map dialogs, the player Compare
  window). The browser already gives a focus trap, Escape, an inert page behind and a backdrop. Radix Dialog would add little.
- **Native `<input type="range">`** (season slider, minimum titles, Field player scrubber) already has keyboard, a name and
  `aria-valuetext`. A Radix Slider replaces it with divs, which is worse.
- **Disclosures** (`ChipsMore`, `CountryChips`, `FilterFold`, `VenueVisits`) use `aria-expanded` plus `aria-controls` plus
  `hidden`, which is the correct pattern and not a Radix concern (Collapsible would add nothing).
- **Tabs:** no `role="tablist"` exists. `ViewTabs` and `SegChips` are links with `aria-current` because the choice lives in the
  URL (`?view=`, `?group=`). Radix Tabs is state-based and would be the wrong tool; leave them.

## Findings by component (read from code)

### Menus and popovers

| File | Kind | Keyboard | Screen reader |
|---|---|---|---|
| `components/auth/UserMenu.tsx` | popover posing as a menu | Click opens; Escape closes (document listener) but focus is NOT returned to the button; outside `mousedown` closes; no arrow keys; Tab walks on out of it and leaves it open; focus is not moved in on open | `role="menu"` holds non-menu content (the language picker `<nav>` of buttons, the theme toggle, plain text, a "Version" span), and the items are links and one button with `role="menuitem"` but no roving focus, so the menu role promises behaviour it lacks; trigger has `aria-expanded` but no `aria-controls` |
| `components/CompareMenu.tsx` | popover (search box plus list of links) | Click opens, focus moves to the search box (rAF); ArrowDown/Up walk the links, ArrowUp from the first goes back to the box; Escape closes and returns focus; outside `pointerdown` closes; Tab out leaves it open | trigger says `aria-haspopup="true"` (means menu) but the content is a search plus links, not a menu; no `role` or name on the panel; the result count is a live region (good) |
| `components/DatePicker.tsx` | popover with a calendar grid | Rich: arrows, PageUp/Down, Shift for a year, Home/End, Escape closes and returns focus, focus moves to the current day, roving tabindex; outside `pointerdown` closes; Tab is not trapped and does not close it | `role="dialog"` with a name but no `aria-modal` (right, it is not modal); `aria-haspopup="dialog"`, `aria-expanded`, `aria-controls` present; month change is `aria-live="polite"` (good); grid roles are used with buttons inside cells |
| `components/H2hPicker.tsx` | popover with a combobox and listbox | Arrows, PageUp/Down, Enter, Escape closes and returns focus, Tab closes, ArrowDown on the trigger opens; outside click handled | trigger says `aria-haspopup="listbox"` but opens a panel holding a text box, so it should say `dialog`; the combobox, `aria-activedescendant`, `aria-selected` and a live result count are correct |
| `components/SearchBox.tsx` | combobox with listbox (inline, not a popover) | Arrows wrap, Enter, Escape, Tab closes, IME safe, outside click closes | Correct ARIA 1.2 combobox: `aria-expanded`, `aria-controls`, `aria-activedescendant`, a live result count |
| `components/ThemeToggle.tsx`, `i18n/LanguagePicker.tsx` | not popovers; they live inside `UserMenu` and the footer | native buttons | ThemeToggle: visible text changes ("Light" or "Dark") while `aria-label` stays fixed and `aria-pressed` is set, so the name probably does not contain the visible text and the state is signalled twice. LanguagePicker: a `<nav>` of buttons, `lang` set, current choice marked `aria-current` (fine) |

### Modal dialogs (all native `<dialog>`)

| File | Notes |
|---|---|
| `ConfirmAction.tsx` | Focuses Cancel, Escape and backdrop close, focus returns to the trigger, `aria-labelledby` and `aria-describedby` set. Destructive kinds could use `role="alertdialog"`. Its no-script fallback and `requestSubmit` flow depend on a native `<dialog>`. |
| `LiveRefreshDialog.tsx` | Named; no `aria-describedby`; error is `role="alert"`; "Working..." is a text change only. Fine. |
| `CountryMapDialog`, `TeamMap`, `TeamsMap`, `CityMap`, `BirthMap`, `TournamentMap`, `SeasonMap` | Seven near-copies of one pattern: `aria-label`, a Close button, backdrop click. All close on a plain `click` whose target is the dialog, so pressing inside and releasing on the backdrop (a text drag) closes it; only `SeasonMap` guards that with a pointerdown flag. `SeasonMap` also restores focus to its opener; the others rely on the browser doing it. |
| `PlayerCompareDialog.tsx` | Same pattern; the heading is an `<h2>` but the dialog is named by `aria-label` rather than `aria-labelledby`; loading and failure text use `role="status"` and `role="alert"` (good). |

### Tooltips and hover tips

| File | Notes |
|---|---|
| `HeatCard.tsx` (via `ResultHeat`, `ResultHeatDense`) | One shared card in a portal, `role="tooltip"`. Shown on hover AND focus; Escape and outside press dismiss. The squares carry the same text in `aria-label`, so a screen reader hears it from the square. No `aria-describedby`, and the card disappears when the pointer moves onto it (fails "hoverable"). |
| `Tooltip.tsx` (`useTooltip`, 21 chart components) | Pointer-only: `onMouseMove` / `onPointerMove`; no focus, no keyboard, no `role="tooltip"`, no Escape. A keyboard or screen-reader user gets nothing from the chart marks unless a table twin exists (not checked). This is the biggest keyboard gap. |
| About 220 lines with `title=` | Many are component props, not hover tips. The real ones (`<th title>` column abbreviations in `MlsTables`, `SoccerGroupTable`; `PlayerHero`; `LeagueSeasons` cells; `PositionCode`; `TrophyIcon`) use the native tip, which never shows on touch or keyboard focus. `TrophyIcon` and `PositionCode` also set `aria-label`, so a screen reader is fine. |

### Sliders

| File | Notes |
|---|---|
| `YearRange.tsx` | Three custom `role="slider"` divs (start, end, and a "move the range" bar). Full arrow, PageUp/Down, Home/End keys, `aria-valuemin/max/now/text`, names. Pointer drag with rAF throttling and a pan grip. The bar's `aria-valuemax` shifts with the span, which is odd but valid. |
| `RunningLine.tsx` | `role="slider"` on an SVG rect to scrub a chart; arrows, PageUp/Down, Home/End, Enter pins; long `aria-valuetext`. Good; a data scrubber, not a form slider. |
| `ResultHeat.tsx`, `TeamsBoard.tsx`, `FieldPlayer.tsx` | Native range inputs (see above). `TeamsBoard` pairs a `<label>` and an `<output>`. |

## Table: would Radix help, and what to do

| Component | Problems found | Would Radix fix them? | Recommendation |
|---|---|---|---|
| `UserMenu` | wrong `menu` role over mixed content, no focus in or back, no arrows, no `aria-controls`, Tab leaves it open | Popover: yes (focus in, Escape and focus return, outside and focus-out dismiss, `aria-expanded`/`controls`). NOT DropdownMenu: it holds the language picker and theme toggle | **Swap to Popover** (drop `role="menu"` and `menuitem`); removes the 14-line listener effect |
| `CompareMenu` | `aria-haspopup="true"`, no panel role or name, Tab leaves it open | Popover: yes, same set; arrow-list and search stay custom | **Swap to Popover**, after the first one proves out |
| `DatePicker` | does not close on Tab; positioning done by hand (`translateX` clamp) | Popover would add dismiss and collision handling (removes the layout effect) but the calendar keys and the phone bottom sheet stay custom | **Leave** (good keyboard already); revisit only if the phone sheet is redone |
| `H2hPicker` | wrong `aria-haspopup="listbox"` | Popover would fix the trigger semantics; the combobox stays custom (Radix has none) | **Not worth it**: one attribute fix (`dialog`) does it |
| `SearchBox` | none found | no combobox in Radix | **Leave** |
| `ConfirmAction`, `LiveRefreshDialog` | none significant | Dialog adds a portal, scroll lock and focus scope the native element already has; breaks the no-script design | **Leave** |
| Seven map dialogs plus `PlayerCompareDialog` | drag-out backdrop close; no shared component | Dialog would not remove the duplication by itself | **Not worth it**; fix the backdrop guard and merge into one small shared dialog without Radix |
| `HeatCard` | not hoverable; no `describedby` | Radix Tooltip needs one Trigger per square (hundreds), and the shared card is a deliberate cost saver | **Leave** |
| `useTooltip` charts (21) | pointer-only | Radix Tooltip is anchored to a trigger, not a pointer inside a chart | **Not worth it**; a separate task: make chart marks focusable and show the tip on focus |
| `title=` hover tips | no touch or keyboard | Tooltip would fix `<th>` abbreviations, but 30 or more instances each need a Root and Trigger | **Not worth it**; use `<abbr>` or visible text for the column heads |
| `YearRange` | none significant | Slider supports two thumbs and `minStepsBetweenThumbs`, but not the pan bar or the grip logic, which are the point | **Leave** |
| `RunningLine`, native range inputs | none | no | **Leave** |
| `ThemeToggle` | name/label mismatch, double state | not in the Radix set (Toggle is a different package) | **Not worth it**; fix the label in place |
| Tabs (`ViewTabs`, `SegChips`) | none; URL-driven links | Radix Tabs is state-driven and would lose the shared, crawlable URL | **Leave** |

## Weighing

- **Same look:** all current styling is global classes (`.usermenu-pop`, `.pickpop`, `.dp-pop`). Radix parts accept `className`,
  so the look is kept, but the hand-set `position: absolute; right: 0; top: calc(100% + 6px)` must go because Radix positions
  with its own wrapper (floating-ui). The `--z-pop` layer token must be put on the content.
- **Code removed:** small. About 15 lines per popover (outside-click effect, Escape handler, focus return). The arrow-key and
  search logic stays. This is a correctness gain, not a size gain.
- **Client weight:** adds a runtime (presence, dismissable layer, focus scope, popper). Not measured; measure the first swap
  with the bundle analyzer, and keep the Radix parts in a client island that signed-out visitors never load.
- **Kept pages stay static:** a closed Popover renders only its trigger (the content mounts on open), so the server HTML is
  the same button. Radix adds an id from `useId` and `data-state` on the trigger, which hydrates cleanly. Nothing reads
  `searchParams` or `cookies()`. `pnpm test:routing`, `test:pagescripts` and `test:weight` must still pass.
- **Menu with non-menu content is a Popover:** `UserMenu` holds a language picker and a theme toggle, so DropdownMenu
  (which expects only items) is wrong for it.
- **Peer range:** confirm the chosen `@radix-ui/*` versions list React 19 in their peers before installing.

## First swap to try

**`components/auth/UserMenu.tsx` to `@radix-ui/react-popover`.**

- **Why this one:** it has the worst reading-time problems (a `menu` role that its content does not honour, no focus handling,
  Escape without focus return, Tab leaving it open), it is a single 95-line file, and only signed-in visitors load it, so
  risk to anonymous kept pages is nil. It also tests the pattern for `CompareMenu` next.
- **Shape:** `Popover.Root` controlled by the existing `open` state (so a link click can still close it),
  `Popover.Trigger asChild` on the current button (keeps `.usermenu-btn`), `Popover.Content align="end" sideOffset={6}` with
  `className="usermenu-pop"`, no `role="menu"` or `menuitem`. Optional `Portal`; without it the content stays inside `.usermenu`.
- **Risks:**
  1. Positioning: the `.usermenu-pop` absolute rules conflict with Radix's fixed wrapper; the width (`min-width: 240px`,
     `max-width: calc(100vw - 32px)`) and the `--z-pop` layer must be re-checked on a phone.
  2. Dropping `role="menu"` changes what a screen reader announces; it needs a quick VoiceOver pass, which has not been done.
  3. `LanguagePicker` reloads the page and `Sign out` runs a dynamic import; both must still work when the popover closes
     itself (outside-focus dismiss) at the same moment.
  4. Radix returns focus to the trigger on close; after a link click that navigates, check focus does not jump oddly.
  5. Weight: check the added kilobytes of the account island against the page-script budget (`pnpm test:pagescripts`).
- **Cheaper alternative to compare against:** the same fixes by hand (remove the menu roles, add `aria-controls`, move focus
  in on open, return it on Escape, close on focus-out) is about 10 lines and adds no dependency. If the measured Radix weight
  is more than a few kilobytes, prefer this.

## Step 2: fixed by hand (no Radix)

The `UserMenu`, `CompareMenu`, `H2hPicker`, `ThemeToggle` and backdrop findings above were checked in a browser and fixed without a
new dependency: `components/backdropClose.ts` and `components/focusLeft.ts` are the shared parts. `pnpm test:keyboard` covers them.

