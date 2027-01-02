# Design: recording raid attendance (RAID-005)

Status: slices 1 (record and correct) and 2 (the grid) and the addon's box are on main (PRs 257, 258 and 269). A record for each raid of a night is built on `feat/attendance-per-raid` and needs the Firestore rules deployed before the hosting build that uses them. Slices 3 (the "benched last time" marker) and 4 (a member's own percentage) are not built. The plan is the comment on issue #22 of 2026-10-31; this page records what slice 1 does and where it differs from that plan. Raid History's Participation section (PR #254) is a separate, read-only estimate from the starting snapshots; it neither reads nor changes these records.

## Who it is for, and what must not break

Guild and Raid Leaders record who came to each raid after it starts, prefilled from the raid's starting snapshot, and correct it later. Members see nothing of it in slice 1: a record holds everyone's attendance, so the rules let only leaders read it. The starting snapshot stays as it was captured (attendance is a separate record), a correction never erases what was there (every save is a history entry with the old and new values), and a sign-up or a snapshot alone never counts as attendance until a leader saves it.

## Data

**One record for each raid of a night.** A scheduled raid can be several raids: the 40, then a 20 for each of two teams. Somebody on the 40 and on a 20 is tracked for both, so each has a record of its own: an `AttendanceRun`, which is a size and a team, or a size alone when its lineup has no team with anyone in it.

**`guilds/{guildId}/attendance/{recordId}`**, one document per raid, and nothing else in it. Its id is `{raidId}.{size}.{teamKey}`, or `{raidId}.{size}` with no team (`attendanceRecordId`):

| Field | Meaning |
| --- | --- |
| `raidId`, `size`, `teamKey`, `teamName` | the scheduled raid, and which of its raids this is; `teamKey` and `teamName` are both null with no team. They match the id and never change |
| `raidDate`, `raidName` | the raid's date and name as they stood when it was saved (the rules require them to equal the raid's) |
| `people` | a map from a person to their row (below), at most 150 |
| `rev` | 1 for the first record, one more on every correction |
| `createdBy`, `createdAt` | who saved it first, and when (server time); never change |
| `updatedBy`, `updatedAt` | who saved it last, and when (server time) |

**A whole night's record**, from before this, has the scheduled raid's id and none of those four fields. It is read, corrected and counted as it was, as one raid. No new one can be made, and a night that has one takes no other record, so nobody is counted twice. To record such a night raid by raid instead, the old record would have to be erased by a maintainer's script; the app cannot.

**No loot phase is stored.** The plan's section 6 listed the phase among a record's fields; instead the phase comes from `raidDate` and the phase start dates of RAID-019 (`phaseOfDate`), so correcting a start date in Settings never rewrites a record, and the grid (slice 2) places each record the way All raids places each raid.

**A person** is the key of the map: `uid:{accountUid}` when the character played (or its main) is linked to an account, otherwise `char:{mainId ?? characterId}`, so an alt counts toward its main (`personKey` in `src/shared/raids/attendance.ts`). Linked characters are mains, so an alt is resolved through its main's link: an alt played by a linked main's account has the account's key, never a key of its own. Each **row** holds:

| Field | Meaning |
| --- | --- |
| `name` | the account's display name, or the main's name, when it was recorded |
| `category` | one of the seven below |
| `credit` | what the row earns, a number saved with the row, so changing the late steps later never rewrites a past figure: a stored Late row is read with the credit it was saved with (more than 0, at most 1), and a correction keeps that credit while the row stays Late at the step it was saved with |
| `lateStep` | on a Late row only: `under-15`, `15-60` or `over-60` |
| `ready` | on either bench only: whether a leader confirmed the person was ready and around |
| `characterId`, `characterName`, `className`, `specialization`, `role` | the character played, from the snapshot or the roster (`role` is Tank, Healer, Melee, Ranged or none) |
| `seen` | only when the addon's roll said more than the mark does: "24 min late", "left after Shard Lord" (at most 200 characters, times in Eastern). It is a note: it earns and costs nothing |

| Category | Words | Credit | Counted |
| --- | --- | --- | --- |
| `in` | In | 1 | yes |
| `late` | Late | ¾ under 15 minutes, ½ for 15 to 60, ¼ over an hour | yes |
| `bench-guild` | Bench (guild) | 1 when ready, else 0 (an unconfirmed bench is a missed raid) | yes |
| `bench-self` | Bench (self) | 1 when ready, else 0 | yes |
| `absent-scheduled` | Absent, scheduled | 0 | yes |
| `absent-last-minute` | Absent, last-minute | 0 | yes |
| `not-counted` | Not counted | 0 | no: kept in the record, left out of every figure |

**The percentage** is `attendancePercent` in the same module, the one calculation the grid and the dashboard will use: the credits of a person's rows divided by the raids that count for them, leaving out records that do not list them, Not counted rows and raids cancelled after they were recorded (the caller says which, from the raid). With nothing counted it is null, shown as "no raids yet", never 0%. The grid shows it.

**What counts when a night has several records** (`countedPeople`): each record counts for its own people, so the 40 and a 20 are two raids for somebody on both, and so are two 20s for somebody with a main in one and an alt in the other. The bench is the one thing teams share. A size has one bench, and it is listed in the record of every team of that size, so a bench row is left out for somebody another team of that size has in any other way (they were called in), and a bench listed for several teams counts once, by the better row. And somebody moved to the other team is missing from their own list: an absence is left out for somebody who was In or Late with another team of that size. (Proposed; the loot owner and the maintainer have not confirmed it yet.) The records keep every row as it was saved.

## The history: a collection of its own

**`guilds/{guildId}/attendanceLog/{entryId}`**, id `attendance_{recordId}_{rev}`:

| Field | Meaning |
| --- | --- |
| `at`, `by`, `byName` | server time, uid, and the member's display name (checked against the members document, as for the Log) |
| `raidId`, `record`, `rev` | the scheduled raid, the record's id (not written for a whole night's record) and the revision |
| `action` | `create` for the first record, `edit` for a correction |
| `item` | the raid's name as it was before the change (as saved, for the first record) |
| `changed` | exactly which of `raidDate`, `raidName` and `people` differ between the record before and after the save |
| `before`, `after` | their old and new values (a first record has nothing before) |
| `reason` | optional, up to 300 characters |

**Why not `auditLog`.** Every guild role reads `auditLog`, and the Log lists it with an unfiltered query (`subscribeAuditLog`). An attendance entry there would show everyone's attendance to Members, and a rule that hid attendance entries from them would refuse that query outright (a list query is refused when any document it could return is unreadable). A separate collection keeps the Log as it is. Its rules are written apart from `validAuditEntry` and `auditDescribesChange`, which are close to the 1,000 expressions a request may evaluate, so their headroom is unaffected.

## Rules

`firestore.rules` (`validAttendanceCreate`, `validAttendanceEdit`, `validAttendanceEntry`) is the authorization boundary:

- Both collections are read and written by Guild and Raid Leaders only (`canManageRaid`). Members, strangers, other guilds and signed-out visitors read and write neither.
- A record's create or update is accepted only with its entry written in the same request (`writtenNow`), and the entry only with its record written in the same batch (`getAfter`), so each needs the other.
- `rev` is 1 on create and one more on every edit; `createdBy` and `createdAt` never change; `updatedBy` is the writer and `updatedAt` the request time. No other field is allowed.
- A new record names its scheduled raid, a size the game has, and a team's key and name together or neither; its id must be made of them (`attendanceRunOk`), and no edit changes them. It is refused when the night has a whole night's record, and a team's when its size is recorded with no team. The other way around only the app refuses (the editor says which record to correct), because the rules cannot look for a team they do not know. Whether the team is one of that night's lineup is not checked: a lineup can change after the raid.
- `raidDate` and `raidName` equal the raid document's date and name at the write. The raid must exist, have a saved start that has passed (`startsAt <= request.time`) and not be cancelled. A raid marked complete can be recorded.
- `people` is a map of at most 150 entries. **The rules cannot loop over a map's values**, so they cannot check a row: each row is checked by the app before it writes (`attendancePeopleProblems`, with unit tests: the key, the category, the credit for that category and step or tick, a step only on a Late row, a tick only on a bench row, and the character; a Late row a correction leaves at its saved step may keep its saved credit), and the app reads stored rows tolerantly (`readAttendanceRow`, which accepts a Late row's saved credit even when the steps have changed since). A leader with a modified browser could store a row the app would not write; the history keeps it, and the app leaves it out and says so.
- The entry must list exactly the changed fields, with old and new values equal to what the record had and has, and `item` must be the raid's name before the change. A save that changes nothing is refused.
- A record is never deleted, and an entry is never changed or deleted.
- Lookups for one save (a record and its entry): the member document (exists and get), the raid, the entry after the batch, the record before and after it, and for a first record whether the night or its size is recorded as one, well inside the 20 a batch may make. A 40-person and a 150-person record each save in one batch (`tests/rules/attendance.test.ts`).

No index is needed: the list asks for records by `raidDate >=`, an opened night for its records by `raidId ==` (and by id for a whole night's), and the history by `raidId ==`, all single-field. Deploy the rules before the hosting build. Between the two, and in a tab opened before them, the older app's first save of a night is refused, because it would make a whole night's record; corrections still work. So deploy outside raid time. The Functions need no change: the roster deletion scan reads the people of every attendance record.

## Which raids a night has

`raidRuns` (`attendanceRuns.ts`, pure) lists them from the scheduled raid's sizes, its lineups as they are now (`useScheduledRoster`) and what is recorded:

- the larger size first, and in each size the teams with somebody in them, in the lineup's order; a size with no such team is one raid with no team;
- a recorded raid stays when its team is empty now or the raid no longer has that size; a size recorded with no team stays one raid;
- a whole night's record is all there is.

When the lineups cannot be read, the page says so and offers **Record without teams**, one raid per size, so a leader is never stuck. A lineup that only looks missing because the browser is offline does not count as read (`subscribeScheduledRoster`), and a list somebody is working on stays when the lineups arrive or another leader saves.

## The prefill

When a leader opens a raid that is not recorded yet, the app reads that raid's starting snapshot once (the query Audit Info runs, then its character and account records) and suggests one row per person (`prefillAttendance` in `src/features/raid-history/attendancePrefill.ts`, pure, with unit tests). The accounts give who was invited, their sign-up and its bench kind; the characters give their placements, main, account, role, class and spec. The list is for one raid of the night, and only the night's first raid (the largest size, its first team) lists people who had no place in any of them, so they count once for the night. In order:

1. Placed in this raid's team (in any team of its size, for a raid with no team): **In**. If their sign-up was Late: **Late** with no step yet, and the leader must pick one before saving.
2. Otherwise on the bench of this size, and on no other team of it: **Bench (guild)**, ready not ticked.
   Otherwise with a place in another raid of the night: **not listed**, because that raid's record has them. Somebody only on the 40 gets no missed raid for a 20. The rules below are for the night's first raid.
3. Otherwise not invited: **not listed** when signed up Absent (the server writes that sign-up for anyone with unavailable dates, invited or not), **Not counted** with any other sign-up. A raid someone was not invited to is never a missed raid, as in Participation (PR #254).
4. Otherwise signed up Bench (the voluntary bench, `benchKind: 'self'`): **Bench (self)**, ready not ticked.
5. Otherwise signed up Absent (unavailable dates are Absent sign-ups by the start): **Absent, scheduled**.
6. Otherwise signed up to come (Accept, Tentative or Late) but not placed: **Bench (guild)**, ready not ticked.
7. Otherwise no response to the invitation: **Absent, last-minute**.
8. Anyone else is not listed.

**Rules 6 and 7 can name people nobody benched.** Since RAID-023 and UX-014 a standing team's members wait in an overflow list until a leader confirms the lineup, and the snapshot does not keep that list. If nobody confirmed, everyone who signed up is suggested as Bench (guild). The editor says how many rows had no confirmed place in the lineup (`unplacedCount`), so the leader checks them. The loot owner chose to keep suggesting these rows rather than leave them undecided (2026-12-26): the leader can change any row before saving and correct the record later, and this rule can be revisited once real raids show how often it guesses wrong.

The character a row names is the one placed (the signed-up one when it is), else the one on the bench, else the sign-up's, else the invited main. A capture that is missing, still in progress or failed (RAID-015) starts with an empty list and says which; a partial capture is never used, because it can be missing people. Since RAID-014's first step, a raid's starting snapshot is taken two to seven minutes after its start by a sweep that runs every five minutes, and a failed try is retried after 5 minutes, doubling up to 6 hours; a leader who opens a raid that has just started may find no snapshot yet, and can read it again. Everything prefilled is a suggestion the leader can change before saving.

**Participation uses "benched" more narrowly.** There it means only a lineup's bench, so someone rule 4 or 6 suggests as Bench is Not Placed in Participation. Participation stays an estimate from the snapshot: it does not change when a leader saves a record.

## Where leaders record it

Raid History has a section of its own, **Attendance**, after All raids and Participation, so no existing element moves. Its button and panel are rendered only for a Guild or Raid Leader who is not in a VIEW AS preview, as Participation's are, so a Member or a preview never mounts it, its reads or its write helper; its content mounts the first time a leader opens it.

- The list: raids with a saved start that has passed and are not cancelled, newest first, 25 at a time, each marked Not recorded, Recorded (a whole night's) or with the raids that are ("Recorded: 40-player, Brown Team"), in the color of an open raid until every size has a record. The list does not read lineups, so it cannot say that a second team of a size is missing. One listener reads the records dated from the oldest raid shown on.
- A night with several raids shows a button for each, with its size, team and whether it is recorded; with one, the size and team stand under its name. What is open stays open when somebody changes a lineup meanwhile.
- Opening a raid: its record, grouped Tank, Healer, Melee, Ranged, then no role, with the count of each category and each row's category in words with its color; **Edit attendance**; and its history (who, when, the reason, and per person what changed, for example "Jorren Ashvale: In → Late ½"). Two listeners on the night's records (by `raidId`, and the whole night's by its id), one on its lineups and one on the shown record's history, only while it is open.
- Not recorded yet: **Record attendance**, the editor, prefilled. Each row has one control for its category, a "how late" choice when Late and a "ready" tick on either bench; anyone on the roster who is not listed can be added (as In), and a button takes a row off the list. Before saving it says how many bench rows are not ticked (they will count as missed), and it refuses to save while a Late row has no step, while a character is listed twice, while nothing has changed, or when someone else saved since the list was started.
- Saving is `saveRaidAttendance` in `src/guildApi.ts`: the record and its entry in one batch, with the busy, notice and error feedback of Mark complete.

## From the addon

The addon's roll call (its Attendance tab) makes a string for each raid of the night: who was there at the real start, who came later and when, and who was there after every boss. The format and what each result means are [section 16 of the exchange spec](../spec/exchange-v0.md#16-the-attendance-string-addon-to-app); here is how a leader uses it.

- **Attendance from the addon**, a box in the editor (a first record or a correction), takes one or several strings. **Fill in the list** changes the rows and saves nothing. Each row then says what the addon saw ("24 min late", "left after Shard Lord"), and the leader can still change every row. Leaving early costs nothing by itself: the leader decides.
- Above the list stand the rolls used and whoever they could not settle: no surname on the roster, not on the roster, two characters with one name, or In or Late here and never seen in the raid.
- A roll belongs to the raid with its size, and its team's name when that size has several (`runOfRoll`). The strings of a whole night can be pasted together: the other raids' are left out and named, and each is used when its own raid is open.
- In a whole night's record the rolls of every size meet: a person has the better of the results, and the row's words name both. When a saved record of such a night is corrected, a roll only ever improves a row, because the record does not say which of the raids its mark came from.
- What a leader changed by hand stays when another string is pasted, unless that string changes this person's result.
- What the addon saw is saved with the row (`seen`) when it says more than the mark: later, left after which boss, missed which. "From the start", "bench" and "not here" are saved only when the leader's mark says otherwise, so that the difference stays visible. The record, the grid's list of raids and the history show it. A later paste replaces it, and a correction without one keeps it.
- The words are in `attendanceFill.ts` and the reader in `attendanceString.ts`, both pure and tested.

## The grid (slice 2)

Attendance has two views, **By raid** (above) and **Grid**. The grid is leadership's sheet: a row per raider, grouped Tanks, Healers, Melee, Ranged by the role of their main; a column per raid; and what each raider was marked. It is built on `feat/attendance-grid`, on top of slice 1, and adds no rules, no index and no server code: it uses the listener slice 1 already has (`subscribeAttendanceSince`), once more, while the section is open. `attendanceGridData.ts` is pure and unit tested; `AttendanceGrid.tsx` only draws it.

- **What it covers:** a loot phase (the current one at first) or the last three months. A raid is in a phase by its own date and the phase start dates (`phaseOfDate`), as in All raids. When the current phase has no start date it opens on the last three months, and a phase with no raids says so instead of listing people.
- **Columns:** every raid of the period that has started and is not cancelled, oldest first, under the week it is in: a column for each record, the 40 before the 20s, its size and team under the name, and a "Not recorded" column for each size with no record. A raid week starts on Tuesday, the weekly reset. So a gap is visible, except a second team of a size whose other team is recorded: the grid does not read lineups. The table opens at its newest raid.
- **Rows:** everyone with a raid that counts in the period or in the last three months. Someone who has left the roster stays, named and grouped as in their latest row.
- **Cells:** In, Late with its credit, Bench (guild or self, ready or not confirmed), Absent (scheduled or last-minute), always in words as well as color; blank when the person is not listed or Not counted. Played counts In and Late, per raid and per role.
- **The two figures** stand beside the name, not at the end of the row as planned, so they stay in view while the raids scroll: the phase, and the last three calendar months up to today in Eastern time, each with the sum behind it ("83%", "2½ of 3"). Both come from `attendanceTotals` and `totalsPercent` in `src/shared/raids/attendance.ts`, which slice 4 will use too. A figure with no raids says "no raids yet". A raid that is not recorded is in neither.
- **Sorting** is inside each role group, by name or by either figure, lowest first on the first click.
- **Detail:** a raider's name opens every raid behind both figures: the mark, what it earned, the character played and which figure it counts in. A raid's heading, or its name in that list, opens its record under By raid, which says who recorded it and every correction. It comes to the top of the page with the keyboard's place on it, and asks first when another raid's list holds unsaved changes. On a phone only the name stays in view, so the list repeats both figures.

**Who a saved row counts for.** A row keeps the key it was saved with, so the grid works out whom it counts for today (`currentPersonKey`): a row saved under a main character counts for the account that main is linked to now; a row saved under an account stays with it, and passes to its character only when no roster character is linked to that account and the character has no account either. An account's raids never pass to another account. Two rows in one record that are one person now are one raid for them, by the better row.

**Where it is.** The plan put the grid in a sidebar tab of its own. It is a view of the Attendance section instead: the shell has no tab that both kinds of leader see and Members do not, and one place keeps the record one click from the grid. Moving it to its own tab later changes where `AttendanceGrid` is mounted, and the shell.

## Known limits

- **A row keeps the key it was saved with.** Someone recorded as `char:{main}` whose character is linked to an account later is `uid:{account}` in newer records (and the other way when a link is removed). The editor treats both as one person: it does not offer them again and refuses a character listed twice. The grid counts both for the same person (see "Who a saved row counts for").
- A character that a record names cannot be deleted from the roster (`attendanceDeletionBlock`, MEMBER-013's scan), as with sign-ups, snapshots and awards. A record saved at the very moment of a deletion can still name the deleted character, because the rules cannot loop over `people`; the record holds the names itself and stays readable.
- A Raid Leader cannot read other members' documents, so a person added from the roster, or placed without being invited, is named after their main when the snapshot has no display name for them; a Guild Leader's list uses the account's display name.
- A raid moved or renamed after it was recorded keeps the old date and name in its record until a leader saves a correction, which brings them up to date (and lists them in the entry). The list marks a raid Recorded from the records dated from the oldest raid shown, so a record whose raid moved later than its old date may show as Not recorded in the list; opening the raid reads the record by its id and shows it.
- Picking another raid while a list holds unsaved changes asks first (Discard changes or Keep editing). Leaving the Attendance section, or the page, does not ask, as elsewhere in the app, and the changes are lost.
- A raid cancelled after it was recorded leaves the list; its record stays and is left out of figures.
- The one-time launch reset (`docs/design/launch-reset.md`) erases loot only; attendance recorded before launch stays and would count in a three-month figure.
- A record (`attendance/{recordId}`) and its history (every `attendanceLog/attendance_{recordId}_*`) are erased together or not at all. A first record needs entry `_1`, and entries are create-only, so a record erased without its history can never be recorded again. A reset that ever touches attendance needs a test that recording works again afterward.

## Still to build

- Slice 3: the "benched last time" marker in Scheduled Raids.
- Slice 4: a member's own percentage on My dashboard, from a server function that returns only the caller's rows (Members cannot read the records).
- RAID-006's readiness prompt later replaces the hand-ticked "ready".
