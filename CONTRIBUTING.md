# Contributing

Thanks for helping. This is a guild tool with real data in production, so the rules are about keeping that safe and keeping changes easy to review. Read `ARCHITECTURE.md` for how the code is laid out.

## Set up

Use the Node.js version given in the README.

```bash
npm install
npm ci --prefix functions --ignore-scripts
cp .env.example .env.local   # then fill in your own Firebase values
npm run dev
```

Prefer `npm run dev:emulator` for local work: Auth, Firestore, Functions and Cloud Storage run against `demo-intrepid` without billing. For cloud development use your **own** Firebase project with Email/Password sign-in, Firestore, rules, Functions and your own `VITE_GUILD_ID`. Cloud Functions requires the Blaze plan; Spark no longer supports the complete sign-up/availability write flow. Follow "Firebase project setup" in the README. Never point `.env.local` at the production project, and never commit `.env.local`.

Awards and raids cannot be deleted from the app (unavailable dates can only be removed by their owner), so test on your own project and not on the live guild.

## Before you open a pull request

### Readiness completion review (MEMBER-016)

Use the local emulators with invented accounts. A member completing all nine checks must see **Pending Leader Review**, not Raid Ready. Leadership Overview > **Readiness Reviews** lists pending characters alongside **Character Requests**. Guild Leaders expand a character inline to inspect the submitted checklist, approve it, or request changes with a reason; no popup is used. Check rejection/resubmission, partial saves, unchecking an approved step, main/alt independence and stale concurrent edits/reviews. Collapse and reopen a changed review to inspect the latest submission. Verify an expanded inline review does not lock page scrolling. Existing version-1 ready characters stay ready until progress changes; do not migrate them or rewrite historical snapshots. Level-60 characters remain team-eligible while pending, with an unready warning. Members and Raid Leaders cannot approve or reject readiness, Raid Leaders cannot edit someone else's checklist, and VIEW AS cannot submit or review. Readiness, Character Requests and Leadership Overview buttons and headings use Title Case.

Guild Roster's standard view keeps readiness status and progress visible for all guild roles. Members, Raid Leaders and VIEW AS see read-only status; Guild Leaders retain checklist editing. On narrower screens, scroll the roster table horizontally to reach Raid Readiness. Approval and rejection stay in Leadership Overview.

Run `npm run build`, `npm run lint`, `npm run test:unit` and `npm run test:rules`. Before a PR or deployment the maintainer tests locally. On a separately approved deployment, deploy Functions, then Firestore rules, then Hosting; refresh open clients. No new indexes or data migration are required.

### First-raid rehearsal (OPS-002)

Preparation is not a completed rehearsal. Record the date, tested commit, environment, role, results and any failure or follow-up without real character names or credentials in the public repository. The maintainer prefers to defer the remaining Firebase checks and observe actual production use rather than set up a separate test project. This accepts the risk that deployed scheduler delivery and a populated capture remain unverified until observed; it does not mark them passed. Do not seed, create test raids, submit responses, record loot or induce failures in the production guild for testing. Any active production rehearsal needs a separately agreed safe plan.

**Local results, 2026-11-11:** at application commit `635f8bf` in isolated `demo-intrepid` emulators with invented data:

- **Passed:** 77 snapshot worker and Firestore rules tests covering timing, publication, failure and access. These invoke the worker directly, not Cloud Scheduler.
- **Passed:** an actual Member account signed up an alt and saw read-only scheduled groups; a Raid Leader assigned that alt to the 10-player bench. The saved response, separate 20-player lineup and standing assignment were checked. A Member's direct placement call and a started-raid sign-up were denied.
- **Passed:** an unavailable date forced Absent, cleared the member's scheduled positions and blocked Accept; removing the date left Absent intact.
- **Passed:** a Guild Leader recorded a manual award without a priority list and moved it to another recipient. The create and edit audit entries existed, and no priority snapshots were fabricated.
- **Not run:** actual Cloud Scheduler delivery, a populated timed capture in the UI, the complete role/failure matrix and a spreadsheet-recovery exercise. No production data was changed.

1. **Preflight:** for any further isolated test, verify the chosen project is not production and note its project ID and time zone. Use actual Guild Leader, Raid Leader and Member test accounts, not VIEW AS as a substitute for authorization checks. For a separate cloud test, confirm that project's scheduler and required indexes are ready. Keep OPS-001's billing-alert and one-time absence-sync checks separate and unverified until the maintainer confirms them.
2. **Before start:** create a scheduled raid in the test project with a future Eastern start time, at least one configured zone and a working roster. Make representative main/alt sign-ups, an unavailable date and a leader placement or bench change. Compare the saved member responses and independent size-specific working lineups; confirm unauthorized roles cannot edit them. Do not change the raid's date or time after it starts: the existing rules still permit this and it can invalidate the capture; proposed issue #183 is not yet a deployed fix.
3. **At start:** observe Cloud Scheduler during an actual raid when the maintainer chooses, and record the scheduled start, scheduler invocation and actual publication time without publishing private details. Check Raid History > Audit Info for a **Complete** immutable snapshot of the expected raid, lineups, benches, invitations, responses and character details. The current five-minute sweep normally captures two to seven minutes after start, not exactly at the start; investigate missing, delayed or failed capture rather than inventing a snapshot. Post-start sign-up/placement refusal and snapshot immutability remain separate checks; do not make test changes to production data. The local emulator does not emulate Cloud Scheduler, so worker tests alone cannot establish actual scheduled delivery.
4. **Failure and permissions:** in the disposable test environment, check cancelled and missing/invalid-working-roster cases, the visible **Failed** or **In progress** state, and that members can read the permitted status but cannot write snapshot records. A terminal failed capture has no leader retry action today; do not remove or edit production snapshot data. Capture logs privately and distinguish a worker test from an observed scheduler run.
5. **Loot fallback:** rehearse deployed Record loot without a priority list and its audited correction in the test project. If the app cannot be used on raid night, record awards in a private spreadsheet with the original Eastern raid date, recipient, item and decision. The proposed columns and invented sample are in [the import design](docs/design/award-import.md); the maintainer has not approved the proposed columns and the importer is not built, so do not claim upload/recovery is available or fabricate priority snapshots. Validate the recovery upload separately when it exists.
6. **Results:** note pass/fail/not run for every role, test case and environment, including scheduler delivery, real-role authorization, capture timing and failure visibility. Record unresolved blockers for the first raid; do not mark OPS-002 complete from a checklist or emulator tests alone.

### Scheduled-raid local review (RAID-011)

Run `npm run dev:emulator` with JDK 21 and existing root/Functions dependencies. It starts only the `demo-intrepid` emulators and Vite at localhost:5173, then seeds invented data. Never run the seeder against a cloud project or a review instance already containing changes; it refuses non-review emulator hosts and does not clear existing data. Stop the previous review instance before starting a fresh one. Unit/rules tests must use their own emulator ports, not the review Firestore at 18080.

Sign in with `leader@example.test` (Guild Leader), `raider@example.test` (Raid Leader), `member@example.test` (Member), `reserve@example.test` (unassigned ready main), or `firstmain@example.test` (unlinked Member); each uses the invented local password `password123`. The seed has independent 10-player assignments, empty 20/40 teams, a ready main/alt pair, an alt whose main is unready, unready assigned characters, a ready unassigned reserve, and scheduled/legacy/cancelled/started raid examples. No production names or data are copied. The old UX-001 comparison panel has been discarded, not shipped.

Review Raid Teams at all three sizes (larger teams start empty), then open **Test raid night** from Dashboard or Raid Calendar and **View scheduled roster**. Check leader moves/bench/unassignment, independent sizes, unchanged standing teams, alt mismatch resolution, main-ready invitations and readiness-loss flags. As a Member check full read-only visibility, signup character changes, Absent clearing positions and unavailable-date enforcement. Test late explicit leader placement with its acknowledgment, cancellation/start refusal and a narrow viewport in both themes. New raids copy standing teams atomically; older raids require explicit one-time initialization after saving a start time.

For RAID-022, as a Guild Leader add a team with a chosen color at each size and assign eligible characters. Choosing a palette color closes the picker and shows the selected name and swatch; Other accepts a custom hex color with Use. Created teams appear under their size in Raid team names, not in the creation section. Save settings saves all edited team names with the other settings, while Reset restores their saved values; a blank team name prevents saving. Colors are preserved, with color selection available only when creating a team. Team renames and general settings use separate requests: if saving fails, the error warns that some changes may already be saved, retains outstanding drafts and allows retry. Check the per-size limit includes the original teams, concurrent attempts cannot exceed it, and a Raid Leader or Member cannot create or edit teams directly or through VIEW AS. Confirm the pre-seeded upcoming raid gains empty teams atomically without losing positions, a newly scheduled raid copies standing assignments, and team names/colors and coverage appear on the standing and scheduled cards. A malformed working roster or more than 400 future-dated raids must cause creation to fail without partial changes. Rename a team and confirm the scheduled roster keeps its earlier name and color. The local emulator does not verify deployed trigger or scheduler delivery; also run the snapshot worker tests and verify older saved snapshots remain readable.

Use **Scheduled Raids** for management: open a raid's row, then use the shared Raid Teams-style available roster, team cards and assigned bench. Test drag/drop and keyboard add/move/remove controls; confirm changes appear live in another sign-up roster window and never affect standing teams or another raid. The size/filter controls sit at the right of the action row and wrap on narrow screens. Empty role sections collapse automatically and reopen when populated; manual toggles remain available. Coverage results have a consistent separate row in both tabs. Guild/Raid Leaders see red ! buttons for character review warnings and editing/initialization controls; verify the warning popovers by tap, keyboard and Escape in both themes. Members see read-only cards and response summaries, without review-warning buttons. The popup is read-only and hides review details for everyone. Check its **Open Scheduled Raids** link preserves the selected raid, switching raids does not retain another raid's responses, and started/cancelled raids cannot be edited. This hides derived review details, not the underlying shared readiness/roster documents. Check actual Guild Leader, Raid Leader and Member sign-ins as well as VIEW AS.

Team cards in both Raid Teams and Scheduled Raids display assigned characters by their saved role: Tank, Healer, Ranged (including Hunters), then Melee, alphabetically within each role. Check subtle gaps/dividers between populated groups, without added headings, in both themes and on narrow screens. This is display-only: moves/removals must still target the correct character and never reorder saved scheduled placements.

Scheduled team response totals use compact colored icon/count badges in the workbench and sign-up roster. In workbench cards, responses share the role-count row on the right and wrap together onto the next row when space is insufficient. Check Accepted, Tentative, Absent and Not Responded at zero and nonzero counts; Late and voluntary Bench appear only when nonzero. Each badge has a full accessible status/count label. Counts and individual response controls remain unchanged.

In Scheduled Raids, available-roster warnings and assigned-bench move controls align immediately before the response, with the warning before the move control when both are present. Narrow pool cards with move dropdowns place controls and response together below the identity; cards without move dropdowns retain the compact identity/response row. Verify long names, both controls, popover keyboard/Escape, bench moves, busy/closed states and actual Member read-only visibility; standing Raid Teams cards retain their layout.

**Signups and Groups tabs (RAID-018).** Open a raid's row as a Member and as a Guild or Raid Leader: a Member lands on **Signups**, a leader on **Groups**. Signups puts Accept responses in Tanks, Healers, Ranged and Melee columns with class sub-groups and counts, then Bench, Tentative, Late, Absent and Not responded; check an alt sign-up, unavailable dates (shown as Absent) and a raid with no responses. Groups must behave exactly as before. Use only the keyboard on the tabs (Tab reaches the selected tab only; the arrows, Home and End switch). In the browser's network panel, count the Firestore `addTarget` messages when the row opens (one for the sign-ups, one for the planning document) and confirm that switching tabs adds none. Check light, dark, 375px and 320px: nothing scrolls sideways and each tab is at least 44px.

RAID-001 captures automatic immutable start snapshots with a server-side schedule every five minutes (RAID-014's first step; daily at 9:00 PM Eastern before), a few minutes after each raid's start. The local `npm run dev:emulator` workflow does not emulate Cloud Scheduler; snapshot worker tests invoke the sweep directly against Firestore Emulator and verify its retry, lifecycle, publication and failure behavior. This does not verify deployed scheduled delivery. Do not present an unfinished/failed capture or a read-only working roster as a historical snapshot. Discord reminders, bench-ready confirmation and attendance calculations remain out of scope. See the data contract and Raid History read path in `ARCHITECTURE.md`.

Snapshot capture accepts older raids with an omitted `time` as 21:00 Eastern, matching the app contract; `startsAt` remains authoritative. Explicit invalid times still fail. This does not reconstruct missing working rosters or migrate historical mock raids.

### Zone pictures on My dashboard (RAID-017)

As a Member, open **My dashboard** with upcoming raids that have 1, 2, 3 and 10 zones, a zone with no picture (it shows its color), and a raid with no zones listed (a single tint). Each of the (up to five) raids shows a strip above its details; check that the sign-up button, its Accepted, Absent and closed states, the "You marked unavailable" and Cancelled tags and **View on calendar** work as before, that the text never sits on a picture, and that the strip is 40px tall in light and dark and at 375px and 320px with no sideways scroll.

### Started and failed starting snapshots (RAID-015)

Seed one raid in each state: a complete starting snapshot, one still capturing with records missing, one that failed after writing some records, and one that failed before writing anything (only its small failed record). As a Member, a Raid Leader and a Guild Leader, open **Raid History > Audit Info**: every entry has a Complete, In progress or Failed chip; a started or failed one has the banner ("Starting snapshot in progress: this list may be incomplete" with "n of m records written", or "Starting snapshot failed" with plain words and the code in small text, never a server message); a lineup that was not written is its own entry and never an empty team; characters and responses not written are counted under the table; a complete snapshot shows exactly as before. **Refresh snapshots** reads them again. Check light and dark, 375px and 320px with no sideways scroll, and that a signed-in account with no role sees none of it.

### Snapshot deployment prerequisites

After explicit deployment approval, run `npm run release -- --deploy` in an interactive terminal. The release deploys `firestore:indexes` before Functions, then stops at a readiness checkpoint. In the target project's Firebase console, Firestore > Indexes, verify both composite indexes (`auditLog`: `targetType`/`at`; `raidSnapshotJobs`: `state`/`nextAttemptAt`) and the single-field ascending **collection-group** index on `raids.startsAt` have finished building and are ready. Collection-scoped indexes alone are insufficient. Preserve the existing collection-scoped field indexes.

Type `indexes-ready` only after that verification. Failed, missing or still-building indexes must not be acknowledged. Noninteractive runs or any other response stop before Functions deploy; rerun after resolving the problem. Index deployment success does not mean backfill is finished. The default `npm run release` remains read-only and never prompts. Direct service deployments must follow the same index-first/readiness order. Emulator tests do not validate production index provisioning or Scheduler delivery; verify both after the approved deployment.

### Showing and hiding raids and absences (UX-007)

On **Guild Calendar**, use the **Show:** buttons in the heading row as a Guild Leader, a Raid Leader and a Member. Turn Raids off, Absences off and then both off: the grid keeps its month, weekdays and day numbers, one line says both are hidden, the heading and footer counts do not change, and a day's accessible name lists only what is shown. With Absences off, add, edit and remove a range (the sidebar list and the dialog still show it). Open the calendar from **Leadership Overview** and from a raid in **Scheduled Raids** with Raids off and check that Raids turn on. A reload shows both again; nothing is stored.

### Editing unavailable dates (MEMBER-005)

The edit dialog also provides **Delete absence**, using the existing owner-only removal callable. Check that it closes on success, reports failures inline, remains disabled while busy or after external deletion, and does not appear in the add dialog. Deletion retains Absent responses and never restores placements; unsaved date-field changes do not alter which saved entry is deleted.

Use an invented Member account to add a range, then use the pencil beside it in **My dashboard > Upcoming absences** and **Guild Calendar > Your date ranges**, or click the owned entry directly on a calendar day. All open the same prefilled dialog, whose body text matches the raid sign-up dialog. Check calendar entry activation by keyboard as well as click, cancel, invalid/reversed dates, saving, narrow screens and both themes. Other members' calendar entries stay read-only; leaders cannot edit another account's ranges. Busy state must disable saving and calendar edit buttons; a deleted entry must show an error rather than recreate it. The visible calendar name is Guild Calendar; retain the internal `afk` tab ID and data names.

Move, shrink and expand a range across future raids, including another overlapping unavailable entry. Previously covered raids retain Absent; newly covered raids become Absent and lose that account's main/alt scheduled placements. Once no unavailable entry overlaps, the member may explicitly change their response; old placements are never restored. Started/cancelled raids and published snapshots remain unchanged. Server tests cover authorization, ranges, concurrency and transactional rollback. Deploy the `updateUnavailableDates` Function before Hosting after explicit release approval; existing add/remove clients remain compatible. No data migration is required.

### Raid categories and Mark Complete (RAID-019)

Seed invented raids in each category: one still to come, one started under 5 hours ago, one marked complete, one cancelled before and one after its start, one started more than 5 hours ago, one with no saved start time, one with a published start snapshot and one whose capture failed, plus a few hundred older ones. In **Raid History > All raids** check each raid's category, newest first, the category counts and filter, the month filter and Show more; **Audit Info** must show the published snapshot exactly as before and not the failed one. In **Scheduled Raids**, as a Guild Leader and as a Raid Leader, open the started raid and press **Mark complete** (the chip says Complete, and Raid History follows), then **Undo complete**. There is no button before the start, on a cancelled raid, for a Member or in a VIEW AS Member preview. Moving a complete raid to a later start in Edit Raid puts it back to Scheduled. Check both themes at 375px and 320px.

Phase filter: with no phase start dates, the **Phase** filter in All raids is disabled and says why. As a Guild Leader, in **Settings > Loot phases > Start dates**, set dates (leave the first phase without one, date a finished phase and the current one): a date after today, before an earlier phase or after a later one is refused with a reason, and each change is in the Log. All raids then shows each phase's raids by date (a phase's start day belongs to it, the day before to the phase before) and every raid under All phases. Start a phase and check today's date is recorded; reopen it and check that date is gone.

**Signups and Groups tabs (RAID-018).** Open a raid's row as a Member and as a Guild or Raid Leader: a Member lands on **Signups**, a leader on **Groups**. Signups puts Accept responses in Tanks, Healers, Ranged and Melee columns with class sub-groups and counts, then Bench, Tentative, Late, Absent and Not responded; check an alt sign-up, unavailable dates (shown as Absent) and a raid with no responses. Groups must behave exactly as before. Use only the keyboard on the tabs (Tab reaches the selected tab only; the arrows, Home and End switch). In the browser's network panel, count the Firestore `addTarget` messages when the row opens (one for the sign-ups, one for the planning document) and confirm that switching tabs adds none. Check light, dark, 375px and 320px: nothing scrolls sideways and each tab is at least 44px.

### Fixing a recent award (LOOT-014)

In the local emulator, give the current phase more than 30 invented awards (most from **Record loot**, some from a priority list, one removed with a reason, one corrected) and put one in a finished phase. As a Guild Leader and as a Raid Leader, **Recent awards** beside Record loot opens **Recently recorded** with the current phase's awards only: newest raid night first, then the latest entered, 30 rows and then **Show 30 more**. The removed award is struck through, with its reason and no Fix. Fix a Record loot award: the choice is the roster; move it, then remove another with a reason, and check that each award and its Log entry match what the x on a priority line writes. The x on an unlocked priority line still opens the same dialog, with the people on the list first. As a Member, as a Guild Leader in VIEW AS Member, and while looking at a finished phase, there is no Recent awards button. Check light and dark, and a 375px window: the heading buttons wrap and the rows fit without sideways scrolling.

### Recording attendance (RAID-005)

Seed invented raids: one started with a complete starting snapshot that has someone placed, someone placed who signed up Late, someone placed on an alt, someone on a lineup's bench, a Bench (voluntary) sign-up, an Absent sign-up, an Accept and a Tentative that were not placed, someone invited who did not respond and an unlinked character placed; one started whose capture failed; one cancelled after its start; and one still to come. As a Guild Leader and as a Raid Leader, open **Raid History > Attendance** (after All raids): the two started raids are listed newest first, each **Not recorded**, and the cancelled raid and the one to come are not.

- Open the complete one: the list is prefilled in the plan's order (In; Late with no step; Bench (guild) for the lineup bench and for the Accept and Tentative not placed; Bench (self); Absent, scheduled; Absent, last-minute for no response), the alt is under its main's account, the unlinked character is its own row, and rows are grouped Tank, Healer, Melee, Ranged, then no role, with a count for each category. **Save attendance** stays disabled while the Late row has no step and the editor says so; the line about bench rows not ticked counts them and changes as you tick. Add someone from the roster (they come in as In), pick the step, save: the list says **Recorded**, the record shows each row's category in words with its color, and History says Recorded by you.
- **Edit attendance**: with nothing changed, Save correction is disabled. Change one row (In to Late, 15 to 60 minutes), tick ready on a bench row, give a reason, save: History shows Corrected by you, when, the reason, and one line per person ("Name: In → Late ½"). Open the same raid as another leader in a second window, save there first, then try to save in the first: it refuses and says the list is out of date.
- **A night with several raids.** Seed a started raid with a 40 and a 20 whose lineups have one team in the 40 and two in the 20, somebody in the 40 and a 20, somebody only in a 20, a bench for the 20s and an invited person with no place. Opening it shows a button for each raid, the 40 first, each Not recorded. The person with no place is in the 40's list only, the 20s' bench is in both 20s' lists, and nobody who is only in a 20 is in the 40's. Change a row and press another raid's button: it asks first, and pressing the open one does nothing. Save the 40: its button and the list say so, and the 20s are still Not recorded. Save both 20s with the same person on the bench of each: the Grid has three columns and counts that bench once. A record seeded with the raid's id alone (a whole night's) still opens, is corrected and is one column. With a lineup document that cannot be read, **Record without teams** offers one raid per size.
- Open the failed one: the list starts empty and says the snapshot failed; add people and save. Rename a recorded raid (Guild Calendar, Edit Raid): its record says it was recorded under the old name, and a correction brings the name up to date and lists it in History.
- As a Member, and as a Guild Leader in VIEW AS Member, there is no Attendance button and Raid History opens on All raids; in the browser's network panel, no `attendance` or `attendanceLog` target is added. Back as the Guild Leader, Attendance returns. As a leader, count the listen targets: opening Attendance adds one (the records of the raids shown), opening a raid four (two for its records, one for its lineups, one for the history of a recorded one), and recording reads that raid's snapshot only.
- Check light and dark at 375px and 320px: nothing scrolls sideways, every control fits, and every category reads in words, not color alone.

```bash
npm run build
npm run lint
npm run test:unit
```

If you changed `firestore.rules` or `storage.rules`, also run `npm run test:rules` (see "Testing the Firestore rules" below).

Then click through every tab as each role (use VIEW AS as a Guild Leader to preview Raid Leader and Member), open each dialog you touched, and make sure the browser console is clean. Automated checks cover the Firestore rules, the pure raid-preview helpers and the pure functions in `tests/unit/` and `tests/raid-coverage/` (`npm run test:unit`, run directly by Node, no emulator), not the rendered UI, so say in the PR what you checked in the app.

For explanatory help or expandable read-only text, use the shared `HelpPopover` and follow [its interaction and browser-check contract](ARCHITECTURE.md#help-and-popovers). Do not put essential help only in `title` or hover handlers. Reading help must never trigger a save or change a selection.

**From the addon.** With the raid of `docs/spec/fixtures/attendance-small.j.txt` (its `raid.id`, 2026-12-30) seeded as a started raid and some of its invented people on the roster, paste the string into **Attendance from the addon**: a damaged string and one of another raid each say so and leave **Fill in the list** off. Fill in the list: rows change, each says what the addon saw, nothing is saved, and whoever is not on the roster or has no surname is named above. Change a row by hand and paste the same string again: no row changes. Save, and check that the record shows the marks, and the addon's words where they say more than the mark ("left after Shard Lord"). Paste the 40's and a 20's strings together in the 20's list: the 40's is left out and named. Check both themes and 375 px.

## Testing the Firestore rules

The rules are the authorization boundary, so they have tests that run against the local Firestore and Cloud Storage emulators (`storage.rules` holds the zone artwork files; it reads the members documents of Firestore to learn a person's role, so its tests, `zone-art-storage.test.ts` and `support/storage.ts`, start both). You need a JDK, version 21 or newer, because the emulator is a Java program (check with `java -version`; Temurin from adoptium.net is fine, or `brew install openjdk@21` on macOS, which also needs adding to your `PATH`). Then:

```bash
npm run test:rules
```

It takes under a minute and needs no Firebase login, no Firebase project and no `.env.local`: it uses the demo project `demo-intrepid`, and the tests talk only to the emulator on `127.0.0.1`. The script runs `firebase-tools` through a version-pinned `npx` call (it is deliberately not a dependency of this repo, with install scripts turned off), and the first run downloads the emulator jars (about 137 MB for Firestore and about 53 MB for Cloud Storage) into your user cache. The emulator ports are in `firebase.json` (`emulators.firestore.port` and `emulators.storage.port`); change them there if they clash with something on your machine.

The tests are in `tests/rules/`, written in TypeScript and run by Node's built-in test runner. `access-matrix.test.ts` lists, per collection, which role may get, list, create, update and delete; the other files cover the rules that depend on the data (join requests, the account-to-character link, award snapshots, availability, raid zones and raids, and how large a batch can be). A comment above each group says who may do what.

- Change a rule and its tests in the same pull request. Add a case for every new branch, and for the thing it must still refuse.
- Raid-rule changes must keep ten-zone creation and audited edits passing, including an edit of every mutable detail and cancellation/restore. Retain malformed-snapshot and dishonest-audit refusals; testing only a smaller zone list can hide Firestore's 1000-expression limit.
- Tests named "KNOWN GAP" record what the rules do today even though it is arguably wrong or weak. They are not approvals. When a rules change closes a gap, that test fails: flip it to expect a refusal and remove the label.
- `tests/rules/support/client.ts` repeats the multi-document batches from `src/guildApi.ts`. If you change how `approveJoinRequest` or `updateMembershipAccess` build their batches, change the copy too.
- Use invented names and uids in tests, as everywhere else in this repository.
- `npm run build` does not compile the tests and `npm run lint` only lints them; `npx tsc -p tests/rules` and `npx tsc -p tests/unit` type-check them (CI does not run that).
- `npm run test:rules` also runs pure raid-preview/availability checks in `tests/raid-preview.test.ts` and server-handler integration checks in `functions/raids.test.js`. Install `functions/` dependencies first. Server tests use the Admin SDK only against the local emulator and test authorization, ownership, inclusive/overlapping ranges, retained Absent after removal, concurrent mutations and idempotent synchronization. Run pure checks alone with `node --test tests/raid-preview.test.ts`.
- `functions/raidStartSnapshot.test.js` invokes the RAID-001 sweep worker against Firestore Emulator, covering the five-minute runs (a raid counts as started two minutes after its start, and a save up to a minute after it counts), overlapping runs, transient-retry delays, the Eastern-time bootstrap, bounded checkpoint recovery, durable per-raid retries and audit-history reconstruction; it does not test Cloud Scheduler's delivery. The worker discovers raids through collection-group time-range queries on existing `startsAt` and raid-audit `at` fields. `firestore.indexes.json` supplies the required audit and pending-job composite indexes. `tests/rules/raid-start-snapshots.test.ts` verifies member read access, unpublished snapshot concealment, client write denial and cross-guild/unauthorized denial.
- The same runner includes `functions/characters.test.js`: request ownership, Guild Leader-only review, independent rename and class/spec approvals, conflicting fields and roles, default roles, withdrawal/rejection and atomic main swaps. Rename compares the submitted name and surname; class/spec changes compare class, specialization and role, including manually changed roles. Ownership, current main and target eligibility are rechecked transactionally; link and promotion requests retain full-snapshot checks. Request privacy and direct-write denials are tested in `tests/rules/character-requests.test.ts`. Client and server share `functions/characterClasses.json`; change it once and keep the role-default regressions passing.

### First-main requests (MEMBER-009)

The implementation was deployed in `635f8bf`; authenticated production submission and approval have not been exercised end to end. Use `firstmain@example.test` and `leader@example.test` in the emulator to verify the full transition with invented data:

- An active account without a linked main can submit one first-main request from My dashboard. Capture the normal character identity fields (first name, optional surname, class and specialization) and an optional requester note; apply the existing specialization-based role default.
- Submission creates only a private request; it does not write the roster or account-to-character link. Repeated and concurrent submissions cannot create more than one pending first-main request per account. The owner can withdraw before resubmitting.
- Only a Guild Leader can approve or reject. Approval rechecks that the requester is still active and unlinked, then atomically creates the main and reciprocal member/roster links. A stale request fails without a partial roster or membership write. Rejection, withdrawal and history remain visible to the owner.
- Preserve request privacy and client-write denial in `tests/rules/character-requests.test.ts`; add callable coverage in `functions/characters.test.js` for authorization, duplicate/concurrent submission, withdrawal, rejection, stale approval and atomic creation. Keep existing linked-member request cases passing. VIEW AS must not reach submission hooks or write helpers.
- Check loading, read and mutation errors, pending/withdrawn/resubmitted history, button visibility for linked versus unlinked accounts, keyboard use and narrow layouts. Do not imply that submission grants access or creates a linked character.
- On the unlinked dashboard, verify the character-request panel appears above the unlinked-character message, with a centered blue **Request First Main** button in both themes and on narrow screens. The navigation buttons read **Guild Calendar**, **Raid Teams** and **Loot Priorities**.

## Pull requests

Character-readiness changes must keep `tests/rules/character-readiness.test.ts` passing: per-character owner/leader writes, reciprocal main/direct-alt ownership, removal, server stamps and field isolation. Leadership aggregation is covered in `tests/unit/leadership.test.ts`. Shared coverage changes are covered by `tests/raid-coverage/`, which `npm run test:unit` runs with `tests/unit/` (`node --test tests/raid-coverage/*.test.ts` runs them alone); the module is in `src/shared/raid-coverage/` and is reused by Teams and Leadership.

For MEMBER-011, also keep `tests/unit/readiness-checklist.test.ts` passing (all 512 completion combinations, frontend/backend agreement, legacy and malformed records) and the checklist eligibility cases in `functions/raidPlanning.test.js`. In the isolated review emulator, test partial Save/reload, Cancel, completion, uncheck/Save, main/alt independence, Guild Leader editing with no bypass, real Member/Raid Leader ownership denial, concurrent edits, loading/read/write failures, keyboard checks and 320px/light/dark layouts. Legacy ready-only records must show zero assumed progress and must not qualify for new invitations or placements. Do not remove existing assignments, invitations or responses, or rewrite snapshots. Deploy Functions, then Firestore rules, then Hosting only on approval; this is not a Hosting-only release. Refresh old tabs because their boolean-only writes are denied.

**Local MEMBER-011 verification, November 13, 2026:** build/lint passed; 1,250 unit tests and 2,523 rules/server tests passed, with rules tests on separate emulator ports. Browser checks in isolated `demo-intrepid` with invented Member and Guild Leader accounts passed: nine checks, keyboard Space, preview/Cancel, partial Save/reload, completion, uncheck/Save, independent alt progress, legacy ready-to-empty transition, leader roster editing, stale UI/API rejection, simulated rejected commit with retained draft and successful retry, unreadable-record alert/disabled controls, and light/dark narrow layouts (320px/375px). The initial loading state and a transport-level read failure were not separately induced; malformed-record handling was exercised instead. No production data was changed or deployment performed.

The maintainer approved the subsequent compact, shaded checklist and centered, muted readiness labels. Both progress indicators change from red through orange to green; the popup's track is explicitly themed and was checked at 4/9, 5/9 and 9/9 in light/dark mode. The readiness popup locks page scrolling and contains scroll chaining. After a stale live-development preview was refreshed, its actual Save updated the dashboard and retained the checked item through reopening and reloading; this is not a local-only persistence limitation. Build/lint and all 1,250 unit tests passed again for shipment; the rules/backend implementation is unchanged since the full rules/server pass above.

- Keep them small and about one thing. A refactor and a feature are separate PRs.
- Work in your feature's folder under `src/features/`. If you must change a shared file, do it in its own commit and call it out in the PR description. Shared files are: `src/shared/**`, `src/shell/**`, `src/App.tsx`, `src/App.css`, `src/guildApi.ts`, `src/useGuildData.ts`, `src/useGuildSession.ts`, `src/security.ts`, `firestore.rules`, `storage.rules`, `firebase.json`, `package.json`, `package-lock.json`, `.nvmrc` and everything under `.github/`.
- A change that adds or changes a Firestore collection or a rule needs the rules change in the same PR, reviewed on its own, tests for it in `tests/rules/`, and a note about deploy order: rules first, then hosting.
- Deploy only when you are asked to. For this server-side write transition deploy Functions first, then rules, then hosting. Functions requires Blaze billing and Node 24. After the first release a Guild Leader runs Settings > Synchronize raid absences to backfill existing unavailable dates. Old tabs must refresh: direct response/availability writes are now denied.
- Opening a PR: `gh pr create --fill` (GitHub CLI). The merge is done in GitHub.
- After the merge, a maintainer asks for the deploy. `npm run release` from a clean `main` that matches `origin/main` runs the read-only checks and prints the plan (and refuses if the build would use a Firebase project other than the live one). `npm run release -- --deploy` then builds, lints, runs server/rules tests, deploys Functions, Firestore rules, Storage rules, then hosting, then moves the `last-deploy` note. Any other argument is an error, so `--help` and typos cannot deploy. Cloud Storage has to be turned on once in the Firebase console (Build > Storage > Get started, same location as Firestore, which needs the Blaze plan) before the Storage rules can be deployed; until then `npm run release -- --deploy` stops at that step.
- Match the existing style. There is no formatter yet, so do not reformat code you are not changing; it makes the diff unreadable.

### Looking back on My dashboard (MEMBER-008)

In the local emulator, put the guild into a third phase (**Settings > Loot phases**, twice) with invented priorities and awards in each phase for a Member's characters, a removed award, and a list prepared for the next phase. As that Member, My dashboard shows a **Phase** choice in each of My loot priorities and My awarded loot only once a phase has finished (with one phase there is no choice). Pick each finished phase on each card, and check that the two cards are independent: priorities (with the received marks) and every award to the account's characters appear, and nothing from another phase, the next phase or a removed award. Reload, and start another phase as a Guild Leader while the page is open, and check that the dashboard returns to the current phase. Check the empty messages with an account that has no loot, and the control at 375px and 320px (44px tall, no sideways scroll).

### Branch cleanup after merge

The primary maintainer merges PRs and normally deletes their remote feature branches immediately afterward using GitHub's **Delete branch** button. Contributors must clearly mark **KEEP BRANCH: YES** in the PR's Branch retention section before merge if a branch is still needed, with the reason, owner and linked dependent work. Otherwise the maintainer will treat it as disposable after merge, subject to the safety checks below. Keep this field current and notify the maintainer if the requirement changes during review. Each contributor handles their own local branch cleanup separately.

Clean up one verified PR branch at a time, not unrelated branches. Coding assistants must surface any known reason to retain a branch prominently in the PR; they still need explicit approval naming the branch before performing deletion themselves. This maintainer-operated default is not permission for automated or bulk deletion.

1. **Verify the exact branch and merge.** Check that GitHub shows the PR as merged into the intended base, not merely closed. Confirm the head repository and branch name, fetch current refs, and compare the current remote branch tip with the PR's merged head commit. If more commits were pushed afterward, stop: those commits are not covered by the merge.
2. **Check retention and dependencies.** Read the PR's Branch retention section and check for dependent open/stacked PRs or known shared use. Honor **KEEP BRANCH: YES** until the named owner confirms it can be removed. Missing retention information on an older PR or conflicting evidence of ongoing use requires coordination with the owner before deletion; an explicit **KEEP BRANCH: NO** on a current PR needs no separate routine confirmation. A contributor's leftover local checkout alone does not require keeping the remote branch, but ongoing work depending on it does. Never delete `main`, another protected/long-lived branch, or deployment refs such as the `last-deploy` tag. Do not choose branches for deletion based only on age, naming or a bulk "merged" list.
3. **Delete only the approved remote branch.** Prefer the merged PR's **Delete branch** button after the checks above. For a branch in this repository, the equivalent command is `git push origin --delete <exact-branch-name>`; substitute only the verified branch, with no wildcards or bulk loops. A fork branch belongs to its owner; do not assume `origin` points to that fork. Recheck the remote tip immediately before deletion and stop if it changed.
4. **Clean your own local checkout separately.** Inspect `git status --short` and preserve any uncommitted work before switching. With a clean checkout, fetch/prune the approved remote, switch to `main`, and fast-forward it. Stop on any failure; never reset or discard changes to make cleanup succeed. Pruning removes stale local remote-tracking refs, not other people's remote branches. If `main` cannot fast-forward, ask for help rather than forcing it.

   ```powershell
   git fetch origin --prune
   git switch main
   git merge --ff-only origin/main
   git merge-base --is-ancestor <exact-local-branch-name> origin/main
   # Only if the ancestry check succeeds and the branch is no longer needed:
   git branch -d <exact-local-branch-name>
   ```

   Run each command separately and check its result. The explicit ancestry check guards against deleting local work just because its upstream contains it. `git branch -d` is an additional guard, not proof of the PR's status. If the branch is checked out in another worktree, stop and coordinate; do not remove the worktree to bypass the refusal.
5. **Treat squash/rebase merges specially.** Their original commits may not be ancestors of `main`, so the ancestry check or safe deletion can refuse even when the intended changes landed. Do not automatically substitute `git branch -D`. Verify the merged PR, compare its delivered changes with the current local branch, preserve any unique work, and request explicit approval for that exact local force-deletion if still necessary. Uncertainty means keep the branch.

Branch deletion does not deploy, mark a backlog item released, close unrelated issues or authorize Discord publication. Start subsequent work on a new branch from current `main`, rather than reusing the merged branch.

## Backlog, patch notes, and publishing

### Sources of truth

- [Roadmap](docs/ROADMAP.md): direction, policy decisions, milestones and dependencies. Do not maintain a second task-status list there.
- [Backlog](docs/backlog.json): canonical actionable work and status, including released/cancelled records retained for history.
- [Changelog](CHANGELOG.md): member-facing changes grouped by verified release.
- [Publisher guide](docs/discord-backlog.md): local credentials, message tracking, previews, publishing and recovery.

Discord is a published view, not the authoritative work tracker. Collaborators propose changes through PRs. The primary maintainer deploys and publishes from the designated Windows machine; collaborators do not need webhook credentials or local Discord tracking files. A merge, build or deployment does not itself authorize a Discord post.

### Shared work process

Everyone, including coding assistants, works from [docs/backlog.json](docs/backlog.json) on current `main`. GitHub issues hold discussion and acceptance criteria; PRs hold proposed implementation. Neither creates a separate priority or status list. Old lane labels such as B10 describe earlier work briefs, not canonical backlog IDs.

1. **Find the item before coding.** Sync current `main`, read the backlog and roadmap decisions, and identify the permanent ID (for example `RAID-010`). Search existing issues and open PRs for that outcome, not just its title. Check prerequisites and shared-file coordination.
2. **Reconcile gaps first.** If an issue has no backlog item, propose the mapping or a new item to the maintainer before implementation. Check current `main` and open PRs before allocating an ID. Do not force unrelated scope into an existing item, resurrect released work without explaining the new scope, or implement directly from an old list. Documentation/tooling-only maintenance can state `Backlog: N/A` with a reason; this is not an exemption for untracked application features or fixes.
3. **Claim the work visibly.** Comment on the linked issue with the backlog ID, owner, intended scope and branch/PR when available. If there is no issue, open one using the work-item template. Confirm no other collaborator is already doing it; coordinate overlapping work before coding. Include `in-progress` and the claim/issue reference in the backlog update proposed with the work. Agree priority, dates and scope changes with the maintainer rather than changing them silently.
4. **Keep the links together.** Use `Backlog: RAID-010` in the issue and PR body; use multiple IDs only when the change genuinely covers them. Link the GitHub issue from the PR and record its reference in the backlog item's `notes`. Add the PR number to `prs` once known. Do not add undeclared fields to the backlog schema. For example, `RAID-010` maps to issue #95 (old B10) and implementation PR #110.
5. **Submit the whole delivery record.** Use the PR template. Include acceptance results, remaining scope, backlog status/PR references and a member-facing Unreleased bullet when applicable. Partial delivery keeps the item open with explicit remaining work. Only use `Closes #...` when the issue's required scope is fully satisfied; optional follow-ups must be identified, not falsely checked off.
6. **Separate merge from release.** Implementation in an open PR is `in-progress`; merged but unverified application work is `awaiting-deployment`. The primary maintainer records `released` only after production verification, with the exact dated changelog heading. Update these transitions in the merge/release follow-up if they cannot be recorded in the implementation PR. A closed GitHub issue can mean implementation merged, not production availability; its discussion should make the distinction clear.
7. **Reconcile existing issues with evidence.** Link each issue to a backlog item or explain why it is a duplicate, superseded or no longer needed. Before proposing closure as resolved, check required acceptance criteria against merged code, validation and deployment evidence where required. Record the evidence and any remaining work. Do not bulk-close from titles, checked boxes or a PR reference alone; ask the maintainer when scope or resolution is uncertain.

Use the [GitHub work-item template](.github/ISSUE_TEMPLATE/work-item.md) and [PR checklist](.github/pull_request_template.md). Templates and assistant instructions are guidance, not an enforced gate: the contributor and reviewer must check the mapping and delivery record. Existing issues are not automatically migrated. After this process is merged, collaborators should pull current `main` and have their coding assistants reread `AGENTS.md` before starting the next task.

### Maintaining backlog items

Each item has these required fields:

| Field | Rule |
| --- | --- |
| `id` | Permanent unique identifier, such as `RAID-001`. Check current main and open PRs before allocating one; never reuse or rename an ID. |
| `title` | A concrete outcome, not an implementation diary. |
| `status` | `planned`, `in-progress`, `awaiting-deployment`, `released`, or `cancelled`. |
| `priority` | `critical`, `high`, or `normal`. Reserve critical for the firm first-raid path. |
| `target` | ISO date or `null` when unscheduled or externally blocked. Around December 15 remains approximate even though the sortable target is `2026-12-15`. |
| `commitment` | `required`, `target`, or `external-dependency`; a target is not a guaranteed delivery date. |
| `dependsOn` | Existing item IDs for actual prerequisites, with no self references or cycles. Unknown research outcomes belong in notes rather than guessed dependencies. |
| `prs` | Relevant PR numbers in this repository; an empty array means no PR is recorded. |
| `release` | `null` until verified adoption/release, then the exact changelog release heading. |
| `notes` | Remaining scope, acceptance conditions, policy questions, external risks and fallback behavior. Public-safe text only. |

Claim work as `in-progress` when implementation starts. A merged application change becomes `awaiting-deployment`, not `released`. After production deployment and verification, the primary maintainer records its release. Local tools require verified installation/adoption instead; they must not be described as deployed web features. Keep blocked items at their current status and explain the blocker in notes.

For partial delivery, keep the original item open with explicit remaining scope, or split the remaining outcome into a new ID and record the relationship. Only completed scope belongs in patch notes. Retain cancelled records with a reason; cancelling or reprioritizing work is not a shipped feature. Preserve released records and IDs, but omit them from the active Discord backlog. Removing a feature later is a new change, not erasure of the earlier release.

Initial priorities and dates are a working breakdown of the approved roadmap, not additional firm deadlines. The December 9 scheduled-raid/sign-up/starting-snapshot requirement remains firm; loot recording has a spreadsheet fallback, priorities start around December 15, and December 22 is the broad full-rollout target. Resolve conflicts with the maintainer rather than silently changing commitments.

### Maintaining patch notes

Include relevant backlog status/scope updates in implementation PRs and concise member-facing bullets under **Unreleased**. Keep backlog IDs, PR references and technical evidence in the backlog and PR delivery record, not in member-facing bullets. Internal-only tooling and documentation need not generate member-facing notes. Unreleased is not evidence of production availability.

Write patch notes for guild members, not developers. Use short, plain-language bullets focused on what members can do or what is easier now, usually one sentence and one change per bullet. Combine overlapping updates and omit implementation details, technical jargon, test results and development history. Mention role restrictions or required member actions when useful; keep release verification and source references separate from the bullets. Apply this style to new or unpublished notes without rewriting published entries.

After deployment and verification, the primary maintainer moves only the shipped bullets into a heading `YYYY-MM-DD - <full-or-short-commit>`, records source PRs, and updates completed backlog items with `status: "released"` and that exact heading in `release`. Leave merged-but-unshipped bullets under Unreleased. Preserve existing release entries; explicitly label corrections to published notes instead of silently rewriting history. Do not invent historical backlog IDs or retrospectively mark planned work complete.

### Publishing ownership and approval

1. Collaborators update the shared files in reviewed PRs.
2. The primary maintainer deploys the approved application changes and verifies production.
3. Finalize the release record and backlog statuses through the normal reviewed change process. Publishing does not require another Firebase deployment for documentation-only changes.
4. Preview the exact Discord content and destination; obtain explicit approval to publish.
5. Post a new patch-notes message for the verified release and update existing active-backlog messages. Record receipts locally and recover partial failures without duplicating posts.

The publisher renders shared sources with `.\scripts\discord-backlog.ps1 -Backlog` or `-Release '<exact dated changelog heading>'`; both default to preview. After explicit approval, add `-Publish`. Release mode publishes patch notes first, then updates the active backlog, saving receipts so known successful messages are skipped on retry. It does not verify Firebase deployment itself: the maintainer must first verify deployment and record it in the changelog. Configure patch notes using `-ConfigureFromClipboard -Destination patch-notes`; the existing backlog credential stays intact. See [publisher instructions](docs/discord-backlog.md) for setup, recovery and manual payload support. Neither merge nor deployment triggers Discord automatically.

Keep encrypted webhook credentials, Discord receipts/message IDs, locks and private guild content outside the repository. The primary machine owns publishing state; other machines must not publish independently using fresh state. Verify JSON syntax, unique IDs, field values, references, acyclic dependencies and release links when editing the backlog. Documentation-only changes need no app build unless behavior or tooling changes too.

## Cloud Storage

Cloud Storage holds the zone artwork (`storage.rules`; see "Zone artwork" in `ARCHITECTURE.md`). Before `npm run release -- --deploy` can deploy the Storage rules to the live project, two things have to be done once, in this order:

1. **Turn Storage on:** Firebase console, Build > Storage > Get started, in the same location as Firestore. It needs the Blaze plan.
2. **Let Storage read Firestore.** `storage.rules` learns a person's role from the members documents in Firestore (the same documents the Firestore rules use; Google calls this a cross-service rule), and for that the Cloud Storage service agent needs a role. The release script runs `firebase-tools` with `--non-interactive`, which skips the question that would grant it, so grant it once by hand: either run `npx firebase-tools@15.31.0 deploy --only storage --project <project-id>` in a terminal, without `--non-interactive`, and answer yes when it offers to grant the IAM role, or open IAM in the Google Cloud console and give `service-<project number>@gcp-sa-firebasestorage.iam.gserviceaccount.com` the role "Firebase Rules Firestore Service Agent". Without it every Storage request is refused, leaders included, and the release still prints Done.

A picture is shown through its download address, a link with an unguessable token that the app keeps in the members-only `settings/zoneArt` document. Storage does not check that kind of request against the rules, so the rules decide who may add, delete and list files and who can ask Storage for an address, not who can look at a link that was copied. Do not put anything private in this bucket.

## Rules that protect the guild

- Firestore security rules are the direct-client authorization boundary. Availability and raid-response writes are denied by the rules and go through authenticated server callables that enforce membership, ownership and availability. UI role checks only hide controls; never relax direct-write rules to work around a callable failure.
- The VIEW AS preview only changes what the UI shows. Do not pass a previewed role to data hooks or write helpers.
- Award snapshots (candidate order and council note at decision time) are immutable. Do not alter how they are built or stored without discussing it first.
- Do not imply that local browser data is shared. Only authenticated Firestore data is.
- This repository is public. Do not commit real character names, account emails, Firebase service-account files or keys, or anything from a private guild spreadsheet or tracker. Use invented names in examples and tests.
- The class and specialization icons are Blizzard artwork used under the fan-content note in the README. Do not add other Blizzard assets.

## Using an AI assistant

Assistants such as Copilot and Claude Code work well here if they read `ARCHITECTURE.md` first. Point them at it, keep them inside one feature folder, and review what they change in shared files line by line. Do not let one reformat `src/App.tsx`.
