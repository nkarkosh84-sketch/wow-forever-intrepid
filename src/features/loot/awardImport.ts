import type { AwardChanges, AwardRecord, NewImportedAward } from '../../guildApi.ts'
import type { AuditEntry } from '../../shared/game/lootAudit.ts'
import { currentPhaseNo, hasPhaseStarts, phaseNoOf, phaseOfDate, phaseStartOf, type PhaseSettings } from '../../shared/game/phases.ts'
import { DECISIONS, encounterOf, isRealDate, MANUAL_ENCOUNTER_MAX, MANUAL_ITEM_MAX, MANUAL_NOTE_MAX, possibleDuplicate, SEPARATOR } from './manualAward.ts'
import type { SheetCells, SheetField, SheetRow } from './sheetReader.ts'

// Importing awards from the guild's spreadsheet (LOOT-005, docs/design/award-import.md). The rows sheetReader.ts reads become manual awards, each
// with a fixed source id that is also its document id, sorted into the preview's categories against the awards the app already has, and, once a
// leader has made the choices, turned into the writes: new awards (one batch each, with their Log entry) and audited edits for conflicts. Pure, with
// no React or Firebase, so Node tests it; the only thing it asks of its environment is Web Crypto, for the ids. The rules have the last word
// (validManualAward, validAwardEdit): this file says what the preview shows and what saving would write.

// The award an import writes, and its import fields, are guildApi's (NewImportedAward, AwardRecord): one definition for the importer, importAward and
// the rules. Only the spreadsheet is read so far; the addon's awards string comes later (design section 8).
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
export const RECORDED_BY_MAX = 60
/** The largest item id the rules accept (validGameId). */
export const ITEM_ID_MAX = 100_000_000
/** What a leader writes in Character for an item nobody received. The preview skips those rows until the app has awards without a recipient. */
export const SKIPPED_CHARACTERS = ['Disenchant', 'Guild bank'] as const

/** The reason each audited edit of an import carries in the Log (design, Conflicts). Only the spreadsheet's is used so far. */
export const IMPORT_REASONS = {
  sheetChange: 'Changed by an import from the spreadsheet',
  addonChange: 'Changed by an import from the addon',
  addonRemoved: 'Removed in the addon',
  kept: "Kept the app's version over an import",
} as const

export const BEFORE_CURRENT_PHASE = 'This raid date is before the current phase started. It can be imported when saving into a finished phase is allowed.'
export const BEFORE_DATED_PHASES = 'This raid date is before the phases that have a start date. Add the earlier start dates under Start dates in Settings first.'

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

export type IdentifiedRow = SheetRow & { sourceId: string }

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

// The preview (design section 7).

export type ImportCategory = 'new' | 'duplicate' | 'possible-duplicate' | 'unmatched' | 'skipped' | 'error' | 'conflict'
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
  /** The roster character the row resolved to: matched by name, picked by a leader, or remembered from the saved award with this id. */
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

export type ImportContext = {
  roster: readonly RosterCharacter[]
  /** Every award the app holds, removed ones included. */
  awards: readonly SavedAward[]
  settings: Pick<PhaseSettings, 'phaseHistory' | 'phaseStarts'>
  /** The upload day, "YYYY-MM-DD" (the app passes easternDateOf(Date.now())). The model never reads the clock. */
  today: string
  /** Defaults to IMPORT_INTO_FINISHED_PHASE. */
  intoFinishedPhase?: boolean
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
 * revision above 1 counts as a change with no details; so does keeping the app's version, whose entry is the keep, not the change.
 */
function changeInApp(saved: SavedAward, lastChanges: ImportContext['lastChanges']): Pick<PreviewRow, 'changedInApp' | 'appChange'> {
  const rev = saved.rev ?? 0
  if (rev <= 1) return { changedInApp: false }
  const last = lastChanges?.get(saved.id)
  if (!last || last.rev !== rev || last.reason === IMPORT_REASONS.kept) return { changedInApp: true }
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
 * other difference, never a Duplicate.
 */
function differences(saved: SavedAward, award: NewImportedAward, fullName: (id: string | undefined, fallback: string) => string, importName: string): ConflictDiff[] {
  const diffs: ConflictDiff[] = []
  const sameCharacter = saved.recipientId !== undefined ? saved.recipientId === award.recipientId : importKey(saved.recipient) === importKey(award.recipient)
  if (!sameCharacter) diffs.push({ field: 'character', app: fullName(saved.recipientId, saved.recipient), import: importName })
  if (saved.awardedAt !== award.awardedAt) diffs.push({ field: 'raidDate', app: saved.awardedAt, import: award.awardedAt })
  if (saved.decision !== award.decision) diffs.push({ field: 'decision', app: decisionLabel(saved.decision), import: decisionLabel(award.decision) })
  if (saved.awardNote !== award.awardNote) diffs.push({ field: 'note', app: saved.awardNote, import: award.awardNote })
  if (saved.status === 'removed') diffs.push({ field: 'removed', app: saved.removedReason ? `Removed: ${saved.removedReason}` : 'Removed', import: 'Not removed' })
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

/**
 * Every row of the import as the preview shows it, with the leader's choices applied. When a row fits more than one category, the first in this order
 * wins (exchange-v0 section 6.3): Error, Skipped, Duplicate or Conflict (the app has the row's id), Possible duplicate, Unmatched, New.
 * - New rows start ticked. Possible duplicate rows start unticked; Unmatched rows cannot be saved until a leader picks the character, which resolves
 *   them (a picked row then starts ticked, unless it is a Possible duplicate).
 * - A row whose id the app has is a Duplicate ("already imported") when nothing an edit can change differs, else a Conflict, which starts unanswered.
 *   When its Character cell does not resolve on its own, the saved award's character stands in for a pick, so it is never a character conflict.
 * - A row the same as an earlier row of this import is a Possible duplicate of it (the second of a pair); otherwise possibleDuplicate (manualAward.ts)
 *   compares it with the app's awards.
 * - "It's another copy" is two answers: on a Possible duplicate (anotherCopy) it ticks the row under its own id; on a Duplicate or Conflict
 *   (newCopy) it makes the row New under the next free id.
 * - Error, Skipped and Duplicate rows cannot be ticked.
 */
export function previewImport(rows: readonly IdentifiedRow[], context: ImportContext, choices: ImportChoices = {}): PreviewRow[] {
  const byId = new Map(context.awards.map((award) => [award.id, award]))
  const roster = new Map(context.roster.map((player) => [player.id, player]))
  const fullName = (id: string | undefined, fallback: string) => {
    const player = id !== undefined ? roster.get(id) : undefined
    return player ? fullNameOf(player) : fallback
  }
  const taken = new Set<string>([...byId.keys(), ...rows.map((row) => row.sourceId)])
  const firstWithText = new Map<string, number>()
  const intoFinished = context.intoFinishedPhase ?? IMPORT_INTO_FINISHED_PHASE

  return rows.map((row): PreviewRow => {
    const choice = choices[row.rowNo] ?? {}
    const text = rowText(row.cells)
    const twinOf = firstWithText.get(text)
    if (twinOf === undefined) firstWithText.set(text, row.rowNo)
    const base: PreviewRow = { rowNo: row.rowNo, cells: row.cells, category: 'new', sourceId: row.sourceId, reason: '', problems: [], conflicts: [], changedInApp: false, tickable: false, ticked: false, newCopy: false, outcome: 'none' }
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
    const startTicked = (ticked: boolean) => {
      const now = choice.tick ?? ticked
      return { tickable: true, ticked: now, outcome: now ? 'import' as const : 'none' as const }
    }
    if (newCopy) return { ...shown, award: created, reason: 'another copy', ...startTicked(true) }
    if (twinOf !== undefined) return { ...shown, category: 'possible-duplicate', award: created, twinOf, reason: `the same as row ${twinOf}`, ...startTicked(choice.anotherCopy === true) }
    const lookAlike = possibleDuplicate(created, context.awards) as SavedAward | undefined
    if (lookAlike) return { ...shown, category: 'possible-duplicate', award: created, lookAlike, reason: `Recorded ${howRecorded(lookAlike)} on ${lookAlike.awardedAt}`, ...startTicked(choice.anotherCopy === true) }
    return { ...shown, award: created, ...startTicked(true) }
  })
}

/** The choices with every Conflict row answered the same way ("Keep the app's for all", "Use the import's for all"). Single rows can still change after. */
export function answerAllConflicts(preview: readonly PreviewRow[], answer: ConflictAnswer, choices: ImportChoices = {}): ImportChoices {
  const next: Record<number, RowChoice> = { ...choices }
  for (const row of preview) if (row.category === 'conflict') next[row.rowNo] = { ...next[row.rowNo], conflict: answer }
  return next
}

/**
 * Which "It's another copy" control a row offers: Skip or It's another copy on a Possible duplicate (anotherCopy); the link on a row whose id the app
 * already has, Duplicate or Conflict (newCopy), because a second copy uploaded on its own meets the first copy's award, and its Decided by or note may
 * differ (design section 6, worked example 3); or the link that takes newCopy back.
 */
export function copyControl(row: Pick<PreviewRow, 'category' | 'newCopy'>): 'look-alike' | 'new-copy' | 'undo' | undefined {
  if (row.newCopy) return 'undo'
  if (row.category === 'possible-duplicate') return 'look-alike'
  return row.category === 'duplicate' || row.category === 'conflict' ? 'new-copy' : undefined
}

/** What "It's another copy" (on) and "Not another copy" (off) choose on a Duplicate or Conflict row: the row starts ticked, and a conflict answer is dropped. */
export const newCopyChoice = (on: boolean): RowChoice => ({ newCopy: on, tick: undefined, conflict: undefined })

// Saving (design section 7, Conflicts).

export type ImportPlan = {
  /** New awards, one batch each (guildApi importAward). */
  imports: { rowNo: number; award: NewImportedAward }[]
  /** Conflicts answered with the import's version, at least in part: one audited edit each (guildApi correctAward), with its reason. */
  edits: { rowNo: number; award: SavedAward; changes: AwardChanges; reason: string }[]
  /** Conflict rows where the app's version is kept. A spreadsheet row has no revision to record, so keeping writes nothing. */
  kept: number[]
  /** Every other row: unticked, Error, Skipped, Duplicate, Unmatched and unanswered Conflict rows. */
  notSaved: number[]
  counts: { save: number; change: number; keep: number; notSaved: number }
  /** The confirm dialog's sentence, for example "Save 3 awards, change 1, keep the app's for 1; 5 rows will not be saved". */
  summary: string
}

/** What an answered Conflict row changes: each field answered with the import's version. Restoring a removed award clears its reason too. */
export function conflictChanges(row: Pick<PreviewRow, 'award' | 'answer'>): AwardChanges {
  const changes: AwardChanges = {}
  const { award, answer } = row
  if (!award || !answer) return changes
  if (answer.character === 'import') Object.assign(changes, { recipient: award.recipient, recipientId: award.recipientId })
  if (answer.raidDate === 'import') changes.awardedAt = award.awardedAt
  if (answer.decision === 'import') changes.decision = award.decision
  if (answer.note === 'import') changes.awardNote = award.awardNote
  if (answer.removed === 'import') Object.assign(changes, { status: 'active', removedReason: undefined })
  return changes
}

const count = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`

/** The sentence the confirm dialog repeats before anything is written. */
export function importSummary(counts: ImportPlan['counts']): string {
  const parts = [
    ...(counts.save ? [`save ${count(counts.save, 'award', 'awards')}`] : []),
    ...(counts.change ? [`change ${counts.change}`] : []),
    ...(counts.keep ? [`keep the app's for ${counts.keep}`] : []),
  ]
  const saving = parts.join(', ')
  const left = counts.notSaved ? `${count(counts.notSaved, 'row', 'rows')} will not be saved` : ''
  const text = [saving, left].filter(Boolean).join('; ')
  return text ? text[0].toUpperCase() + text.slice(1) : 'Nothing to save'
}

/** The writes the leader's choices call for, and the counts the confirm dialog shows. Nothing is written here. */
export function planImport(rows: readonly IdentifiedRow[], context: ImportContext, choices: ImportChoices = {}): ImportPlan {
  const plan: Omit<ImportPlan, 'counts' | 'summary'> = { imports: [], edits: [], kept: [], notSaved: [] }
  for (const row of previewImport(rows, context, choices)) {
    if (row.outcome === 'import' && row.award) plan.imports.push({ rowNo: row.rowNo, award: row.award })
    else if (row.outcome === 'change' && row.saved) plan.edits.push({ rowNo: row.rowNo, award: row.saved, changes: conflictChanges(row), reason: IMPORT_REASONS.sheetChange })
    else if (row.outcome === 'keep') plan.kept.push(row.rowNo)
    else plan.notSaved.push(row.rowNo)
  }
  const counts = { save: plan.imports.length, change: plan.edits.length, keep: plan.kept.length, notSaved: plan.notSaved.length }
  return { ...plan, counts, summary: importSummary(counts) }
}
