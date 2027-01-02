# Patch notes

Member-facing changes, grouped by verified production release. See [contribution rules](CONTRIBUTING.md#backlog-patch-notes-and-publishing) for maintenance and [the backlog](docs/backlog.json) for remaining work.

These entries reconcile changes present in verified production releases. They do not assert that Discord patch notes were published.

## Unreleased

- **Characters and raids:** request an off-spec for each character, see it on Guild Roster, and choose a main spec or off-spec when signing up for a raid.
- **Loot priorities:** Guild and Raid Leaders can import a Test session from the addon as test loot. It counts nowhere, and **Delete all test loot** in Import awards removes it.
- **Loot priorities:** when an item goes to someone who is not on its list, or a second copy goes to someone listed once, the list now says so underneath, for example *Also received outside the list: Jorren Ashvale (Roll, Nov 28)*.
- **Raid History:** leaders can review provisional participation from starting lineups, with separate bench and unplaced counts, per-character raid details, days since the last captured bench, and missing snapshots marked unknown. Earlier raids can be included with a warning. (RAID-005)
- **Raid History:** Guild and Raid Leaders can record who came to each raid under **Attendance**. The 40 and each 20 count separately. The list starts from the raid's starting snapshot or the addon's roll call, and every correction stays in its history. Members cannot see attendance yet. (RAID-005)
- **Scheduled Raids:** Guild and Raid Leaders can press **Copy invite list** on a raid's Groups tab to copy every team and bench of that night's raids for the addon: one copy for the 40 and the 20s. The addon that reads it is not out yet. (ADDON-008)
- **Raid History:** Under **Attendance**, **Grid** shows Guild and Raid Leaders every raider's attendance by loot phase or for the last three months, one column per raid, with each raider's percentage and the raids behind it. (RAID-005)


## 2027-01-01 - d68523e

Refresh open tabs to load the update.

- **Raid readiness:** completed checklists now need Guild Leader approval from inline reviews in Leadership Overview. Already-ready characters keep their status, and everyone can see readiness and progress on Guild Roster.
- **Character requests:** request and readiness review lists use the same class-colored character cards as Guild Teams.
- **Raid History:** Guild and Raid Leaders can paste an addon roll call into a raid's Attendance editor, review the matches and save with attendance history. The addon's roll-call export is not out yet.

## 2026-12-22 - 83215e3

Refresh open tabs to load the update.

- **Scheduled Raids:** pending overflow members now have a clear **Confirm** control. Active lineup count, pending decisions and over-raid-size warnings are shown inline; the warning appears only when needed. Confirmed members display a green check, Accept responses read **Accepted**, and overflow can be moved to bench or unassigned without changing standing assignments. (UX-014, RAID-023)
- **Scheduled Raids:** unassigning a standing-overflow member remains in effect after standing-team reconciliation. Members awaiting lineup decisions remain visible under their team and do not duplicate into Available Roster. (RAID-023)
- **Import awards:** leaders can paste the addon’s awards string into the existing import flow. The preview shows the addon loot master as Recorded by and handles newer, stale, changed and removed awards before saving. (LOOT-005)

Verified production deployment of PR #238, #251 and #253 in commit 83215e3. Build and lint passed; 1,928 unit tests and 2,785 rules/server tests passed, with all PR CI checks green. Firestore indexes were deployed and verified READY, including the `raids.startsAt` collection-group index. Cloud Functions were unchanged; Firestore rules deployed; Storage rules were already current. Hosting returned HTTP 200 and the published assets contain the new labels and warning colors. Local UI review used invented emulator data only; no production lineup or award data was changed. The in-game addon export and RCLootCouncil-style CSV remain open under LOOT-005. Discord publication was not performed.

## 2026-12-13 - e679b52

Refresh open tabs to load the update.

- Standing raid teams can hold more than 10, 20 or 40 characters. Overflow membership remains visible with the standing team; leaders decide which characters occupy the raid-specific active lineup and bench. Scheduled rosters, invitations and moved active placements keep the existing absence and sign-up protections. (RAID-023)
- **My dashboard:** each character's 10-, 20- and 40-player raid teams appear in separate matching badges. (UX-013)

Verified production deployment of PR #244 and the cumulative code present in #242. Cloud Functions and Hosting were deployed successfully; Firestore rules, Storage rules and indexes were unchanged. Build and lint passed, with 1,739 unit tests and 2,771 isolated emulator rules/server tests passing. Initial production overflow testing passed. Final production monitoring and release verification remain in progress. Discord publication was not performed.

## 2026-12-03 - 1f7ece7

Refresh all open tabs before creating a team.

- Guild Leaders can add named, colored 10-, 20-, and 40-player raid teams in Settings, up to 10 teams per size. The creation form shows the selected color; created teams appear by size under Raid team names and use the shared Save settings and Reset buttons. New teams are added to upcoming scheduled rosters without changing existing placements. Teams cannot be deleted. (RAID-022)

Verified production deployment of #239 with maintainer approval; #240 records the release. Functions were deployed and all 26 were ACTIVE before Hosting; both Hosting domains matched the built HTML/JS/CSS. Required Firestore indexes were READY. Rules, indexes and Storage rules were unchanged and not redeployed. The new create/edit callables denied anonymous requests, the production sign-in page loaded, and the post-deployment scheduled reconciliation completed with HTTP 200 at 23:50 UTC. Build and lint passed, as did 1,737 unit and 2,768 isolated emulator rules/server tests. Local emulator UI checks covered creation for all sizes, standing/scheduled placement, scheduled name preservation, Member/VIEW AS read-only behavior, color selection and common Settings save/reset/failure retry. Authenticated production creation, assignment and start capture with an added team were not exercised; no test teams were created in production. Refresh old clients before adding teams; old code cannot read expanded lineups and is not a safe rollback after creation. Discord publication was not performed.

## 2026-12-01 - b3c51e6

Refresh open tabs to load the update.

- **Raid Calendar:** once a raid has started, **Edit Raid** shows its date and time but no longer lets leaders change them, so its starting roster stays as it was. To postpone a raid that has started, cancel it and add a new one.
- Guild and Raid Leaders can press **Import awards** on Loot priorities to bring a night's awards in from the loot spreadsheet, pasted or as a .csv file. A preview flags errors, duplicates and changes, and nothing is saved until you confirm.
- An imported award says in the Log who uploaded it, the raid night it was decided and who wrote the row. Recently recorded and Fix receipt say the same, but name the uploader only if it was you or you are a Guild Leader.

Verified production deployment of #233 and the spreadsheet portion of #234. Firestore rules were deployed and matched source before Hosting; both Hosting domains matched built HTML/JS/CSS. Required indexes were READY and all 23 existing Functions were ACTIVE; Functions, indexes and Storage rules were unchanged and not redeployed. Build and lint passed, as did 1,733 unit and 2,740 isolated emulator rules/server tests. Local emulator UI checks covered import preview, character selection, confirmation counts, hiding import in VIEW AS, and the started-raid date/time lock without saving changes. Authenticated production imports and raid edits were not exercised. The addon award importer remains outstanding under LOOT-005. Discord publication was not performed.

## 2026-11-30 - 076d824

Refresh open tabs to load the update.

- **Raid teams:** characters with Reached level 60 saved on their readiness checklist can be assigned before completing every checkpoint. A yellow ! identifies incomplete checklists. Members with a character on a team matching a scheduled raid's size are invited, as are members with fully raid-ready mains. (MEMBER-014)
- **Loot priorities:** Hide completed is now **Hide completed & unassigned**. It also hides items nobody is listed for yet, so the items with priorities are easy to find. (LOOT-007)

Verified production deployment of #225 and #230. Required indexes were READY, all 23 Functions were ACTIVE, the invitation reconciliation job completed its first scheduled run, and both Hosting domains matched built HTML/JS/CSS. Build and lint passed, as did 1,598 unit and 2,628 isolated emulator rules/server tests. Authenticated production assignment and invitation behavior was not exercised. Discord publication was not performed.

## 2026-11-29 - 800e847

Refresh open tabs to load the update.

- Guild Leaders can confirm removal of a roster character and review a deletion history. Deletion is blocked by protected references or unresolved legacy name-only loot; linked accounts keep their access and a removed main's alts become standalone. Failed deletion notices appear in a separate red-tinted box. (MEMBER-013)
- **Loot priorities:** click a dungeon or boss name to collapse or expand it, or use **Collapse all** and **Expand all**. This browser remembers what you closed; nobody else sees it. Searching, or filtering by encounter, slot or player, shows every match, even under a closed boss. (UX-012)
- **Copy for addon:** characters who share a name and have no surname get one warning with how many there are, instead of one each. (ADDON-002)

Verified production deployment. Source PR: #227. Required indexes were READY before the staged rules and Functions rollout; all 19 Functions were verified ACTIVE, and both Hosting domains matched built HTML/JS/CSS. Both new callables refused unauthenticated requests. Local browser checks covered deletion, refusal, unlinking, alt detachment and history; authenticated production deletion and legacy-data feasibility were not exercised. No production character was deleted for testing. Discord publication was not performed.

Correction (2026-12-01): the Loot priorities and Copy for addon bullets were added to this entry. Their PRs, #218 and #219, merged before 800e847 and shipped in this deployment, but were listed under Unreleased until now.

## 2026-11-29 - 72a4227

Refresh open tabs to load the update.

- Guild and Raid Leaders can import drop lists in **Edit the drop lists**: paste the addon's drops string (`/im drops` in the game) or a capture file, check what it adds and where, answer what isn't clear, and save it in one step. A Guild Leader can make a new zone from it. Items from the DungeonJournal addon (`/im drops dj` in the game) can be added one boss at a time. Every change is in the Log, with where it came from.
- **Edit the drop lists:** an item you take off is remembered even if you added it in the same phase, so you can bring it back. Item links copied from the game can be pasted. An item on a creature taken out of the lists stays there, and Bring back says why when it can't. When Wowhead can't be reached, items are no longer marked unknown.
- Guild Leaders can approve independent name and class/specialization requests for the same character without requiring the member to resubmit one after the other. Conflicting changes still need a new request.
- Guild Roster displays each character's first name and surname when available.

Cumulative production release. Source PRs: #214, #215, and #216. The character-request review and the Guild Roster names were live from November 23 (985d79a); the drop list import and editor changes were deployed November 29, when the release script completed for 72a4227 (its last-deploy tag). Both Hosting domains served its built assets. Sign-in, authenticated production approvals and imports were not checked.

## 2026-11-14 - 427f745

Refresh open tabs to load the update.

- Guild and Raid Leaders can press **Copy for addon** on Loot priorities to copy the current phase's priority lists, who has already received, the roster and the raid night for the loot master's addon, then paste it in the game with `/im import`. The dialog lists anything the addon will skip before you copy.

Verified production deployment. Source PR: #207. Both Hosting domains served the built assets and sign-in rendered; authenticated production export and in-game import were not tested. The addon must be installed separately.

## 2026-11-14 - 0f75b2f

Refresh open tabs to load the update.

- My dashboard has a Raid Readiness checklist and progress bar for each character. Save progress as you go; all nine checks are required to be Raid Ready. Previously marked characters need to complete the checklist.
- Guild Roster has tighter rows. Guild Leaders see separate App Access and Raid Readiness columns with compact progress indicators.
- Guild Roster starts with alts hidden and names sorted A–Z. You can show alts and sort by column; alts stay with their mains.
- The roster header shows separate totals for mains and alts. An alt's App Access reflects its main's linked account.
- Unassigned alts have a blank 10-player team cell; unassigned mains show "Unassigned."

Verified cumulative production release. Source PRs: #197, #201, and #204. Roster sorting/counts were deployed November 12, the checklist November 13, and the roster/checklist refinements November 14. Both Hosting domains served the built assets; authenticated production checklist saves were not tested.

## 2026-11-11 - 6c261bc

Refresh open tabs to load the update.

- The guild overview appears on My dashboard instead of every page.
- Guild Roster shows each linked account's Casual or Raider selection, including on its alts.

Verified production deployment. Source PR: #191. Both Hosting domains served the built assets and sign-in rendered; authenticated production behavior was not exercised.

## 2026-11-08 - 635f8bf

Refresh open tabs to load the update.

- Members without a linked character can request their first main from My dashboard, including an optional note to Guild Leaders. A Guild Leader must approve before the character is created and linked.
- A member can have one pending first-main request and may withdraw it before submitting another.

Verified production deployment. Source PR: #187. The deployment receipt records the public smoke checks; the authenticated production request and approval flow has not been exercised end to end.

## 2026-11-08 - 6721a31

Refresh open tabs to load the update.

- A raid's starting roster is captured every five minutes instead of waiting until 9 PM Eastern, so later raids get a snapshot the same night. Sign-ups and roster changes saved within one minute after the start can still count.

Verified production deployment. Source PR: #184. This is the first step of RAID-014; the backlog item remains in progress.

## 2026-11-02 - bb1a2d2

Refresh open tabs to load the update.

- Raid Teams and Scheduled Raids distinguish Faerie Fire and Curse of Recklessness from Sunder Armor / Expose Armor. Coverage uses consistent status labels and icons, with details about eligible providers, talents, party limits and conflicting effects.

- On a desktop window (1101px wide or more), Loot priorities puts the item first, with its icon, beside where it drops and the council note; the council order and leader buttons follow. Narrower windows and phones look as before.

- Scheduled Raids is a list of collapsed rows with zone-picture banners. Open a row to see that raid's roster and sign-ups; the raid leaves the list five hours after its start. Add Raid and Edit Raid show zone pictures and a banner preview.

- My dashboard can look back at earlier loot phases, with independent phase choices for priorities and awarded loot.

- The Guild Calendar has a **Show:** choice to hide raids or unavailable dates, or both. Counts remain guild totals, and opening the calendar from a raid turns Raids back on.

- Upcoming raids on My dashboard show a strip of their zone pictures above their details.

- Guild and Raid Leaders can open **Recent awards** on Loot priorities to review this phase's awards and move one to another character or remove it with a reason, including loot recorded without a priority list. The Log keeps the history.

- An opened raid on Scheduled Raids has **Signups** and **Groups** tabs: Signups shows responses by role and class, with Bench, Tentative, Late, Absent and Not responded below. Members start on Signups; Guild and Raid Leaders start on Groups.

- Raid History opens on **All raids**, listing raids by category with month and loot-phase filters. Guild and Raid Leaders can mark a started raid complete and undo it; an unmarked raid becomes complete five hours after its start.

- Raid History's **Audit Info** shows a starting snapshot while it is being captured and after it fails, not only after completion. It labels each snapshot Complete, In progress or Failed and explains incomplete and failed captures.

Verified cumulative production release, including changes already present in the previous production deployment. Source PRs: #161, #164, #166, #171, #172, #173, #174, #175, #177 and #178. PR #180 changes test automation and PR #181 adds an award-import design; neither adds a member-facing feature. Discord publication is not implied.

## 2026-10-25 - ce1a288

Updates since the October 19 announcement. Refresh open tabs to load them.

- Guild and Raid Leaders can use **Record loot** without a priority list, recording the recipient, raid date, dungeon, boss and how the drop was decided.

- **Record and add another** keeps the night's details ready for the next drop, with a warning when a drop looks already recorded.

- Leaders can fix a mistaken receipt by unlocking its priority and clicking the x beside RECEIVED to move or remove it; the Log keeps the history.

- The Log shows each entry's loot phase and filters by phase and raid date, alongside its existing player and encounter filters.

- My dashboard shows loot priorities and awarded loot for the current phase only; earlier phases remain available in Loot priorities and the Log.

- The second raider type is now called **Raider** instead of Hardcore; existing selections are unchanged.

- Members can edit or delete their unavailable dates from My dashboard or by clicking their entry in the calendar.

- Editing or deleting unavailable dates does not restore raid spots or change an existing Absent response automatically.

- **Raid Calendar** is now **Guild Calendar**.

- Starting raid rosters are captured automatically at 9 PM Eastern; members can browse published snapshots in **Raid History**.

- Raid History preserves starting teams, benches, invitations and responses; it is not an attendance record.

- Raid Teams and Scheduled Raids group characters by role and show compact response badges on scheduled rosters.

- Scheduled roster warning and bench controls now line up beside responses.

- Pages, cards and loot dialogs have more consistent spacing, with clearer team-name fields in Settings.

Verified cumulative production release. Source PRs: #128, #131, #132, #134, #135, #137, #139, #140, #143, #144, #148, #153 and #156; deployment evidence is recorded in the backlog and source PR receipts.

## 2026-10-19 - 567a689

- Scheduled raid response totals now use colored icon badges for a quicker overview.

- Raid Teams and Scheduled Raids group team members by role: tanks, healers, ranged, then melee, with subtle dividers.

## 2026-10-19 - 8665779

Refresh open tabs to load the update.

- Raid Teams now has separate lineups for 10-, 20- and 40-player raids.

- Guild and Raid Leaders can adjust each scheduled raid's teams and bench without changing regular Raid Teams.

- Raid sign-ups show the full roster and a quick breakdown of responses.

- Marking yourself absent or adding unavailable dates clears your scheduled raid spots.

- Team views are tidier, with aligned buff coverage, collapsible empty sections and warnings behind a red ! button for leaders.

- Editing loot priorities is quicker: tick characters to add them, untick to remove them, or use + to list one again.

- Browse drops now filters by creature and item slot.

- Carry over now filters by dungeon, boss and item slot without losing your selections.

- Guild Leaders can add zone artwork in Settings to display in Loot priorities and Browse drops.

## 2026-10-18 - d0ef75d

Production deployments through d0ef75d verified, including matching live HTML, JavaScript and CSS on intrepidwow.com and the Firebase Hosting domain. This summarizes changes since 92dbc71. Source PRs: #98, #99, #102, #103, #104 (including #100/#101), #105, #107, #108, #110 and #111; MEMBER-003 scope approved in #106. Refresh open tabs to load the update.

- Raid Teams prevents assigning a main and its alt, or two alts belonging to the same main, to the same 10-player team. A conflict dialog explains which character is already assigned; existing conflicts are highlighted for review. This is a client-side assignment check, not a raid sign-up restriction (RAID-010; issue #95 / B10, PR #110).

- Changing Raid ready now asks for confirmation on My Dashboard and the roster. Confirm saves the change; Cancel leaves the flag unchanged (MEMBER-003).

- My Characters adds tap-accessible character-management and raid-readiness help, with a fixed role column immediately before Raid ready. Headings use title capitalization while existing all-caps headings stay uppercase.

- Members can mark their main and each direct alt independently **Raid ready** on My dashboard; Guild Leaders can manage flags in the roster. Characters start not ready, and flags follow character IDs through renames and main changes. This is a planning flag, not a reserved raid spot or sign-up restriction (MEMBER-003).
- A Guild Leader-only **Leadership Overview** tab, between Loot priorities and Member access, brings together selected-raid missing responses, private character-request review and live team coverage in dashboard-style themed cards. Leader character-request review moves out of Member access; members keep their own requests on My dashboard. Any ready main or alt includes its account once; all saved responses count, with separate review warnings for attending responses on unready characters. Excluded/setup counts and coverage uncertainty remain visible (MEMBER-003).

- Coverage Gaps in Leadership Overview has a compact 10/20/40 raid-size selector beside the heading. Sizes not used by the selected raid are disabled; coverage still reflects current assignments, not sign-ups or readiness. Dashboard card headings, help-button sizing and selector alignment are more consistent across themes.

- Zones: Settings now has one Zones catalog for dungeons and 10/20/40-player raids, replacing Raid zones. Guild Leaders add zones with a name, kind, size and color; the catalog supplies both raid scheduling and phase drop lists. Zone colors appear as bars/tints in Loot priorities and dots in Browse drops and the editor, with readable text in both themes. Colors can be chosen individually or spread automatically (LOOT-007, LOOT-008).

- Drop lists: leaders choose each phase's zones in grouped, collapsible checklists. A phase starts empty unless its Follows setting explicitly selects an earlier phase; it inherits that phase's zones, creatures and items with its own changes on top. This replaces the old per-zone/creature Follow controls. **Phase 1 needs its zones selected once** if not already configured; until then Browse drops says it has none (LOOT-008).

- Loot priorities: the pencil is now a labelled Edit Prio button, with guidance for missing council notes. Received candidates are faded rather than crossed out, retaining their class colors and green Received tag. The drop-list editor labels Creature ID and explains where to find it in a Wowhead address.

- Loot priorities: pick candidates from a searchable roster, sorted by class or name, and add several at once. Reorder or remove characters, including repeated listings, and add editable note lines for non-character instructions; notes can be marked finished (LOOT-003, LOOT-009).

- Awards through an open priority note put the chosen roster character where the note was and move the note down for the next recipient. The award dialog offers listed candidates and, under each open note, the rest of the roster. This is not a standalone no-priority award form (LOOT-009; standalone recording remains LOOT-002).

- Edit Prio keeps Save and Cancel visible and asks before closing with unsaved changes: Save priority, Discard changes or Keep editing. Candidate ordering is locked per item by default; leaders unlock COUNCIL ORDER to move candidates, and all items lock again on page load (LOOT-009).

- Carried-over priorities show their source phase. Carry over offers confirmed, logged removal of the carried-over copy without changing the earlier phase; it can be carried over again. The phase picker sits beside the page title with current/next/finished labels and a consistent violet accent across loot dialogs (LOOT-009).

- Browse drops keeps the phase picker visible when a phase has no zones and explains how to configure them. Manually typed priorities appear in their own Typed by hand group with confirmed Take off controls. Counts appear only when filters narrow the list (LOOT-009).

- Characters keep their loot when renamed: priorities, completion, the filters, the Log's player filter and My dashboard follow stable character IDs where recorded, while award rows and Log lines keep the name they were written with. An older priority is converted to roster characters the next time a leader edits it (a name the roster does not have stays as a note). Older name-only awards are not retroactively rewritten (LOOT-003).
- My dashboard shows the priorities and awards of every phase up to the current one, the latest first, with a received mark and the phase for earlier ones.

## 2026-10-17 - 92dbc71

Production deployments through 92dbc71 and matching live HTML/assets verified. This summarizes changes since the f42a14d announcement. Refresh open tabs before using the updated loot workflow.

- Members can submit and withdraw private character-change requests on My dashboard: new/existing alt links, renames, class/spec changes and main promotion. Guild Leaders review with optional notes in Member access. Approval preserves character IDs, teams and historical snapshots; spec changes apply the default raid role. Decisions appear in resolved request history, without automatic notifications (MEMBER-002).
- Character requests use class-colored character cards and specialization icons, defined current/requested sections, highlighted field changes and separate member-note and leader-review areas in light and dark themes (MEMBER-002).
- Character-request lists identify the member by their main character, with the affected character shown underneath, including requests for new alts (MEMBER-002).

- Guild Leaders can remove and restore guild access with confirmation. Removal unlinks and blocks the account without deleting characters or history; restoration grants unlinked Member access. Removed accounts see a dedicated no-access screen (MEMBER-001).
- Right-aligned the My dashboard raider-type, help and attendance controls on mobile, including when they wrap.
- Fixed ten-zone raid edits being rejected by Firestore's expression limit while preserving complete zone validation and truthful, atomic audit entries (RAID-008).

- **Browse drops** shows dungeon/creature drops with item names, icons and full tooltips from Wowhead, accessible by mouse, tap or selection. Bundled dungeon lists remain beta practice data, not a verified Forever database (LOOT-007).
- Guild and Raid Leaders build priorities by ticking items in Browse drops, including a creature's drops or a whole dungeon. New items show **Needs players** and **Assign players**. Candidates are still typed; stable roster selection remains planned. Each item is listed once per phase (LOOT-009).
- Loot priorities is now grouped by dungeon and then by boss, in the order the bosses are met, with a count on each heading. Switch to One list for the plain list. Priorities typed by hand are grouped too, by their "dungeon · boss" text (LOOT-009).

- Loot priorities can now be filtered by item slot (Head, Chest, 1H Weapon, Trinket and so on, with Other for bags and recipes) and by dungeon or a single boss: the encounter list shows each dungeon with its bosses beneath it. The class filter and the Needs players button are gone; an item with no players still shows Needs players on its row (LOOT-009).
- A **Phase** selector opens current priorities and read-only earlier lists. Leaders can prepare next-phase lists; awards wait until that phase starts. Dashboard counts and received marks follow the phase, and older records belong to the first phase. Guild Leaders start phases from **Settings > Loot phases** with typed confirmation, or reopen the previous phase when eligible.

- **Log** replaces Award history and is readable by all members. It shows awards (including legacy records), priority and phase changes, actors and before/after details, with search, player/slot/encounter filters and sort order. Priority/award writes and phase changes require truthful, atomic audit entries; entries cannot be edited or deleted. The old local-data import is removed (LOOT-001).
- Loot priorities has a **Carry over** button for leaders. Pick an earlier phase and tick the items to bring into the phase you are looking at (the current one, or the next one you are preparing). Each becomes a new priority with the same item, boss, note and the whole candidate list: players who already got it show as received, and the ones who still need it stay on it. The earlier phase is not changed, and each carried item is in the Change log. An item already on the list cannot be carried twice.

- Loot priorities no longer has an **Add priority** button: new items are added by ticking them in **Browse drops** (or carried over from an earlier phase). A priority that exists can still be edited with its pencil.
- Browse drops changes one phase at a time. Taking an item with assigned players off the list asks for confirmation and **keeps** its priorities, note and awards; putting it back restores that work. An item without players is removed. Both actions are logged.
- Guild and Raid Leaders can **Edit the drop lists** by phase: paste item IDs or Wowhead links with name previews, add/reorder creatures, and add/remove/restore zones or items. Earlier phases keep their lists, later phases inherit changes, and edits are logged under **Drop lists**. Bundled files are unchanged. Full capture-file import remains planned (LOOT-008).

Sources: PRs #72-#76, #78-#89 and catch-ups #90-#93. RAID-008, MEMBER-001, MEMBER-002 and LOOT-001 are delivered. LOOT-007/008/009 and LOOT-004 have partial delivery with remaining scope in the backlog. Manual-award rules are live, but the standalone recording form is not delivered (LOOT-002). Stable-ID loot selection/migration remains LOOT-003.

## 2026-10-16 - f42a14d

Production deployments through f42a14d and live release assets verified. This summarizes changes since the ec45641 Discord announcement.

- Guild roster now supports sorting by name, class, role or team, in either direction. Keep alts under their mains or mix them into the sorted list. Sort choices last for the browser session.
- Raid Teams has All characters / Hide alts for the available roster and Add from guild roster lists. Assigned alts remain visible; assignments, assigned counts and buff/debuff coverage are unchanged.
- Class-colored character styling now extends to Raid Teams, loot candidate and recipient names, dashboard characters, Member Access and sign-up team previews.

- Dashboard Casual/Hardcore descriptions now have a separate tap-accessible help button; reading help does not change your selection. Tap the attendance chip for its explanation.
- Roster comment panels and coverage details use shared tap/click/keyboard-accessible popovers. Coverage spell details now open by explicit activation rather than hover.
- Help panels close on outside interaction, Escape, focus leaving, navigation, surrounding page/table scrolling and viewport changes. Long panel content remains scrollable without changing roster row heights.
- Fixed sideways scrolling into blank space on mobile, and prevented narrow header text from pushing account controls off-screen. Wide tables and the mobile tab bar still scroll independently.

Sources: PRs #58-#65, #68 and #70. RAID-009 is delivered. UX-002/UX-003 have deployed improvements; physical-device checks and the broader mobile workflow pass remain open. RAID-007 game-data verification is still outstanding.

Developer progress, not new live app functionality: PRs #67/#69 add validated practice loot captures for nine dungeons; loot-table selection/import UI is not delivered. The on-request two-channel Discord publisher (PRs #51/#52) has been adopted and verified with live posting and editing; it is not a raid bot.

## 2026-10-16 - ec45641

Production deployment and live release assets verified. This update also summarizes the roster improvements deployed since the previous Discord announcement.

- Raid Teams now includes a buff and debuff coverage checklist for 10-, 20- and 40-player teams, with spell icons, descriptions and a detailed provider/source panel.
- Coverage distinguishes estimated results, talent-dependent possibilities and unknown party coverage. Game data is provisional or unverified, not a guarantee that buffs are active; in-game verification remains outstanding.
- Guild roster now has a Show Comments toggle: review Public comments, plus Leadership comments for Guild and Raid Leaders. Authors still edit comments on their dashboard. Read comment opens a floating panel without expanding the row.
- Roster rows now have class-colored stripes, shading and character names.

Sources: PRs #53, #54 and #57. MEMBER-004 is delivered; RAID-007's checklist is deployed, but game-data verification remains in progress. Mobile tooltip access and consistent dismissal on scroll remain planned November 4 improvements (UX-002 and UX-003).

## 2026-10-16 - bbefbc2

Production deployment verified and confirmed by the maintainer.

- Dashboard raid actions now show your saved response, with matching response colors and a compact centered layout.
- Sign-up actions stay in a consistent location relative to unavailable/cancelled badges.
- A divider separates raid instructions from the last sign-up action.

Source: PR #49. This predates backlog IDs; no IDs were invented retroactively.

## 2026-10-16 - 9d609e3

Production deployment verified and confirmed by the maintainer.

- Unavailable dates force Absent and prevent response changes until all covering events are removed. Removing those events retains Absent until you choose another response.
- Fixed raid saves incorrectly rejecting unchanged selected zones because of field ordering.
- Loot priorities now track repeated candidate listings one receipt at a time, show received/completed progress, and offer encounter, player, class and completion filters.

Sources: PRs #46 and #47. This predates backlog IDs. Automatic starting roster snapshots are not included.
