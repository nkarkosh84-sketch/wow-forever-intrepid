import type { AwardChanges, AwardRecord, NewImportedAward } from '../../guildApi.ts'
import type { AuditEntry } from '../../shared/game/lootAudit.ts'
import { currentPhaseNo, hasPhaseStarts, phaseNoOf, phaseOfDate, phaseStartOf, type PhaseSettings } from '../../shared/game/phases.ts'
import { DECISIONS, encounterOf, isRealDate, MANUAL_ENCOUNTER_MAX, MANUAL_ITEM_MAX, MANUAL_NOTE_MAX, possibleDuplicate, SEPARATOR } from './manualAward.ts'
import { unreadableText, type AddonAward, type AddonRead } from './awardsString.ts'
import { splitEncounter } from './groupPriorities.ts'
import type { SheetCells, SheetField, SheetRow } from './sheetReader.ts'

// Importing awards from the guild's spreadsheet and the addon's awards string (LOOT-005, docs/design/award-import.md). The rows sheetReader.ts reads,
// and the awards awardsString.ts reads, become manual awards, each with a fixed source id that is also its document id, sorted into the preview's
// categories against the awards the app already has, and, once a leader has made the choices, turned into the writes: new awards (one batch each,
// with their Log entry) and audited edits for conflicts. Pure, with no React or Firebase, so Node tests it; the only thing it asks of its environment
// is Web Crypto, for the spreadsheet's ids. The rules have the last word (validManualAward, validAwardEdit): this file says what the preview shows
// and what saving would write.

// The award an import writes, and its import fields, are guildApi's (NewImportedAward, AwardRecord): one definition for the importer, importAward and
// the rules.
export type { NewImportedAward }

/** An award the app holds; an imported one carries its import fields (AwardRecord). */
export type SavedAward = AwardRecord
export type RosterCharacter = { id: string; name: string; surname?: string }

/**
 * Whether an import may save into a finished phase (design section 9 item 4). The loot owner decided it may; the maintainer has not approved it yet.
 * True: an award goes in the phase its raid date falls in (the phase start dates of RAID-019). False: only into the current phase, and a raid date
 * before the current phase started is an Error row.
 */
export const IMPORT_INTO_FINISHED_PHASE = true

export const SHEET_ID_PREFIX = 'sheet-'
/** An addon award's document id is this and the addon's own award id (design section 6). */
export const ADDON_ID_PREFIX = 'addon-'
export const RECORDED_BY_MAX = 60
/** The largest item id the rules accept (validGameId). */
export const ITEM_ID_MAX = 100_000_000
/** What a leader writes in Character for an item nobody received. The preview skips those rows until the app has awards without a recipient. */
export const SKIPPED_CHARACTERS = ['Disenchant', 'Guild bank'] as const

/**
 * The reason each audited edit of an import carries in the Log (design, Conflicts). An addon row answered per field that takes some fields and keeps
 * others has its own two (`addonPartChange`, `addonPartRemoved`): it kept part of the app's version, so, as after `kept`, the same copy doesn't ask
 * again and a newer one suggests nothing.
 */
export const IMPORT_REASONS = {
  sheetChange: 'Changed by an import from the spreadsheet',
  addonChange: 'Changed by an import from the addon',
  addonRemoved: 'Removed in the addon',
  addonPartChange: "Changed by an import from the addon, keeping some of the app's version",
  addonPartRemoved: "Removed in the addon, keeping some of the app's version",
  kept: "Kept the app's version over an import",
} as const

export const BEFORE_CURRENT_PHASE = 'This raid date is before the current phase started. It can be imported when saving into a finished phase is allowed.'
export const BEFORE_DATED_PHASES = 'This raid date is before the phases that have a start date. Add the earlier start dates under Start dates in Settings first.'
/** An addon row whose night was for a phase that has not started. */
export const AFTER_CURRENT_PHASE = "This award is for a phase that hasn't started yet."
/** An addon row whose night was for a finished phase, while saving into a finished phase is not allowed. */
export const FINISHED_PHASE = 'This award is for a finished phase. It can be imported when saving into a finished phase is allowed.'
/** What a Stale row says (design, Conflicts). */
export const STALE_TEXT = 'an older copy of an award already imported'
/** A test award's reason (draft 10): the addon's sync test made it, so it is never saved. */
export const TEST_AWARD_TEXT = 'a test award from the addon; never saved'
/** A Conflict row where only the addon changed the award since it was imported: a hint, never a default (design, Conflicts). */
export const SUGGEST_IMPORT = "Suggested: use the import's"
/** What a Conflict row of the addon says when the addon's copy is newer than the one the app took. */
export const CHANGED_IN_ADDON = 'changed in the addon since it was imported'

/**
 * Text as the import compares it (exchange-v0 section 2): leading and trailing ASCII spaces removed, runs of spaces collapsed, ASCII letters
 * lowercased. Every other character stays as it is, so "Zoë" and "ZOË" are different names.
 */
export function importKey(text: string): string {
  return text.replace(/^ +| +$/g, '').replace(/ {2,}/g, ' ').replace(/[A-Z]+/g, (letters) => letters.toLowerCase())
}

/** A roster character's first name and surname, the way the import shows them. */
export function fullNameOf(player: RosterCharacter): string {
  const surname = player.surname?.trim() ?? ''
  return surname ? `${player.name.trim()} ${surname}` : player.name.trim()
}

export type CharacterMatch = { kind: 'found'; player: RosterCharacter } | { kind: 'none' } | { kind: 'tie' } | { kind: 'skip' }

/**
 * Who a Character cell names (design section 3, exchange-v0 section 2). `skip` for Disenchant or Guild bank, in any case. Otherwise the one roster
 * character whose first name and surname are the text, compared by importKey. Never the first name alone: a roster entry with no surname (or a
 * blank one) matches nothing. Two entries with the same full name match nobody (`tie`), as makeWho does.
 */
export function matchCharacter(typed: string, roster: readonly RosterCharacter[]): CharacterMatch {
  const key = importKey(typed)
  if (SKIPPED_CHARACTERS.some((name) => importKey(name) === key)) return { kind: 'skip' }
  if (key === '') return { kind: 'none' }
  const found = roster.filter((player) => importKey(player.surname ?? '') !== '' && importKey(`${player.name} ${player.surname}`) === key)
  if (found.length === 0) return { kind: 'none' }
  return found.length === 1 ? { kind: 'found', player: found[0] } : { kind: 'tie' }
}

const unmatchedText = (typed: string, kind: 'none' | 'tie') =>
  kind === 'tie' ? `Two roster characters are called ${typed}. Pick one.` : `No roster character is called ${typed}. Pick one.`

/** A whole number written in the Item ID cell, or undefined for anything else. */
const wholeNumber = (text: string) => (/^[+-]?\d+$/.test(text) ? Number(text) : undefined)

// Ids (design section 6). A row's id is `sheet-`, the first 20 hex digits of the SHA-256 of "raid date|character|item|item id" (each by importKey,
// the item id as its number), `-` and n, which counts the rows with the same key up to and including this one. Note, Decided by and Recorded by are
// not in the key, so editing them after an import makes a Conflict, not a second award. The same sheet uploaded again gives the same ids.

/** The text a row's id is the hash of. */
export function sheetKey(cells: Pick<SheetCells, 'raidDate' | 'character' | 'item' | 'itemId'>): string {
  const itemId = wholeNumber(cells.itemId)
  return [importKey(cells.raidDate), importKey(cells.character), importKey(cells.item), itemId !== undefined ? String(itemId) : importKey(cells.itemId)].join('|')
}

/** The first 20 hex digits of the SHA-256 of the key's UTF-8 bytes (Web Crypto, in the browser and in Node). */
export async function sheetHash(key: string): Promise<string> {
  const digest = await globalThis.crypto.subtle.digest('SHA-256', new TextEncoder().encode(key))
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, '0')).join('').slice(0, 20)
}

/**
 * A row with its id. An addon row (identifyAddonRows) also carries the award as the string has it (`addon`), or, when the content check rejected it,
 * why (`unreadable`); its cells hold the same award as text, for the preview to show.
 */
export type IdentifiedRow = SheetRow & { sourceId: string; addon?: AddonAward; unreadable?: string }

/** The rows with their ids. Every row counts toward n, whatever its category, so a row's id depends only on the sheet. */
export async function identifyRows(rows: readonly SheetRow[]): Promise<IdentifiedRow[]> {
  const counts = new Map<string, number>()
  const hashes = new Map<string, string>()
  const identified: IdentifiedRow[] = []
  for (const row of rows) {
    const key = sheetKey(row.cells)
    const n = (counts.get(key) ?? 0) + 1
    counts.set(key, n)
    if (!hashes.has(key)) hashes.set(key, await sheetHash(key))
    identified.push({ ...row, sourceId: `${SHEET_ID_PREFIX}${hashes.get(key)}-${n}` })
  }
  return identified
}

const NO_CELLS: SheetCells = { raidDate: '', character: '', item: '', itemId: '', dungeon: '', boss: '', decidedBy: '', note: '', recordedBy: '' }

/**
 * The awards of an addon paste as rows: the document id is `addon-` and the award's id (design section 6), and the cells hold the award as text for
 * the preview (the date, the name the game showed, the item, its id, the place as the dungeon (addonEncounter, without the raid's zone), the boss, how
 * it was decided, the note, the loot master as Recorded by). An award the content check rejected is an Error row with no id; its item and name are
 * shown when the string had them.
 */
export function identifyAddonRows(reads: readonly AddonRead[]): IdentifiedRow[] {
  return reads.map((read): IdentifiedRow => {
    const award = read.award
    if (!award) return { rowNo: read.rowNo, cells: { ...NO_CELLS, item: read.item ?? '', character: read.to ?? '' }, extraCells: false, sourceId: '', unreadable: unreadableText(read.problem ?? 'unknown') }
    const { dungeon, boss } = splitEncounter(addonEncounter(award, ''))
    const cells: SheetCells = {
      ...NO_CELLS, raidDate: award.date, character: award.to, item: award.item, itemId: String(award.itemId), dungeon, boss,
      decidedBy: award.decision ? decisionLabel(award.decision) : '', note: award.note ?? '', recordedBy: award.master?.trim() ?? '',
    }
    return { rowNo: read.rowNo, cells, extraCells: false, sourceId: `${ADDON_ID_PREFIX}${award.id}`, addon: award }
  })
}

/** The copy number at the end of an id ("sheet-…-2" is 2). */
export const copyNoOf = (sourceId: string) => Number(sourceId.slice(sourceId.lastIndexOf('-') + 1))

/**
 * "It's another copy": the id with the smallest copy number no award and no row of the import has. For a second copy uploaded on its own, which
 * gets n = 1 and so meets the first copy's award (design section 6).
 */
export function nextFreeSourceId(sourceId: string, taken: ReadonlySet<string>): string {
  const stem = sourceId.slice(0, sourceId.lastIndexOf('-') + 1)
  let n = 1
  while (taken.has(`${stem}${n}`)) n += 1
  return `${stem}${n}`
}

/**
 * The phase an imported award goes in, or why it cannot go in one. With saving into a finished phase allowed, it is the phase the raid date falls in
 * (phaseOfDate), never one after the current phase. A guild with no start dates at all can place no date, so the award goes in the current phase,
 * as Record loot's do; a date before every dated phase, when an undated phase could hold it, is refused. Without it, only the current phase, and a
 * raid date before the current phase's start is refused.
 */
export function importPhase(settings: Pick<PhaseSettings, 'phaseHistory' | 'phaseStarts'>, raidDate: string, intoFinished: boolean = IMPORT_INTO_FINISHED_PHASE): { phaseNo: number } | { problem: string } {
  const current = currentPhaseNo(settings)
  if (!intoFinished) {
    const start = phaseStartOf(settings, current)
    return start !== undefined && raidDate < start ? { problem: BEFORE_CURRENT_PHASE } : { phaseNo: current }
  }
  const placed = phaseOfDate(settings, raidDate)
  if (placed !== undefined) return { phaseNo: placed }
  return hasPhaseStarts(settings) ? { problem: BEFORE_DATED_PHASES } : { phaseNo: current }
}

type RowFields = Pick<NewImportedAward, 'item' | 'encounter' | 'awardedAt' | 'awardNote' | 'decision' | 'itemId' | 'recordedBy'>

/**
 * The award fields a row gives, and every problem with them, in the words the preview shows (design section 3). The character and the phase are
 * checked elsewhere: the character may be picked, and the phase matters only for a row that makes a new award. `today` is the upload day,
 * "YYYY-MM-DD"; the raid date is never filled in with it.
 */
export function rowFields(cells: SheetCells, today: string): { fields: RowFields; problems: string[] } {
  const problems: string[] = []
  if (cells.character === '') problems.push('Write who received it in Character.')
  if (cells.item === '') problems.push('Enter the item.')
  else if (cells.item.length > MANUAL_ITEM_MAX) problems.push(`The item can be up to ${MANUAL_ITEM_MAX} characters.`)
  const encounter = encounterOf(cells.dungeon, cells.boss)
  if (cells.dungeon.includes(SEPARATOR)) problems.push(`The dungeon's name cannot contain “${SEPARATOR}”.`)
  else if (encounter.length > MANUAL_ENCOUNTER_MAX) problems.push(`The dungeon and boss can be up to ${MANUAL_ENCOUNTER_MAX} characters together.`)
  if (!isRealDate(cells.raidDate)) problems.push('Write the raid date as 2026-12-09.')
  else if (cells.raidDate > today) problems.push('The raid date is in the future.')
  const decision = DECISIONS.find((option) => option.label.toLowerCase() === cells.decidedBy.toLowerCase())
  if (!decision) problems.push('Write Roll, Council or Other in Decided by.')
  if (cells.note.length > MANUAL_NOTE_MAX) problems.push(`The note can be up to ${MANUAL_NOTE_MAX} characters.`)
  const itemId = cells.itemId === '' ? undefined : wholeNumber(cells.itemId)
  if (cells.itemId !== '' && itemId === undefined) problems.push('The item ID must be a whole number.')
  else if (itemId !== undefined && (itemId < 1 || itemId > ITEM_ID_MAX)) problems.push('The item ID must be from 1 to 100,000,000.')
  if (cells.recordedBy.length > RECORDED_BY_MAX) problems.push(`Recorded by can be up to ${RECORDED_BY_MAX} characters.`)
  return {
    fields: {
      item: cells.item,
      encounter,
      awardedAt: cells.raidDate,
      awardNote: cells.note,
      decision: decision?.value ?? 'other',
      ...(itemId !== undefined ? { itemId } : {}),
      ...(cells.recordedBy ? { recordedBy: cells.recordedBy } : {}),
    },
    problems,
  }
}

// Addon rows (design section 8, exchange-v0 section 6.3). The content check (awardsString.ts) has already refused what the spec refuses; these are
// the app's own checks, worded like the spreadsheet's.

type AddonFields = Pick<NewImportedAward, 'item' | 'encounter' | 'awardedAt' | 'awardNote' | 'decision' | 'itemId' | 'sourceRev' | 'sourcePriority' | 'recordedBy'>

/**
 * An addon award's place and boss as one "dungeon · boss" text (exchange-v0 section 6.3). An award made from a priority has the priority's
 * `encounter`, which the app writes as "dungeon · boss": that dungeon stays, and the award's `label` (draft 5) takes its place; the raid's zone is
 * never added to it. A plain boss name is joined with the label, else with `zone` (the raid's one zone, or '' for none), as Record loot joins them.
 * A place that holds the separator, or is too long together with the boss, is left out, and the encounter stays as sent (a plain one as the boss).
 */
export function addonEncounter(award: Pick<AddonAward, 'encounter' | 'label'>, zone: string): string {
  const sent = (award.encounter ?? '').trim()
  const { dungeon, boss } = splitEncounter(sent)
  const label = (award.label ?? '').trim()
  const place = label || (dungeon ? '' : zone.trim())
  const asSent = dungeon ? sent : boss
  if (!place || place.includes(SEPARATOR)) return asSent
  const joined = encounterOf(place, boss)
  return joined.length <= MANUAL_ENCOUNTER_MAX ? joined : asSent
}

/**
 * The award fields an addon row gives, and every problem with them. The raid date is the date of the raid `raid` names when the app has it (a raid
 * past midnight keeps its own date), else the loot master's `date`; it is never filled in with today. The place is addonEncounter's, with the raid's
 * zone when the raid has exactly one. The priority is kept as reference text (`sourcePriority`), never a line or a snapshot (design section 5).
 * Recorded by is the award's `master` (exchange-v0 draft 9), trimmed as a spreadsheet's cells are, and a `master` trimming empties is an Error row;
 * the content check counted it in code points, and the app's own limit counts UTF-16 units, as it does for the item and the sheet's Recorded by.
 */
export function addonFields(award: AddonAward, raids: ReadonlyMap<string, ImportRaid>, today: string): { fields: AddonFields; problems: string[] } {
  const problems: string[] = []
  const raid = award.raid !== undefined ? raids.get(award.raid) : undefined
  const awardedAt = raid?.date ?? award.date
  if (!isRealDate(awardedAt)) problems.push(`The date ${awardedAt} isn't a real date.`)
  else if (awardedAt > today) problems.push('The raid date is in the future.')
  const item = award.item.trim()
  if (item.length > MANUAL_ITEM_MAX) problems.push(`The item can be up to ${MANUAL_ITEM_MAX} characters.`)
  const encounter = addonEncounter(award, raid?.zones?.length === 1 ? raid.zones[0].name : '')
  if (encounter.length > MANUAL_ENCOUNTER_MAX) {
    problems.push(encounter.includes(SEPARATOR) ? `The dungeon and boss can be up to ${MANUAL_ENCOUNTER_MAX} characters together.` : `The boss can be up to ${MANUAL_ENCOUNTER_MAX} characters.`)
  }
  const awardNote = award.note ?? ''
  if (awardNote.length > MANUAL_NOTE_MAX) problems.push(`The note can be up to ${MANUAL_NOTE_MAX} characters.`)
  const recordedBy = (award.master ?? '').trim()
  // The content check refused a master of ASCII spaces only; one of other whitespace (a no-break space) is text there, and nothing once trimmed.
  if (award.master !== undefined && recordedBy === '') problems.push('Recorded by is blank.')
  else if (recordedBy.length > RECORDED_BY_MAX) problems.push(`Recorded by can be up to ${RECORDED_BY_MAX} characters.`)
  return {
    fields: {
      item, encounter, awardedAt, awardNote, decision: award.decision ?? 'other', itemId: award.itemId, sourceRev: award.rev,
      ...(award.priority !== undefined ? { sourcePriority: award.priority } : {}),
      ...(recordedBy ? { recordedBy } : {}),
    },
    problems,
  }
}

/**
 * The phase a new addon award goes in: the night's `phase` (exchange-v0 section 6.3), never one after the current phase, and a finished one only while
 * saving into a finished phase is allowed. An award made with no night loaded has no phase; it goes where its raid date falls, as a spreadsheet row
 * does (importPhase).
 */
export function addonPhase(settings: Pick<PhaseSettings, 'phaseHistory' | 'phaseStarts'>, award: Pick<AddonAward, 'phase'>, raidDate: string, intoFinished: boolean = IMPORT_INTO_FINISHED_PHASE): { phaseNo: number } | { problem: string } {
  if (award.phase === undefined) return importPhase(settings, raidDate, intoFinished)
  const current = currentPhaseNo(settings)
  if (award.phase > current) return { problem: AFTER_CURRENT_PHASE }
  if (award.phase < current && !intoFinished) return { problem: FINISHED_PHASE }
  return { phaseNo: award.phase }
}

// The preview (design section 7).

export type ImportCategory = 'new' | 'duplicate' | 'possible-duplicate' | 'unmatched' | 'skipped' | 'error' | 'conflict' | 'stale'
/** What a conflict compares: what an award edit can change. The item and the phase never change, so they are never compared; nor is Recorded by. */
export type ConflictField = 'character' | 'raidDate' | 'decision' | 'note' | 'removed'
export type ConflictAnswer = 'app' | 'import'
export const CONFLICT_FIELDS: readonly ConflictField[] = ['character', 'raidDate', 'decision', 'note', 'removed']
export const CONFLICT_LABELS: Record<ConflictField, string> = { character: 'Character', raidDate: 'Raid date', decision: 'Decided by', note: 'Note', removed: 'Removed' }

/** A leader's choices for one row, by row number. Anything left out keeps the row's starting state. */
export type RowChoice = {
  /** The roster id picked for a row whose character matched no one, or two. */
  pick?: string
  /** Ticked or unticked by a leader (New and Possible duplicate rows). */
  tick?: boolean
  /**
   * "It's another copy" on a Possible duplicate: save the row under its own id although it looks like an award the app has, or an earlier row. It
   * answers the look-alike only: once the app has the row's own id (another leader saved the same sheet meanwhile), the row is a Duplicate or a
   * Conflict and this is ignored.
   */
  anotherCopy?: boolean
  /**
   * "It's another copy" on a row whose id the app already has (Duplicate or Conflict): a second copy uploaded on its own, saved as a new award under
   * the next free id (design section 6). A Conflict row's answer is ignored while this is set.
   */
  newCopy?: boolean
  /** A Conflict row's answer: keep the app's, use the import's, or one answer per differing field (each must be answered). */
  conflict?: ConflictAnswer | Partial<Record<ConflictField, ConflictAnswer>>
}
export type ImportChoices = Readonly<Record<number, RowChoice>>

/** One differing field of a Conflict row, both versions as the preview shows them. */
export type ConflictDiff = { field: ConflictField; app: string; import: string }

export type PreviewRow = {
  rowNo: number
  cells: SheetCells
  category: ImportCategory
  /** The id the award is saved under: the row's own, or the next free one after "It's another copy" on a row the app already has. */
  sourceId: string
  /** The award the row describes; none for Error, Skipped and unpicked Unmatched rows. For a row the app already has, its phase is the saved award's. */
  award?: NewImportedAward
  /** An addon row: the award as the string has it. None on a spreadsheet row. */
  addon?: AddonAward
  /**
   * The roster character the row resolved to: matched by name (or, on an addon row, by the roster id the addon sent), picked by a leader, or
   * remembered from the saved award with this id.
   */
  character?: { id: string; fullName: string; how: 'roster' | 'picked' | 'remembered' }
  /** Set when the Character cell matched no roster character, or two; it stays after a pick, so the picker can still be shown. */
  unmatched?: 'none' | 'tie'
  /** Why the row is flagged, in the preview's words ('' for a plain New row). */
  reason: string
  /** Every problem of an Error row. */
  problems: string[]
  /** The award the app already has under this id (Duplicate, Conflict). */
  saved?: SavedAward
  /** Possible duplicate: the look-alike award in the app, or the earlier row of this import with the same text. */
  lookAlike?: SavedAward
  twinOf?: number
  /** Conflict: the fields that differ. */
  conflicts: ConflictDiff[]
  /**
   * Duplicate and Conflict: whether the award was changed in the app since it was made or an import last changed it, and, once its latest Log entry
   * is read (ImportContext.lastChanges), the day and who. appChangeText words it.
   */
  changedInApp: boolean
  appChange?: { day: string; byName: string }
  /** An addon Conflict row whose copy is newer than the one the app took (CHANGED_IN_ADDON). */
  changedInAddon: boolean
  /** An addon Conflict row only the addon changed since it was imported: "Suggested: use the import's". A hint, never an answer. */
  suggested?: ConflictAnswer
  /** Whether a leader can tick the row, and whether it is ticked now. */
  tickable: boolean
  ticked: boolean
  /** Set when "It's another copy" gave a row the app already had a new id (RowChoice.newCopy). */
  newCopy: boolean
  /** A Conflict row's answer for each differing field; none while unanswered. */
  answer?: Partial<Record<ConflictField, ConflictAnswer>>
  /** What saving does with the row now. */
  outcome: 'import' | 'change' | 'keep' | 'none'
}

/** A raid the app has, as an addon row's `raid` finds it: its date, and its zones (one zone names the award's place). RaidRecord satisfies it. */
export type ImportRaid = { id: string; date: string; zones?: readonly { name: string }[] }

export type ImportContext = {
  roster: readonly RosterCharacter[]
  /** Every award the app holds, removed ones included. */
  awards: readonly SavedAward[]
  settings: Pick<PhaseSettings, 'phaseHistory' | 'phaseStarts'>
  /** The upload day, "YYYY-MM-DD" (the app passes easternDateOf(Date.now())). The model never reads the clock. */
  today: string
  /** Defaults to IMPORT_INTO_FINISHED_PHASE. */
  intoFinishedPhase?: boolean
  /** The app's raids, for an addon row's `raid` (exchange-v0 section 6.3): its date is the award's raid date, and its one zone the place. */
  raids?: readonly ImportRaid[]
  /**
   * The latest Log entry of each award a row meets that was changed after it was made (lastChangeIds, then lastChangesOf), by award id. Missing while
   * the dialog reads them, or when the read fails: such a row then says only that the award was changed.
   */
  lastChanges?: ReadonlyMap<string, LastChange>
}

/** An award's latest Log entry, as a row that meets the award shows it: its revision, the day it was made ("YYYY-MM-DD", Eastern), who, and the reason. */
export type LastChange = { rev: number; day: string; byName: string; reason: string }

/** The reasons of an import's own edits. Keeping the app's version over an import is not one: the app's change still stands (design case 17). */
const IMPORT_CHANGES: readonly string[] = [IMPORT_REASONS.sheetChange, IMPORT_REASONS.addonChange, IMPORT_REASONS.addonRemoved]
/** The reasons of an import that kept the app's version, all of it or some fields: the app's version still stands where it was kept. */
const IMPORT_KEEPS: readonly string[] = [IMPORT_REASONS.kept, IMPORT_REASONS.addonPartChange, IMPORT_REASONS.addonPartRemoved]

/** The Log entries the preview reads: the latest (`award_<id>_<rev>`) of each award a row's id meets that was changed after it was made. */
export function lastChangeIds(rows: readonly Pick<IdentifiedRow, 'sourceId'>[], awards: readonly SavedAward[]): string[] {
  const byId = new Map(awards.map((award) => [award.id, award]))
  const ids = rows.flatMap((row) => {
    const award = byId.get(row.sourceId)
    return award && (award.rev ?? 0) > 1 ? [`award_${award.id}_${award.rev}`] : []
  })
  return [...new Set(ids)].sort()
}

/** The entries read for lastChangeIds, by award id. `dayOf` gives the day an entry was made (easternDateOf in the app; the model never reads the clock). */
export function lastChangesOf(entries: readonly Pick<AuditEntry, 'targetType' | 'targetId' | 'rev' | 'at' | 'byName' | 'reason'>[], dayOf: (at: Date) => string): Map<string, LastChange> {
  return new Map(entries.filter((entry) => entry.targetType === 'award').map((entry) => [entry.targetId, { rev: entry.rev, day: entry.at ? dayOf(entry.at) : '', byName: entry.byName, reason: entry.reason }]))
}

/**
 * Whether a saved award was changed in the app since it was made or since an import last changed it (design section 7, Conflicts), and, from its
 * latest Log entry, when and by whom. An import's own edit is no change in the app. Until the entry is read, or when it is for another revision, a
 * revision above 1 counts as a change with no details; so does keeping the app's version, all of it or some fields (IMPORT_KEEPS), whose entry is the
 * keep, not the change.
 */
function changeInApp(saved: SavedAward, lastChanges: ImportContext['lastChanges']): Pick<PreviewRow, 'changedInApp' | 'appChange'> {
  const rev = saved.rev ?? 0
  if (rev <= 1) return { changedInApp: false }
  const last = lastChanges?.get(saved.id)
  if (!last || last.rev !== rev || IMPORT_KEEPS.includes(last.reason)) return { changedInApp: true }
  if (IMPORT_CHANGES.includes(last.reason)) return { changedInApp: false }
  return { changedInApp: true, appChange: { day: last.day, byName: last.byName } }
}

/** What a Duplicate or Conflict row says about it: "changed in the app on 2026-12-10 by Mirelle Dunmore", "changed in the app since", or ''. */
export function appChangeText(row: Pick<PreviewRow, 'changedInApp' | 'appChange'>): string {
  if (!row.changedInApp) return ''
  const on = row.appChange?.day ? ` on ${row.appChange.day}` : ''
  const by = row.appChange?.byName ? ` by ${row.appChange.byName}` : ''
  return on || by ? `changed in the app${on}${by}` : 'changed in the app since'
}

const FIELDS_OF_TEXT: readonly SheetField[] = ['raidDate', 'character', 'item', 'itemId', 'dungeon', 'boss', 'decidedBy', 'note', 'recordedBy']
const rowText = (cells: SheetCells) => FIELDS_OF_TEXT.map((field) => importKey(cells[field])).join('\u0000')
const decisionLabel = (value: unknown) => DECISIONS.find((option) => option.value === value)?.label ?? ''

function howRecorded(award: SavedAward): string {
  if (award.sourceKind === 'sheet') return 'from the spreadsheet'
  if (award.sourceKind === 'addon') return 'from the addon'
  return award.priorityId ? 'from a priority list' : 'by hand'
}

/**
 * The fields a row's award differs in from the saved award with its id. Removing an award is undone by an ordinary audited edit (validAwardEdit lets
 * the status go from removed back to active; tests/rules/audit.test.ts, "a removed award can be restored"), so a removed award is a Conflict like any
 * other difference, never a Duplicate. An addon row can be removed too (`status: removed`), and then an active award differs from it.
 */
function differences(saved: SavedAward, award: NewImportedAward, fullName: (id: string | undefined, fallback: string) => string, importName: string, importRemoved = false): ConflictDiff[] {
  const diffs: ConflictDiff[] = []
  const sameCharacter = saved.recipientId !== undefined ? saved.recipientId === award.recipientId : importKey(saved.recipient) === importKey(award.recipient)
  if (!sameCharacter) diffs.push({ field: 'character', app: fullName(saved.recipientId, saved.recipient), import: importName })
  if (saved.awardedAt !== award.awardedAt) diffs.push({ field: 'raidDate', app: saved.awardedAt, import: award.awardedAt })
  if (saved.decision !== award.decision) diffs.push({ field: 'decision', app: decisionLabel(saved.decision), import: decisionLabel(award.decision) })
  if (saved.awardNote !== award.awardNote) diffs.push({ field: 'note', app: saved.awardNote, import: award.awardNote })
  const appRemoved = saved.status === 'removed'
  if (appRemoved !== importRemoved) {
    diffs.push({ field: 'removed', app: appRemoved ? (saved.removedReason ? `Removed: ${saved.removedReason}` : 'Removed') : 'Not removed', import: importRemoved ? 'Removed in the addon' : 'Not removed' })
  }
  return diffs
}

/** A conflict answer for every differing field, or undefined while any is unanswered. */
function answerFor(choice: RowChoice['conflict'], diffs: readonly ConflictDiff[]): Partial<Record<ConflictField, ConflictAnswer>> | undefined {
  if (choice === undefined) return undefined
  const answers: Partial<Record<ConflictField, ConflictAnswer>> = {}
  for (const { field } of diffs) {
    const answer = typeof choice === 'string' ? choice : choice[field]
    if (answer !== 'app' && answer !== 'import') return undefined
    answers[field] = answer
  }
  return answers
}

/** A row before it is sorted: New, nothing chosen, nothing to save. */
function baseRow(row: IdentifiedRow): PreviewRow {
  return {
    rowNo: row.rowNo, cells: row.cells, category: 'new', sourceId: row.sourceId, ...(row.addon ? { addon: row.addon } : {}), reason: '', problems: [], conflicts: [],
    changedInApp: false, changedInAddon: false, tickable: false, ticked: false, newCopy: false, outcome: 'none',
  }
}

/** What previewImport works out once for every addon row. */
type AddonEnv = {
  context: ImportContext
  byId: ReadonlyMap<string, SavedAward>
  roster: ReadonlyMap<string, RosterCharacter>
  fullName: (id: string | undefined, fallback: string) => string
  intoFinished: boolean
  leads: ReadonlyMap<string, { rowNo: number; rev: number }>
  raids: ReadonlyMap<string, ImportRaid>
  /** The awards a row with no id match may look like (possibleDuplicate): the app's, less those this import removes as answered now. */
  lookAlikes: readonly SavedAward[]
}

/** Whether a row starts ticked, with a leader's tick or untick applied. */
const startTicked = (choice: RowChoice, ticked: boolean) => {
  const now = choice.tick ?? ticked
  return { tickable: true, ticked: now, outcome: now ? 'import' as const : 'none' as const }
}

/**
 * An addon row as the preview shows it (design sections 6 to 8, exchange-v0 section 6.3). In this order:
 * - Error: the content check rejected the award (the string is damaged there).
 * - Skipped: a test award (draft 10: the addon's sync test made it, never in a raid), whatever else it holds. Never saved.
 * - Skipped: a pseudo award (Disenchant, Guild bank), until the app has awards without a recipient.
 * - The same award twice in this import (two exports pasted together): the newest copy stands for it; an older one is Stale, an equal one a Duplicate.
 * - Stale: the app took a later revision of this award. Never saved.
 * - Error: a problem the app finds (addonFields): a date that is not real or is in the future, a text too long.
 * - Skipped: removed in the addon, and the app never had it.
 * - The app has the award: a Duplicate when nothing an edit can change differs, or when the copy is the revision the app took and the app changed
 *   or kept its version since ("already imported; changed in the app since", design case 17). Otherwise a Conflict, unanswered; a newer copy that
 *   only the addon changed since the import carries the hint "Suggested: use the import's".
 * - Error: a phase the award cannot go in (addonPhase).
 * - Possible duplicate, Unmatched and New, as for a spreadsheet row. The recipient is the roster id the addon sent when the roster has it, else the
 *   one roster character whose full name is the name the game showed (matchCharacter). "It's another copy" only answers a look-alike: addon ids are
 *   unique forever, so a row the app has is never a second copy. An award this import removes is no look-alike (previewImport).
 */
function previewAddonRow(row: IdentifiedRow, choice: RowChoice, env: AddonEnv): PreviewRow {
  const { context, byId, roster, fullName } = env
  const base = baseRow(row)
  const error = (problems: string[]): PreviewRow => ({ ...base, category: 'error', reason: problems[0], problems })
  const award = row.addon
  if (!award) return error([row.unreadable ?? unreadableText('unknown')])
  if (award.test) return { ...base, category: 'skipped', reason: TEST_AWARD_TEXT }
  if (award.pseudo !== undefined) return { ...base, category: 'skipped', reason: 'not recorded in the app yet' }

  const sent = award.toId !== undefined ? roster.get(award.toId) : undefined
  const match: CharacterMatch = sent ? { kind: 'found', player: sent } : matchCharacter(award.to, context.roster)
  const found = match.kind === 'found' ? { id: match.player.id, name: match.player.name, fullName: fullNameOf(match.player), how: 'roster' as const } : undefined
  const shownFound = found ? { ...base, character: { id: found.id, fullName: found.fullName, how: found.how } } : base

  const lead = env.leads.get(award.id)
  if (lead && lead.rowNo !== row.rowNo) {
    return lead.rev > award.rev
      ? { ...shownFound, category: 'stale', reason: `an older copy of award ${lead.rowNo}` }
      : { ...shownFound, category: 'duplicate', reason: `the same as award ${lead.rowNo}` }
  }
  const saved = byId.get(row.sourceId)
  const savedRev = saved?.sourceRev ?? 0
  if (saved && award.rev < savedRev) return { ...shownFound, category: 'stale', saved, reason: STALE_TEXT }
  const { fields, problems } = addonFields(award, env.raids, context.today)
  if (problems.length) return error(problems)
  if (!saved && award.removed) return { ...shownFound, category: 'skipped', reason: 'removed in the addon; never imported' }
  if (match.kind === 'skip') return { ...base, category: 'skipped', reason: 'not recorded in the app yet' }

  const unmatched = match.kind === 'none' || match.kind === 'tie' ? match.kind : undefined
  const picked = choice.pick !== undefined ? roster.get(choice.pick) : undefined
  const character = found
    ?? (picked ? { id: picked.id, name: picked.name, fullName: fullNameOf(picked), how: 'picked' as const }
      : saved?.recipientId !== undefined ? { id: saved.recipientId, name: roster.get(saved.recipientId)?.name ?? saved.recipient, fullName: fullName(saved.recipientId, saved.recipient), how: 'remembered' as const }
        : undefined)
  const shown = { ...base, ...(unmatched ? { unmatched } : {}), ...(character ? { character: { id: character.id, fullName: character.fullName, how: character.how } } : {}) }
  if (!character) return { ...shown, category: 'unmatched', reason: unmatchedText(award.to, unmatched ?? 'none') }

  const build = (phaseNo: number): NewImportedAward => ({
    item: fields.item, encounter: fields.encounter, recipient: character.name, recipientId: character.id, awardedAt: fields.awardedAt, awardNote: fields.awardNote,
    decision: fields.decision, phaseNo, sourceKind: 'addon', sourceId: row.sourceId, sourceRev: award.rev, itemId: fields.itemId,
    ...(fields.sourcePriority !== undefined ? { sourcePriority: fields.sourcePriority } : {}),
    ...(fields.recordedBy !== undefined ? { recordedBy: fields.recordedBy } : {}),
  })

  if (saved) {
    const kept = build(phaseNoOf(saved))
    const conflicts = differences(saved, kept, fullName, character.fullName, award.removed)
    const changed = changeInApp(saved, context.lastChanges)
    if (!conflicts.length || (award.rev === savedRev && changed.changedInApp)) return { ...shown, category: 'duplicate', award: kept, saved, ...changed, reason: 'already imported' }
    const answer = answerFor(choice.conflict, conflicts)
    const outcome = answer === undefined ? 'none' : Object.values(answer).includes('import') ? 'change' : 'keep'
    const newer = award.rev > savedRev
    const reason = `differs from the app: ${conflicts.map((diff) => CONFLICT_LABELS[diff.field].toLowerCase()).join(', ')}`
    return {
      ...shown, category: 'conflict', award: kept, saved, conflicts, ...changed, changedInAddon: newer, ...(newer && !changed.changedInApp ? { suggested: 'import' as const } : {}),
      reason, ...(answer ? { answer } : {}), outcome,
    }
  }

  const phase = addonPhase(context.settings, award, fields.awardedAt, env.intoFinished)
  if ('problem' in phase) return { ...shown, category: 'error', reason: phase.problem, problems: [phase.problem] }
  const created = build(phase.phaseNo)
  const lookAlike = possibleDuplicate(created, env.lookAlikes) as SavedAward | undefined
  if (lookAlike) return { ...shown, category: 'possible-duplicate', award: created, lookAlike, reason: `Recorded ${howRecorded(lookAlike)} on ${lookAlike.awardedAt}`, ...startTicked(choice, choice.anotherCopy === true) }
  return { ...shown, award: created, ...startTicked(choice, true) }
}

/**
 * Every row of the import as the preview shows it, with the leader's choices applied. When a row fits more than one category, the first in this order
 * wins (exchange-v0 section 6.3): Error, Skipped, Stale (addon rows only), Duplicate or Conflict (the app has the row's id), Possible duplicate,
 * Unmatched, New. An addon row is sorted by previewAddonRow.
 * - New rows start ticked. Possible duplicate rows start unticked; Unmatched rows cannot be saved until a leader picks the character, which resolves
 *   them (a picked row then starts ticked, unless it is a Possible duplicate).
 * - A row whose id the app has is a Duplicate ("already imported") when nothing an edit can change differs, else a Conflict, which starts unanswered.
 *   When its Character cell does not resolve on its own, the saved award's character stands in for a pick, so it is never a character conflict.
 * - A row the same as an earlier row of this import is a Possible duplicate of it (the second of a pair); otherwise possibleDuplicate (manualAward.ts)
 *   compares it with the app's awards.
 * - "It's another copy" is two answers: on a Possible duplicate (anotherCopy) it ticks the row under its own id; on a Duplicate or Conflict
 *   (newCopy) it makes the row New under the next free id.
 * - Error, Skipped and Duplicate rows cannot be ticked.
 * - An award this import removes, as answered now (an addon row that takes the addon's removal), is no look-alike. To change an award's priority, or
 *   to undo a removal, the addon removes it and makes a new award with a new id (exchange-v0 section 6.1), and one export usually holds both: the new
 *   one is a Possible duplicate of the old one until the removal is answered with the import's, then New.
 */
export function previewImport(rows: readonly IdentifiedRow[], context: ImportContext, choices: ImportChoices = {}): PreviewRow[] {
  const first = sortRows(rows, context, choices, context.awards)
  const removing = new Set(first.flatMap((row) => (row.outcome === 'change' && row.saved && row.addon?.removed && row.answer?.removed === 'import' ? [row.saved.id] : [])))
  // The rows whose id the app has, and so their answers, never depend on the look-alikes: a second pass removes nothing more.
  return removing.size ? sortRows(rows, context, choices, context.awards.filter((award) => !removing.has(award.id))) : first
}

/** previewImport's rows, with `lookAlikes` as the awards a row with no id match may look like. */
function sortRows(rows: readonly IdentifiedRow[], context: ImportContext, choices: ImportChoices, lookAlikes: readonly SavedAward[]): PreviewRow[] {
  const byId = new Map(context.awards.map((award) => [award.id, award]))
  const roster = new Map(context.roster.map((player) => [player.id, player]))
  const fullName = (id: string | undefined, fallback: string) => {
    const player = id !== undefined ? roster.get(id) : undefined
    return player ? fullNameOf(player) : fallback
  }
  const taken = new Set<string>([...byId.keys(), ...rows.map((row) => row.sourceId)])
  const firstWithText = new Map<string, number>()
  const intoFinished = context.intoFinishedPhase ?? IMPORT_INTO_FINISHED_PHASE
  // Of each addon award in the import, the row with the newest copy (the first of equal ones): two exports pasted together can both hold it.
  const leads = new Map<string, { rowNo: number; rev: number }>()
  for (const row of rows) {
    const lead = row.addon ? leads.get(row.addon.id) : undefined
    if (row.addon && (!lead || row.addon.rev > lead.rev)) leads.set(row.addon.id, { rowNo: row.rowNo, rev: row.addon.rev })
  }
  const addonEnv: AddonEnv = { context, byId, roster, fullName, intoFinished, leads, raids: new Map((context.raids ?? []).map((raid) => [raid.id, raid])), lookAlikes }

  return rows.map((row): PreviewRow => {
    const choice = choices[row.rowNo] ?? {}
    if (row.addon !== undefined || row.unreadable !== undefined) return previewAddonRow(row, choice, addonEnv)
    const text = rowText(row.cells)
    const twinOf = firstWithText.get(text)
    if (twinOf === undefined) firstWithText.set(text, row.rowNo)
    const base = baseRow(row)
    const error = (problems: string[]): PreviewRow => ({ ...base, category: 'error', reason: problems[0], problems })

    if (row.extraCells) return error(['This row has more cells than the header has columns.'])
    const { fields, problems } = rowFields(row.cells, context.today)
    if (problems.length) return error(problems)
    const match = matchCharacter(row.cells.character, context.roster)
    if (match.kind === 'skip') return { ...base, category: 'skipped', reason: 'not recorded in the app yet' }

    // "It's another copy" on a row the app already has moves it to the next free id. The look-alike answer (anotherCopy) never does: it was given
    // while the app did not have this id, so a row whose id shows up meanwhile is a Duplicate or a Conflict again.
    let saved = byId.get(row.sourceId)
    let sourceId = row.sourceId
    const newCopy = saved !== undefined && choice.newCopy === true
    if (newCopy) {
      sourceId = nextFreeSourceId(row.sourceId, taken)
      taken.add(sourceId)
      saved = undefined
    }
    const unmatched = match.kind === 'none' || match.kind === 'tie' ? match.kind : undefined
    const picked = choice.pick !== undefined ? roster.get(choice.pick) : undefined
    // The saved award's character, for a row that does not resolve on its own. A new award (another copy) takes it only while the roster has it:
    // the rules want a roster character.
    const prior = byId.get(row.sourceId)
    const remembered = prior?.recipientId !== undefined && (!newCopy || roster.has(prior.recipientId)) ? prior : undefined
    const character = match.kind === 'found' ? { id: match.player.id, name: match.player.name, fullName: fullNameOf(match.player), how: 'roster' as const }
      : picked ? { id: picked.id, name: picked.name, fullName: fullNameOf(picked), how: 'picked' as const }
        : remembered?.recipientId !== undefined ? { id: remembered.recipientId, name: roster.get(remembered.recipientId)?.name ?? remembered.recipient, fullName: fullName(remembered.recipientId, remembered.recipient), how: 'remembered' as const }
          : undefined
    const shown = { ...base, sourceId, newCopy, ...(unmatched ? { unmatched } : {}), ...(character ? { character: { id: character.id, fullName: character.fullName, how: character.how } } : {}) }
    if (!character) return { ...shown, category: 'unmatched', reason: unmatchedText(row.cells.character, unmatched ?? 'none') }

    const award = (phaseNo: number): NewImportedAward => {
      const { item, encounter, awardedAt, awardNote, decision, itemId, recordedBy } = fields
      return {
        item, encounter, recipient: character.name, recipientId: character.id, awardedAt, awardNote, decision, phaseNo,
        sourceKind: 'sheet', sourceId,
        ...(itemId !== undefined ? { itemId } : {}),
        ...(recordedBy !== undefined ? { recordedBy } : {}),
      }
    }

    if (saved) {
      const kept = award(phaseNoOf(saved))
      const conflicts = differences(saved, kept, fullName, character.fullName)
      const changed = changeInApp(saved, context.lastChanges)
      if (!conflicts.length) return { ...shown, category: 'duplicate', award: kept, saved, ...changed, reason: 'already imported' }
      const answer = answerFor(choice.conflict, conflicts)
      const outcome = answer === undefined ? 'none' : Object.values(answer).includes('import') ? 'change' : 'keep'
      const reason = `differs from the app: ${conflicts.map((diff) => CONFLICT_LABELS[diff.field].toLowerCase()).join(', ')}`
      return { ...shown, category: 'conflict', award: kept, saved, conflicts, ...changed, reason, ...(answer ? { answer } : {}), outcome }
    }

    const phase = importPhase(context.settings, fields.awardedAt, intoFinished)
    if ('problem' in phase) return { ...error([phase.problem]), sourceId, newCopy }
    const created = award(phase.phaseNo)
    if (newCopy) return { ...shown, award: created, reason: 'another copy', ...startTicked(choice, true) }
    if (twinOf !== undefined) return { ...shown, category: 'possible-duplicate', award: created, twinOf, reason: `the same as row ${twinOf}`, ...startTicked(choice, choice.anotherCopy === true) }
    const lookAlike = possibleDuplicate(created, lookAlikes) as SavedAward | undefined
    if (lookAlike) return { ...shown, category: 'possible-duplicate', award: created, lookAlike, reason: `Recorded ${howRecorded(lookAlike)} on ${lookAlike.awardedAt}`, ...startTicked(choice, choice.anotherCopy === true) }
    return { ...shown, award: created, ...startTicked(choice, true) }
  })
}

/**
 * The Recorded by a row shows. On a row the app already has (Duplicate, Conflict, Stale), the saved award's, or none: an import never adds or changes
 * it, so the copy's would claim what isn't stored. Otherwise the row's own.
 */
export function recordedByShown(row: Pick<PreviewRow, 'saved' | 'cells'>): string {
  return row.saved ? row.saved.recordedBy ?? '' : row.cells.recordedBy
}

/** The choices with every Conflict row answered the same way ("Keep the app's for all", "Use the import's for all"). Single rows can still change after. */
export function answerAllConflicts(preview: readonly PreviewRow[], answer: ConflictAnswer, choices: ImportChoices = {}): ImportChoices {
  const next: Record<number, RowChoice> = { ...choices }
  for (const row of preview) if (row.category === 'conflict') next[row.rowNo] = { ...next[row.rowNo], conflict: answer }
  return next
}

/**
 * Which "It's another copy" control a row offers: Skip or It's another copy on a Possible duplicate (anotherCopy); the link on a spreadsheet row whose
 * id the app already has, Duplicate or Conflict (newCopy), because a second copy uploaded on its own meets the first copy's award, and its Decided by
 * or note may differ (design section 6, worked example 3); or the link that takes newCopy back. An addon row's id is unique forever, so an addon row
 * the app has is never another copy.
 */
export function copyControl(row: Pick<PreviewRow, 'category' | 'newCopy' | 'addon'>): 'look-alike' | 'new-copy' | 'undo' | undefined {
  if (row.newCopy) return 'undo'
  if (row.category === 'possible-duplicate') return 'look-alike'
  if (row.addon) return undefined
  return row.category === 'duplicate' || row.category === 'conflict' ? 'new-copy' : undefined
}

/** What "It's another copy" (on) and "Not another copy" (off) choose on a Duplicate or Conflict row: the row starts ticked, and a conflict answer is dropped. */
export const newCopyChoice = (on: boolean): RowChoice => ({ newCopy: on, tick: undefined, conflict: undefined })

// Saving (design section 7, Conflicts).

/**
 * One audited edit of an award the app has (guildApi correctAward, or removeAward when it removes the award), with its Log reason. `outcome` is
 * 'change' for a conflict answered with the import's version, at least in part, and 'keep' for an addon row whose newer revision is recorded while
 * the app's version is kept.
 */
export type ImportEdit = { rowNo: number; award: SavedAward; changes: AwardChanges; reason: string; action: 'edit' | 'remove'; outcome: 'change' | 'keep' }

export type ImportPlan = {
  /** New awards, one batch each (guildApi importAward). */
  imports: { rowNo: number; award: NewImportedAward }[]
  /** Conflicts answered with the import's version, and the app's versions kept over a newer addon copy: one audited edit each. */
  edits: ImportEdit[]
  /**
   * Conflict rows where the app's version is kept and nothing is written: a spreadsheet row has no revision to record, and an addon copy of the
   * revision the app took has none to raise.
   */
  kept: number[]
  /** Every other row: unticked, Error, Skipped, Duplicate, Unmatched and unanswered Conflict rows. */
  notSaved: number[]
  /** `keep` counts every row whose app version is kept, written or not; `writes` is how many writes saving makes. */
  counts: { save: number; change: number; keep: number; notSaved: number; writes: number }
  /** The confirm dialog's sentence, for example "Save 3 awards, change 1, keep the app's for 1; 5 rows will not be saved". */
  summary: string
}

/** The revision an addon row's write records, when it is newer than the one the app took; none for a spreadsheet row or an older or equal copy. */
function newerRev(row: Pick<PreviewRow, 'addon' | 'saved'>): number | undefined {
  return row.addon && row.saved && row.addon.rev > (row.saved.sourceRev ?? 0) ? row.addon.rev : undefined
}

/** Whether a Conflict row's answer keeps any differing field from the app: "Pick per field" with both answers. */
const keepsAny = (answer: PreviewRow['answer']) => Object.values(answer ?? {}).includes('app')

/**
 * The Log reason of an answered Conflict row that takes the import's version, at least in part (design, Conflicts). An addon row's answer that also
 * keeps a field from the app has the reasons that say so, which count as a keep the next time the same award is imported.
 */
function changeReason(row: Pick<PreviewRow, 'answer' | 'addon'>, removing: boolean): string {
  if (!row.addon) return IMPORT_REASONS.sheetChange
  const partly = keepsAny(row.answer)
  if (removing) return partly ? IMPORT_REASONS.addonPartRemoved : IMPORT_REASONS.addonRemoved
  return partly ? IMPORT_REASONS.addonPartChange : IMPORT_REASONS.addonChange
}

/**
 * What an answered Conflict row changes: each field answered with the import's version. Restoring a removed award clears its reason too; an addon
 * row removed in the game removes the award, with the removal's Log reason (changeReason) as its reason. An addon row's change also records its
 * revision (`sourceRev`) when it is newer than the one the app took.
 */
export function conflictChanges(row: Pick<PreviewRow, 'award' | 'answer' | 'addon' | 'saved'>): AwardChanges {
  const changes: AwardChanges = {}
  const { award, answer } = row
  if (!award || !answer) return changes
  if (answer.character === 'import') Object.assign(changes, { recipient: award.recipient, recipientId: award.recipientId })
  if (answer.raidDate === 'import') changes.awardedAt = award.awardedAt
  if (answer.decision === 'import') changes.decision = award.decision
  if (answer.note === 'import') changes.awardNote = award.awardNote
  if (answer.removed === 'import') {
    Object.assign(changes, row.addon?.removed ? { status: 'removed', removedReason: changeReason(row, true) } : { status: 'active', removedReason: undefined })
  }
  const rev = newerRev(row)
  if (rev !== undefined) changes.sourceRev = rev
  return changes
}

const count = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`
const capitalized = (text: string) => text[0].toUpperCase() + text.slice(1)

/** What the preview calls each line: a spreadsheet's rows, an addon string's awards. */
export type ImportUnit = 'row' | 'award'

/** The sentence the confirm dialog repeats before anything is written. `unit` names the lines that are not saved. */
export function importSummary(counts: Pick<ImportPlan['counts'], 'save' | 'change' | 'keep' | 'notSaved'>, unit: ImportUnit = 'row'): string {
  const parts = [
    ...(counts.save ? [`save ${count(counts.save, 'award', 'awards')}`] : []),
    ...(counts.change ? [`change ${counts.change}`] : []),
    ...(counts.keep ? [`keep the app's for ${counts.keep}`] : []),
  ]
  const saving = parts.join(', ')
  const left = counts.notSaved ? `${count(counts.notSaved, unit, `${unit}s`)} will not be saved` : ''
  const text = [saving, left].filter(Boolean).join('; ')
  return text ? capitalized(text) : 'Nothing to save'
}

/**
 * The Save button's words: what saving writes. Keeping the app's version over a newer addon copy is a write too (it records the copy's revision), so
 * it is named whenever saving makes one, beside the saves and changes; a keep that writes nothing is left out.
 */
export function saveLabel(counts: ImportPlan['counts']): string {
  const keeps = counts.writes - counts.save - counts.change
  const parts = [
    ...(counts.save ? [`save ${count(counts.save, 'award', 'awards')}`] : []),
    ...(counts.change ? [counts.save ? `change ${counts.change}` : `change ${count(counts.change, 'award', 'awards')}`] : []),
    ...(keeps > 0 ? [`keep the app's for ${keeps}`] : []),
  ]
  return parts.length ? capitalized(parts.join(', ')) : 'Save'
}

/**
 * The writes the leader's choices call for, and the counts the confirm dialog shows. Nothing is written here.
 * - A spreadsheet row's change is an edit with the reason "Changed by an import from the spreadsheet"; keeping the app's version writes nothing.
 * - An addon row's change is an edit with the reason "Changed by an import from the addon", or a removal with "Removed in the addon" when it takes the
 *   addon's removal; either records the row's revision. Answered per field, keeping some fields from the app, either reason adds "keeping some of
 *   the app's version" (changeReason). Keeping the app's version over a newer copy is an edit that only records the revision, with the reason "Kept
 *   the app's version over an import". Each of these keeps means the same copy doesn't ask again (design case 17).
 */
export function planImport(rows: readonly IdentifiedRow[], context: ImportContext, choices: ImportChoices = {}): ImportPlan {
  const plan: Omit<ImportPlan, 'counts' | 'summary'> = { imports: [], edits: [], kept: [], notSaved: [] }
  for (const row of previewImport(rows, context, choices)) {
    if (row.outcome === 'import' && row.award) plan.imports.push({ rowNo: row.rowNo, award: row.award })
    else if (row.outcome === 'change' && row.saved) {
      const changes = conflictChanges(row)
      const removing = changes.status === 'removed'
      const reason = changeReason(row, removing)
      plan.edits.push({ rowNo: row.rowNo, award: row.saved, changes, reason, action: removing ? 'remove' : 'edit', outcome: 'change' })
    } else if (row.outcome === 'keep') {
      const rev = row.saved ? newerRev(row) : undefined
      if (row.saved && rev !== undefined) plan.edits.push({ rowNo: row.rowNo, award: row.saved, changes: { sourceRev: rev }, reason: IMPORT_REASONS.kept, action: 'edit', outcome: 'keep' })
      else plan.kept.push(row.rowNo)
    } else plan.notSaved.push(row.rowNo)
  }
  const changed = plan.edits.filter((edit) => edit.outcome === 'change').length
  const counts = { save: plan.imports.length, change: changed, keep: plan.kept.length + plan.edits.length - changed, notSaved: plan.notSaved.length, writes: plan.imports.length + plan.edits.length }
  const unit: ImportUnit = rows.some((row) => row.addon !== undefined || row.unreadable !== undefined) ? 'award' : 'row'
  return { ...plan, counts, summary: importSummary(counts, unit) }
}
