# Design: importing awards (LOOT-005)

Status: design for review, 2026-10-30. Update 2026-12-03: the spreadsheet importer and the section 9 rules (items 1 to 7) are merged (#234) and deployed (2026-12-01, b3c51e6). The addon's awards string (section 8), with an award's `master` as Recorded by, is built on `feat/award-import-addon`, the second PR, not posted yet. Open question 1 got no separate answer before #234 merged with the columns, `recordedBy` and saving into a finished phase in it; each is still built to be dropped. Built differently from section 4: Recently recorded and Fix receipt name the uploader only when the viewer knows the name (their own import, or a Guild Leader); the Log always does. The proposals in GitHub issue #165 were approved by the maintainer ("As proposed", 2026-10-27). The loot owner approved the spreadsheet columns on 2026-10-30; the maintainer's approval of them is pending. The importer itself is planned for 2026-12-22. The rules changes of section 9 are built: items 1 to 7 are deployed (b3c51e6), and the second PR adds an addon award's `recordedBy`. Updated 2026-11-12 (#193): the addon's format moved into this repository, and a row that differs from an award already imported is a [Conflict](#conflicts) the uploader resolves, at the loot owner's request.

## Why

- **The December 9 fallback.** If the app can't be used to record loot on the first raid night, leaders write the night's awards in a spreadsheet, and a later upload brings them into the app (`docs/ROADMAP.md`, "First-raid loot"). Leaders need the spreadsheet's columns before that night.
- **The addon later.** Once the loot master's addon exists (ADDON-002), it exports a pasted awards string, and the same importer reads it.
- **History must stay honest.** An award typed into a spreadsheet on December 9 and uploaded a week later must still read as decided on December 9, by the people who decided it. It must not look like a decision made at upload time.

| Question | Answer |
| --- | --- |
| Who is it for? | Guild and Raid Leaders, the only roles the rules let write awards. The loot owner decides the formats. |
| What can they do afterward? | Bring a night's awards into the app from a spreadsheet, later from the addon, after a preview that shows what will be saved and what's wrong. |
| What must not break? | Award snapshots stay immutable. Awards are never deleted. Each award is written with its Log entry in one batch. The raid date stays apart from the upload time. Recipients are roster ids. Record loot keeps working without any import or lookup. No real names or exports in this public repository. |
| What evidence shows it works? | For this document: the maintainer and loot owner approve it on #165. For the importer later: unit tests built from the worked examples in section 6, rules tests for every change in section 9, and a dry run with an invented spreadsheet on the emulators. |

## 1. Inputs, in order

| Order | Input | Status | How it arrives |
| --- | --- | --- | --- |
| 1 | **The guild's spreadsheet** | Columns agreed (section 2). This is the December 9 fallback and the only input the guild controls. | Paste the cells copied from the sheet, or pick a `.csv` file. |
| 2 | **The addon's awards string** | The format is drafted (section 8); confirm after launch, when it can be tested in the game. | Paste only. |
| 3 | **An RCLootCouncil-style CSV export** | Confirm after launch, and only if the guild uses that addon on Forever (section 8). | Pick a `.csv` file. |

**Paste or file.** Every input can be pasted. A CSV can also be picked as a file. Either way the browser reads the text itself. Nothing is uploaded to Cloud Storage, and the text is never stored, only the awards that come out of it.

**The unit of an import** (#165 decision 2) is one paste or one file. It may hold several nights, raids and bosses. The app stores no session or raid id: an award keeps its raid date and its "dungeon · boss" text, as Record loot does today (`encounterOf` in `src/features/loot/manualAward.ts`). Each row's source id (section 6) is the only link back to where it came from.

## 2. The spreadsheet

One row per item handed out. If two copies go to one person, that's two rows. The first row holds these headers, in this order:

| Column | Required | What to write |
| --- | --- | --- |
| Raid date | Yes | The date the raid **started**, Eastern time, written `2026-12-09`. Use the start date even if the item dropped after midnight. |
| Character | Yes | Who received it, spelled as on the roster: first name and surname. |
| Item | Yes | The item's name as the game shows it. |
| Item ID | No | The number in the item's Wowhead link. |
| Dungeon or raid | No | The place. |
| Boss | No | The boss that dropped it. |
| Decided by | Yes | `Roll`, `Council` or `Other`. Rolls until priorities are adopted. |
| Note | No | Anything worth keeping. |
| Recorded by | No | The leader who wrote the row. |

**Disenchanted and banked items.** Write `Disenchant` or `Guild bank` in Character. The preview lists those rows as Skipped, because the app has no award without a recipient yet (section 10). They stay in the sheet as the night's record.

**Reading the text.**
- **Two ways in.** Text copied from Google Sheets or Excel arrives tab-separated; a downloaded `.csv` is comma-separated. The reader tells them apart from the header line.
- **Quoting and encoding.** Quoted fields follow RFC 4180: a comma, a tab or a line break inside quotes is text, and `""` is one quote. A UTF-8 byte order mark is dropped. A picked file must be UTF-8; any other encoding (Excel's plain "CSV (Comma delimited)" on Windows) is refused with "Save the sheet as CSV UTF-8 and pick it again."
- **Headers.** They match ignoring case and surrounding spaces. A missing required column, an unknown column or a repeated column refuses the whole import and names the columns. Blank rows are ignored.
- **Spaces.** Leading and trailing spaces are trimmed from every cell.

**Advice for the sheet.** Format the Raid date column as plain text, so the sheet doesn't turn `2026-12-09` into `12/9/2026`. Upload before the guild starts the next loot phase: until the rules change in section 9, the app only accepts awards into the current phase.

A sample with invented names is in [`award-import-samples/spreadsheet.csv`](award-import-samples/spreadsheet.csv).

## 3. Row to award

Each row becomes a **manual award**: the same fields Record loot writes (`manualAwardCreateFields` in `src/shared/game/lootAudit.ts`), checked by the same rules (`validManualAward` in `firestore.rules`), plus the import fields of section 4. A row with any problem below is an Error row and is never saved. The error text is what the preview shows, worded like Record loot's own messages.

| Award field | From | Check | Error text |
| --- | --- | --- | --- |
| `recipientId` | Character, matched to one roster character (below) | A match, or the leader's pick in the preview | (Unmatched, not an error) "No roster character is called *name*. Pick one." or "Two roster characters are called *name*. Pick one." |
| `recipient` | **The roster character's current `name`**, not the typed text. The rules require it. | | |
| `item` | Item | 1 to 120 characters | "Enter the item." / "The item can be up to 120 characters." |
| `encounter` | Dungeon or raid, and Boss, joined as "dungeon · boss" | 120 characters together. The dungeon has no "·". | "The dungeon and boss can be up to 120 characters together." / "The dungeon's name cannot contain “·”." |
| `awardedAt` | Raid date | A real calendar date written `YYYY-MM-DD`, not after the upload day. **Never filled in with today's date.** | "Write the raid date as 2026-12-09." / "The raid date is in the future." |
| `decision` | Decided by | `Roll`, `Council` or `Other`, any case | "Write Roll, Council or Other in Decided by." |
| `awardNote` | Note | Up to 500 characters | "The note can be up to 500 characters." |
| `phaseNo` | Today: the current phase. After the section 9 change: the phase the raid date falls in (RAID-019, PR #177, gives phases start dates). | Today: the current phase only | Once phases have start dates: "This raid date is before the current phase started. It can be imported when saving into a finished phase is allowed." |
| `itemId` (new) | Item ID | A whole number from 1 to 100,000,000 (`validGameId`) | "The item ID must be a whole number." |
| `recordedBy` (new) | Recorded by | Up to 60 characters | "Recorded by can be up to 60 characters." |

**Matching a character** follows the addon's rule (`exchange-v0` section 2), so the spreadsheet and the addon agree:
- **Full name only.** Compare first name plus surname after trimming, collapsing spaces and lowercasing ASCII letters only. Never match on the first name alone. A roster entry with no surname matches nothing, so the leader picks.
- **No guessing on a tie.** Two roster entries with the same full name match nobody, as the app's `makeWho` does.
- **The pick is remembered** for that row's source id, so uploading the sheet again doesn't ask again.

**An unknown item** is saved as typed (#165 decision 9). An Item ID helps duplicate checks. It isn't looked up, because Record loot works without Wowhead.

## 4. Provenance (#165 decision 4)

The rules stamp `createdBy` and `createdAt` with whoever saves and when (`validManualAward`). An import would therefore read "By *uploader* · Award · *upload time*" in the Log (`src/features/loot/AuditLogModal.tsx`). That's true, but it's not the decision.

- **`awardedAt` stays the raid night.** The Log already files award entries under it (`src/features/loot/entryDate.ts`).
- **The award stores where it came from:**
  - `sourceKind` (`sheet` or `addon`);
  - `sourceId` (section 6);
  - `recordedBy`, when the row has one: the sheet's Recorded by, or the addon award's `master` (section 8).
- **The Log and the award both say so**, for example: "Imported from the spreadsheet by *uploader* · decided 2026-12-09 · recorded by *name*."
- `createdBy` and `createdAt` keep meaning who saved it and when, as they do now.

These are new fields, so the rules must change (section 9).

## 5. Snapshots (#165 decision 5)

**Imports are manual awards: no `priorityId` and no snapshot.**
- **Why:** a snapshot is the candidate order and council note at the moment of the decision, and the rules require it to equal the priority as it stands when the award is written. An import a week later would freeze an order that didn't exist that night.
- **A priority named in the source** (the addon string's `priority`) is shown in the preview and stored as reference text, `sourcePriority`. It never marks a line.
- **Completion** still counts the award by item name and phase, as it does for every manual award (`docs/design/audit-first-loot.md`).

This differs from the addon draft (`exchange-v0` section 6.3), which fills the snapshot from the app's own priority. That draft must be changed to match before the addon is built.

## 6. Ids and duplicates (#165 decision 6)

**Every imported row has a source id, and the award's document id is that source id.** Writing the same row twice therefore hits an existing document, and the rules refuse it: a write to an existing award is an update, and an update has to be a valid audited edit. A rules test will pin this when the importer is built.

- **Addon rows:** `addon-` plus the award's own id (`exchange-v0` section 6.1). The addon makes ids that are unique for good.
- **Spreadsheet rows:**
  - **The id:** `sheet-`, then the first 20 hex digits of the SHA-256 of `raid date|character|item|item id` (each normalized as in section 3), then `-`, then *n*.
  - ***n* counts copies:** it counts the identical keys up to and including this row in the same paste or file (1, 2, …). Two real copies to one person on one night, written as two rows, get `-1` and `-2`.
  - **The same sheet uploaded again** gives the same ids, so every row shows as already imported.
  - **Note, Decided by and Recorded by aren't in the key**, so editing them after an import doesn't make a new award. A changed note or Decided by shows as a Conflict, and the uploader picks which version to keep ([Conflicts](#conflicts)). Recorded by is shown, never compared.
  - **Uploading only part of a sheet** can give a second copy *n* = 1. It then shows "already imported", or a Conflict when its Decided by or note differs from the first copy's, and the leader can choose "It's another copy", which saves it with the next free *n*.

**The existing look-alike test** (`possibleDuplicate` in `manualAward.ts`) still runs on every row that has no id match: same character, same item name, raid dates within one day, not removed. It only warns, because two copies of an item can truly drop to one person on one night.

**Rows are also compared with each other.** If the same text is pasted twice into one import, every row has a twin. The second of each pair is flagged as a Possible duplicate and unticked.

### Worked examples (fixtures for the importer's unit tests)

The roster has Mirelle Dunmore and Jorren Ashvale, both with surnames, and two entries called Garrick Vole. The app already holds the award shown in the second column.

| Case | Already in the app | Rows in this import | Expected |
| --- | --- | --- | --- |
| 1. New | Nothing | `2026-12-09, Jorren Ashvale, Example Helm, , Example Keep, First Boss, Roll` | New |
| 2. Same sheet twice | Case 1 saved from this sheet | The same row | Duplicate ("already imported") |
| 3. Two real copies | Nothing | `2026-12-09, Mirelle Dunmore, Example Band, 900002, …, Council` and the same with `Roll` | Both New: `-1` and `-2` |
| 4. Uploaded twice by two leaders | Leader A saved case 1 a minute ago | Leader B uploads the same row | Duplicate. If both click Save at once, one write wins and the other is refused and listed as already imported. |
| 5. Typed by hand, then imported | Record loot award: Jorren Ashvale, Example Helm, 2026-12-09 | Case 1's row | Possible duplicate (unticked): Skip, or "It's another copy" |
| 6. Spreadsheet and addon string for one night | An addon award: Jorren Ashvale, Example Helm, 2026-12-09 | Case 1's row | Possible duplicate |
| 7. Two loot masters (a 20- then a 10-player raid) | Nothing | Two different rows for different drops | Both New |
| 8. Same text pasted twice in one import | Nothing | Case 1's row, twice | First New, second Possible duplicate (unticked) |
| 9. Ambiguous name | Nothing | `…, Garrick Vole, …` | Unmatched: two roster characters have that name |
| 10. First name only | Nothing | `…, Mirelle, …` | Unmatched: never matched on a first name |
| 11. Bad date | Nothing | `12/9/2026, Jorren Ashvale, …` | Error: "Write the raid date as 2026-12-09." |
| 12. Disenchanted | Nothing | `…, Disenchant, Example Cloak, …` | Skipped |
| 13. Note changed after import | Case 1 saved with no note | Case 1's row with a note | Conflict: the note differs. Keep the app's, use the import's, or pick per field. |
| 14. Moved in the app, then the sheet uploaded again | Case 1 saved, then moved to Mirelle Dunmore with Fix receipt | Case 1's row | Conflict: the character differs; the Log shows the move. No suggestion. |
| 15. Removed in the addon after an import | An addon award imported at revision 1796866530 | The same `id` at a higher revision, `status: removed` | Conflict, suggested "use the import's" (only the addon changed it). |
| 16. An older addon copy | The same award imported at a higher revision | The row at a lower revision | Stale: "an older copy of an award already imported". |
| 17. The same copy after "Keep the app's" | Case 15 answered "Keep the app's" (the revision recorded) | The same row again | Duplicate: "already imported; changed in the app since". Not asked again. |
| 18. The same copy after "Pick per field" | Case 15's copy, which also added a note, answered per field: the note from the import, the removal kept from the app | The same row again, then a newer copy | The same row: Duplicate, as in case 17. The newer copy: Conflict on the removal, with no suggestion (the app kept its version). |
| 19. Removed and made again in the addon | An addon award imported at revision 1796866530 | Its removal at a higher revision, and a new award (new `id`) for the same character and item, to change its priority | The removal: Conflict, suggested "use the import's". The new award: Possible duplicate of the old one until the removal is answered with the import's, then New. |

## 7. The preview and saving (#165 decisions 7 and 8)

**Nothing is written before an explicit confirm.** The preview lists every row:

```
Import awards                                         12 rows read from the paste

  [x] New                 Row 2  Jorren Ashvale        Example Helm      2026-12-09  Roll     Phase 1
  [x] New                 Row 3  Mirelle Dunmore       Example Band      2026-12-09  Council  Phase 1
  [x] New                 Row 4  Mirelle Dunmore       Example Band      2026-12-09  Roll     Phase 1   second copy
  [ ] Possible duplicate  Row 5  Jorren Ashvale        Example Ring      2026-12-09  Roll     Phase 1   Recorded by hand on 2026-12-09 [Skip] [It's another copy]
  [ ] Unmatched           Row 6  "Garrick Vole"  →  [ pick a character ▾ ]          2026-12-09  Roll   two roster characters have that name
  --- Skipped             Row 7  Disenchant            Example Cloak                not recorded in the app yet
  --- Error               Row 8  Jorren Ashvale        Example Boots     12/9/2026        Write the raid date as 2026-12-09.
  --- Duplicate           Row 9  Mirelle Dunmore       Example Gloves    2026-12-09        already imported
  ( ) Conflict            Row 10 Jorren Ashvale        Example Bracers   2026-12-09  note: app "" / import "won the roll-off"
                                 ( ) Keep the app's  ( ) Use the import's  ( ) Pick per field

  1 conflict: [Keep the app's for all] [Use the import's for all]

                                                [Cancel]  [Save 3 awards]
```

- **Each row shows** its category, the row number, the source text beside the roster character it resolved to, the item, the raid date it will be saved under, how it was decided, the note, the phase, and why it's flagged.
- **What starts ticked:**
  - New rows start ticked.
  - Possible duplicate and Unmatched rows start unticked until a leader resolves them.
  - Conflict rows start unanswered, and are saved only once answered ([Conflicts](#conflicts)).
  - Error, Skipped, Duplicate and Stale rows can't be ticked.
- **The leader confirms once.** A dialog repeats the counts ("Save 3 awards, change 1, keep the app's for 1; 5 rows will not be saved"), then the rows are saved one at a time.
- **Each saved row is one batch:** the award plus its `award_<id>_1` Log entry. A row the rules refuse never sinks the others, and a retry is safe because the ids are fixed.
- **The size is fine.** One award per batch is far inside the measured batch limits, and the entry's field list stays inside the rules' cap of 20 (section 9).
- **The result lists** what was saved, changed, kept, skipped, already imported and refused, with the reason for each refusal.

### Conflicts

A row **conflicts** when the app already has an award with its source id, and the row differs from it in something an award edit can change: the character, the raid date, Decided by, the note, or whether it's removed. The item and the phase never change: an award of the wrong item is removed and recorded again. A row equal to the saved award is a Duplicate.

- **Where conflicts come from:**
  - the addon changed the award after an earlier import (removed it, added a note, changed the decision);
  - a leader changed the award in the app after the import (Fix receipt), and the row still has the old values;
  - the spreadsheet's note or Decided by was edited after an upload.
- **A copy the app has already answered isn't a conflict.** An imported addon award stores the revision of the addon's copy it last took, changed to or kept against (`sourceRev`). The spreadsheet has no revisions, so this is for addon rows only.
  - **A lower revision** is **Stale**: "an older copy of an award already imported", never saved.
  - **The same revision** is a Duplicate when the app has changed the award, or kept its version, since it took that revision: "already imported; changed in the app since". It's a conflict only when nobody touched the award in the app and the content still differs. Only a crash in the game makes two versions of one revision.
  - **A higher revision** that differs only in what the app doesn't store (the delivery) is a Duplicate too.
- **Each conflict row** shows both versions of every field that differs, and what the Log knows: "changed in the app on 2026-12-10 by *name*", or "changed in the addon since it was imported". It offers three choices:
  - **Keep the app's.** The award stays as it is.
  - **Use the import's.** The award takes the row's values.
  - **Pick per field.** One choice for each field that differs.
- **All at once.** A bar above the list reads "2 conflicts: [Keep the app's for all] [Use the import's for all]". It answers every conflict row the same way. The uploader can still change single rows before saving.
- **A hint, never a default.** When only the addon changed the award (a higher revision, and no change in the app since the import), the row says "Suggested: use the import's". When the app changed it, the row says so and suggests nothing. Rows start unanswered either way.
- **What saving writes.** A change is the audited award edit Fix receipt writes (`validAwardEdit`): the award and its Log entry in one batch, with the reason "Changed by an import from the addon" (or "... from the spreadsheet"). A removal's reason is "Removed in the addon". An addon row's change also sets `sourceRev` to the row's revision.
- **Keeping the app's version** of an addon row also sets `sourceRev`, in an audited edit with the reason "Kept the app's version over an import", so the same copy doesn't ask again (it is then the same revision, kept in the app). A spreadsheet row has no revision to record, so keeping writes nothing and the same sheet asks again. Neither does an addon copy of the revision the app already took (a crash in the game): the rules only let `sourceRev` rise, so keeping writes nothing and that copy asks again.
- **Keeping part of it.** Pick per field on an addon row that takes some fields from the import and keeps others is a keep too. Its reason is "Changed by an import from the addon, keeping some of the app's version", or "Removed in the addon, keeping some of the app's version" when it takes the removal. Like "Kept the app's version over an import", it makes the same copy a Duplicate, and a newer copy suggests nothing (worked example 18).
- **A removal with other changes.** When "Use the import's" (or Pick per field) takes the addon's removal and another field, both are one removal edit with the reason "Removed in the addon", with the revision.

## 8. Other inputs (confirm after launch)

**The addon's awards string.**
- **Its format is [`docs/spec/exchange-v0.md`](../spec/exchange-v0.md)** (ADDON-001, #193): the envelope, the checksum, the errors in plain words and the award rows. It follows this document:
  - no snapshots (section 5), and every award that isn't a pseudo award says how it was decided;
  - pseudo recipients are Skipped until section 10 changes;
  - an award imported before shows as Duplicate, Stale or Conflict ([Conflicts](#conflicts));
  - an award's `label` (draft 5, 2026-11-17: the name the loot master gave it in the addon) is the dungeon of its "dungeon · boss" text, in place of the priority's dungeon or the raid's. It's read when the award is created; a later rename isn't a conflict (open question 4);
  - an award's `master` (draft 9, ADDON-004, #221: the full name of the loot master who made it) is its Recorded by. This repository's copy of the spec is draft 8; drafts 9 and 10 come with ADDON-004's second part, and the importer reads `master` as draft 9 defines it.
  - an award with `test` true (draft 10, ADDON-004: made by the addon's sync test, `/im sync test`, never in a raid) is Skipped before any other category, "a test award from the addon; never saved", and nothing of it is written; any other `test` value is an Error. No export of the addon holds one, so this is the importer's second lock.
- **A sample** from the draft's test files is in [`award-import-samples/awards-string.txt`](award-import-samples/awards-string.txt). It's one line, and all its names are invented.
- **How it's built** (2026-11-28, `feat/award-import-addon`, `src/features/loot/awardsString.ts` and `awardImport.ts`):
  - **One paste box.** The importer tells a string from a sheet by the envelope prefix (`IM1:`, or `IM` and another number, which reads as "made by a newer version"). A paste whose first row is the sheet's header (it holds every required column) stays a sheet, even when a note holds "IM1:". Words before a string ("Note, here's the string:") aren't a header, even when one of them is a column's name. A string that doesn't read, or is a drops or night string, shows the spec's message (`exchange-v0` section 1.1) and imports nothing. Several strings pasted at once are read together.
  - **The recipient** is the roster id the addon sent (`toId`) when the roster has it, else the full-name rule of section 3.
  - **The raid date** is the date of the raid the night named (`raid`) when the app has it, else the loot master's `date`; never today. **The place:** an award made from a priority has the priority's `encounter`, which the app writes as "dungeon · boss". That dungeon stays, and the award's `label` takes its place (`exchange-v0` section 6.3); the raid's zone is never added to it. A plain boss name is joined with the `label` when there is one, else with that raid's zone when it has exactly one, as Record loot does, else it's the boss alone. A place with "·" in it, or too long together with the boss (120 characters), is left out, and the encounter stays as sent.
  - **The phase** is the night's `phase`: never a phase after the current one, and a finished one only while section 9 item 4 holds. An award made with no night loaded has no `phase`, and goes in the phase its raid date falls in, as a spreadsheet row does. This differs from `exchange-v0` section 6.3, where the leader picks it; this document wins.
  - **The same award in two strings pasted together**: the newest copy stands for it; an older copy is Stale ("an older copy of award *n*"), an equal one a Duplicate ("the same as award *n*"). The preview numbers an addon string's lines as awards, and the confirm sentence counts the awards that won't be saved.
  - **An award removed and made again.** To change an award's priority, or to undo a removal, the addon removes it and makes a new award with a new id (`exchange-v0` section 6.1), and one export usually holds both. An award this import removes, as answered, is no look-alike: the new award is a Possible duplicate of the old one until the removal is answered with the import's, then New (worked example 19).
  - **Two leaders saving at once.** When another leader saved an older copy of an award a moment before, the result says so: "an older copy was saved meanwhile; paste the string again to take this one".
  - **An award the content check rejects** is an Error row that names the fields that failed, and says to tell the addon maintainers.
  - **"It's another copy"** answers a look-alike only: addon ids are unique for good, so an addon row the app has is never a second copy.
  - **An award's `master` is its Recorded by** (the loot owner's decision 3a, 2026-12-01, confirmed 2026-12-03). It's optional and may be anywhere in the award. When it's there, it's 1 to 60 code points, not blank after trimming ASCII spaces, with no NUL; anything else makes that award an Error row ("This award can't be read (master)"). Left out, `null` or `false` is no `master` (`exchange-v0` section 3). It's saved as `recordedBy`, trimmed as a sheet cell is. A `master` that trimming empties (a no-break space or other whitespace that isn't an ASCII space, which section 2 of the spec counts as text) is an Error row, "Recorded by is blank.", so an award never loses a `master` it had without the preview saying so. The app's own limit of 60 counts UTF-16 units, as for the item, so a name of 60 emoji reads but is an Error row. The rules let an addon award carry `recordedBy` (1 to 60 characters). It shows where a sheet's Recorded by does: the preview, the Log, Recently recorded and Fix receipt. It's never compared, and an edit can't add or change it (`validAwardEdit` keeps `recordedBy`), so a later copy that adds it or names another loot master is a Duplicate. On a row the app already has (Duplicate, Conflict or Stale), the preview shows the saved award's Recorded by, or none, not the copy's, since saving never writes it; a spreadsheet row's preview does the same. A build before 0.0.48 leaves `master` out, so its awards import with no Recorded by, for good. No addon string had been imported on the live site before this was built.
- **Who owns what:** ADDON-001 owns the string's format, LOOT-005 the importer and this document. `python3 addon/tools/exchange_fixtures.py build` keeps the sample below equal to the format's own sample.

**An RCLootCouncil-style CSV.**
- **The format is from memory and unverified:** one row per award, with player, date, time, item name and id, response, instance, boss and note.
- **There's no sample** until it's checked against the live addon on Forever, and only if the guild uses that addon. No code from RCLootCouncil (GPL-3.0) may be copied.
- **Open question:** its "response" column describes what the player asked for (need, greed and so on), not how the item was decided. Proposal: the leader picks one `decision` for the whole file in the preview, Council by default.

## 9. Rules and client changes the importer needs

Items 1 to 7 are built, each with its own commit and rules tests: merged in #234 and deployed in b3c51e6. Item 1's `recordedBy` on an addon award (its `master`) is in the second PR, on `feat/award-import-addon`, not merged.

1. **New award fields:** `sourceKind`, `sourceId`, `sourceRev` (addon awards only), `sourcePriority`, `recordedBy` (a sheet row's Recorded by, or an addon award's `master`) and `itemId`, all optional for a manual award. When `sourceId` is present, the document id must equal it, and it starts with `sheet-` or `addon-`.
2. **The Log entry's field list grows.** It lists the manual award's 8 fields plus the import fields it has, at most 14 (12 for a spreadsheet row). That's inside the cap of 20 changed fields per entry (`validAuditEntry` in `firestore.rules`).
3. **Expression headroom.** A request may use 1,000 expressions, and the widest award entry has about 60 to spare (the comment above the award fields in `firestore.rules`). The new fields must re-run the widest tests in `roster-ids.test.ts`, `loot-tables.test.ts` and `batch-budget.test.ts`.
4. **Saving into a finished phase.** Today an award's `phaseNo` must be the current phase. The loot owner decided on 2026-10-19 that imports may go into a finished phase. Proposal: an award with a `sourceKind` may name any phase up to the current one, and its Log entry says it was imported.
5. **A rules test pins that a second import of a row is refused.** That's an update to an existing document, not a create.
6. **Conflict choices are award edits** ([Conflicts](#conflicts)). The award edit (`awardEditFields`) also lets `sourceRev` rise on an addon award, and never lets an edit add, remove or lower it.
7. **The Log and the award display show provenance** (section 4).
8. **Later, not in the first importer:**
   - pseudo recipients (`pseudo`, no `recipientId`) for disenchanted and banked items;
   - the addon's delivery fields;
   - "Copy for addon".

## 10. What stays manual (#165 decision 9)

- **Unknown characters.** A character the roster doesn't have stays Unmatched until a leader picks one. The import never creates a roster character.
- **Disenchanted and banked items** stay manual until pseudo recipients exist.
- **Items not yet received.** The addon tracks them, but the app doesn't yet.
- **Correcting an imported award** uses Fix receipt (LOOT-004), like any other award: move it to someone else, or remove it with a reason. A later import offers its changes as conflicts ([Conflicts](#conflicts)).
- **Skipped rows.** Any row the preview skipped, or a leader left unticked, can be recorded with Record loot.

## 11. Before December 9

- **Leaders get the columns in section 2** from the loot owner, with a link to the message recorded on #165. That's the last item on #165's acceptance list.
- **Record loot works today.** Leaders who are comfortable entering awards by hand after the raid don't need the spreadsheet at all.

## Open questions

1. The maintainer's approval of the columns, `recordedBy`, and saving into a finished phase.
2. Whether the guild will use RCLootCouncil on Forever at all, and how its "response" maps to `decision`.
3. Whether `sourcePriority` is worth a field, or the preview showing it is enough.
4. Whether a rename in the addon after an import should reach the award (the loot owner wants names on the site, 2026-11-17). It would make the place an award edit can change: a rules change to `awardEditFields`, and a Conflict on the place.
