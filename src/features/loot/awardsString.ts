// The addon's awards string (LOOT-005, docs/spec/exchange-v0.md section 6, docs/design/award-import.md section 8): the second input of Import awards.
// The envelope is read by the reader the importers share (shared/lib/exchangeString.ts, sections 1 to 3); this file adds the awards content check
// (step 9, section 6.1), the same as the reference tool's check_awards (addon/tools/exchange_fixtures.py) plus draft 9's `master` and draft 10's
// `test` (ADDON-004, #221), which the reference tool and this repository's spec get with that work: until then the reference tool reads them as
// unknown fields and passes an award this check refuses for them. It turns every award into a plain object the import model reads (awardImport.ts), and tells a pasted
// string from a pasted sheet. Nothing here knows the guild's data, and nothing is saved: a string is untrusted until its preview is confirmed. No
// runtime imports beyond the envelope reader and the sheet's columns, so Node runs the tests directly.
import { ExchangeReadError, exchangeMessage, isExchangeInt, readEnvelopes } from '../../shared/lib/exchangeString.ts'
import { SHEET_COLUMNS } from './sheetReader.ts'

export type AddonDecision = 'council' | 'roll' | 'other'
export type AddonPseudo = 'disenchant' | 'guild-bank'

/**
 * One award of an awards string, as section 6.1 has it, with only what the importer uses (session, npcId, zoneId and delivery are read, not kept).
 * `master` is draft 9's and `test` draft 10's (ADDON-004, #221), which docs/spec/exchange-v0.md and its fixtures get with that work.
 */
export type AddonAward = {
  /** The addon's award id: unique forever. The app's document id is `addon-` + this. */
  id: string
  /** This copy's revision. It only rises. */
  rev: number
  /** The loot master's local date when it was awarded. */
  date: string
  /** The night's phase, when a night was loaded. */
  phase?: number
  /** The night's raid id (an app raid's document id), when a night was loaded. */
  raid?: string
  itemId: number
  item: string
  /** The roster id, when the recipient matched a roster entry in the game. */
  toId?: string
  /** The recipient's full name as the game showed it, or the pseudo recipient's label. */
  to: string
  pseudo?: AddonPseudo
  /** Required unless the award is a pseudo award. */
  decision?: AddonDecision
  /** The priority it was made from: reference text only, never a line or a snapshot. */
  priority?: string
  /** The boss name. */
  encounter?: string
  /** The name the loot master gave the award's session or raid in the addon (draft 5): the award's place, in the dungeon's stead. */
  label?: string
  /** The full name of the loot master who made the award, as the game showed it (draft 9, ADDON-004): the app's Recorded by. */
  master?: string
  /** Made by the addon's sync test (draft 10, `/im sync test`), never in a raid: the importer never saves it. */
  test?: true
  note?: string
  /** `status: removed`: the loot master removed it in the game. */
  removed: boolean
}

/**
 * One award of the paste, in paste order over every string. `award` is set when the award passed the content check; otherwise `problem` names the
 * fields that failed, and `item` and `to` are what the award had there, when they were text, for the preview to show. `rowNo` counts from 1 over
 * every string pasted, so a second loot master's string numbers on from the first.
 */
export type AddonRead = { rowNo: number; award?: AddonAward; problem?: string; item?: string; to?: string }

const GAME_ID_MAX = 100_000_000
const ID = /^[A-Za-z0-9_-]{1,64}$/
const DATE = /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/
const PSEUDO: readonly unknown[] = ['disenchant', 'guild-bank']
const DECISIONS: readonly unknown[] = ['council', 'roll', 'other']
const HOW: readonly unknown[] = ['master-loot', 'trade', 'manual']

type Loose = Record<string, unknown>
const isObject = (value: unknown): value is Loose => value !== null && typeof value === 'object' && !Array.isArray(value)
const isId = (value: unknown): value is string => typeof value === 'string' && ID.test(value)
const isGameId = (value: unknown): value is number => isExchangeInt(value) && value >= 1 && value <= GAME_ID_MAX
const optional = (value: unknown, test: (value: unknown) => boolean) => value === undefined || test(value)
/**
 * Section 2's text: code points up to the limit, no NUL, and, when required, more than ASCII spaces. Absent is fine when it is not required; blank is
 * fine then too.
 */
function isText(value: unknown, limit: number, required = true): boolean {
  if (value === undefined) return !required
  return typeof value === 'string' && [...value].length <= limit && !value.includes('\u0000') && (!required || value.replace(/^ +| +$/g, '') !== '')
}

/** The fields of an award (with a valid, first-used id) that break section 6.1, in table order; none when it reads. */
export function awardProblems(award: Loose): string[] {
  const failed: string[] = []
  const check = (field: string, ok: boolean) => { if (!ok) failed.push(field) }
  check('rev', isExchangeInt(award.rev) && award.rev >= 1)
  check('session', optional(award.session, isId))
  check('at', isExchangeInt(award.at))
  check('date', typeof award.date === 'string' && DATE.test(award.date))
  check('phase', optional(award.phase, (value) => isExchangeInt(value) && value >= 0))
  check('raid', optional(award.raid, isId))
  check('itemId', isGameId(award.itemId))
  check('item', isText(award.item, 120))
  check('toId', optional(award.toId, isId))
  check('to', isText(award.to, 121))
  check('pseudo', optional(award.pseudo, (value) => PSEUDO.includes(value)) && !(award.pseudo !== undefined && award.toId !== undefined))
  // Every award that is not a pseudo award says how it was decided (draft 3): the importer saves it as a manual award, which needs one.
  check('decision', award.pseudo !== undefined ? optional(award.decision, (value) => DECISIONS.includes(value)) : DECISIONS.includes(award.decision))
  check('priority', optional(award.priority, isId))
  check('encounter', isText(award.encounter, 120, false))
  check('npcId', optional(award.npcId, isGameId))
  check('zoneId', optional(award.zoneId, isGameId))
  check('label', isText(award.label, 60, false))
  // The loot master who made the award (draft 9): when there, 1 to 60 code points, not blank, no NUL. A build before 0.0.48 leaves it out.
  check('master', optional(award.master, (value) => isText(value, 60)))
  // A test award (draft 10): `true` or absent; `false` never gets here (the envelope reader drops it, section 3), so any other value is a row error.
  check('test', optional(award.test, (value) => value === true))
  check('note', isText(award.note, 500, false))
  const delivery = award.delivery
  check('delivery', isObject(delivery) && (delivery.state === 'assigned' || (delivery.state === 'received' && isExchangeInt(delivery.at) && HOW.includes(delivery.how))))
  check('status', optional(award.status, (value) => value === 'removed'))
  return failed
}

const topLevel = (ok: boolean, what: string) => { if (!ok) throw new ExchangeReadError('E_PAYLOAD', what) }

/**
 * Section 6.1's content check (step 9): the row errors in the order met, or E_PAYLOAD for a broken top level. An award is named by its id when that
 * is valid and its first use, else `award:N` (section 2). An id counts as used even when its award is broken, so a later award with it is `award:N`.
 */
export function checkAwards(model: Loose): string[] {
  topLevel(isId(model.id) && isExchangeInt(model.at) && isText(model.by, 60), 'header')
  topLevel(Array.isArray(model.awards), 'awards')
  return readAwards(model).flatMap((checked) => (checked.read.award ? [] : [checked.name]))
}

/** An award as checked: its name in row errors (section 2), and what the preview reads. */
type Checked = { name: string; read: Omit<AddonRead, 'rowNo'> }

/** Every award of one string, checked: the award, or the row error's name and why. */
function readAwards(model: Loose): Checked[] {
  const seen = new Set<string>()
  return (model.awards as unknown[]).map((entry, index): Checked => {
    const id = isObject(entry) ? entry.id : undefined
    const first = isId(id) && !seen.has(id)
    if (isId(id)) seen.add(id)
    if (!isObject(entry)) return { name: `award:${index + 1}`, read: { problem: 'not an award' } }
    const shown = { ...(typeof entry.item === 'string' ? { item: entry.item } : {}), ...(typeof entry.to === 'string' ? { to: entry.to } : {}) }
    if (!first) return { name: `award:${index + 1}`, read: { problem: isId(id) ? 'an id used before in this string' : 'id', ...shown } }
    const failed = awardProblems(entry)
    if (failed.length) return { name: id, read: { problem: failed.join(', '), ...shown } }
    return { name: id, read: { award: awardOf(entry) } }
  })
}

/** The award as the importer reads it: optional fields left out when absent. */
function awardOf(entry: Loose): AddonAward {
  const text = (value: unknown) => (typeof value === 'string' ? value : undefined)
  const award: AddonAward = { id: entry.id as string, rev: entry.rev as number, date: entry.date as string, itemId: entry.itemId as number, item: entry.item as string, to: entry.to as string, removed: entry.status === 'removed' }
  if (isExchangeInt(entry.phase)) award.phase = entry.phase
  if (text(entry.raid) !== undefined) award.raid = entry.raid as string
  if (text(entry.toId) !== undefined) award.toId = entry.toId as string
  if (entry.pseudo !== undefined) award.pseudo = entry.pseudo as AddonPseudo
  if (entry.decision !== undefined) award.decision = entry.decision as AddonDecision
  if (text(entry.priority) !== undefined) award.priority = entry.priority as string
  if (text(entry.encounter) !== undefined) award.encounter = entry.encounter as string
  if (text(entry.label) !== undefined) award.label = entry.label as string
  if (text(entry.master) !== undefined) award.master = entry.master as string
  if (entry.test === true) award.test = true
  if (text(entry.note) !== undefined) award.note = entry.note as string
  return award
}

/** The words an Error row shows for an award the content check rejected. */
export const unreadableText = (problem: string) => `This award can't be read (${problem}). Tell the addon maintainers.`

export type AwardsPaste = { ok: true; strings: number; awards: AddonRead[] } | { ok: false; code: ExchangeReadError['code']; message: string }

/**
 * Every awards string in the pasted text (section 1.1, step 10: two loot masters' strings pasted at once both read), as one list of awards. A paste
 * that fails anywhere fails whole, with the spec's message in plain words, and nothing is imported: a damaged paste is copied again, never half read.
 * A drops or night string is E_KIND, whose message says where that string goes.
 */
export function readAwardsPaste(text: string): AwardsPaste {
  try {
    const strings = readEnvelopes(text, 'awards', checkAwards)
    let rowNo = 0
    const awards = strings.flatMap((one) => readAwards(one.model).map((checked): AddonRead => {
      rowNo += 1
      return { rowNo, ...checked.read }
    }))
    return { ok: true, strings: strings.length, awards }
  } catch (error) {
    if (error instanceof ExchangeReadError) return { ok: false, code: error.code, message: exchangeMessage(error, 'awards') }
    throw error
  }
}

// ---- A string or a sheet

const headerKey = (text: string) => text.trim().toLowerCase()
/** The columns readSheet refuses a sheet without. */
const REQUIRED_HEADERS = SHEET_COLUMNS.filter((column) => column.required).map((column) => headerKey(column.header))

const PREFIX = /IM[0-9]+:/

/**
 * Whether the paste box holds an exchange string or a spreadsheet. A string has an envelope prefix (`IM1:`, or `IM` and another number and `:`, which
 * the reader answers with E_VERSION) somewhere once line breaks and tabs are gone (section 1.1 steps 1 and 2: a string a chat window wrapped, or with
 * words before it, still reads). A sheet whose first row is its header (a row with no prefix in it that holds every required column, as readSheet
 * wants) stays a sheet, even when a note further down happens to hold "IM1:". Words before a string are not a header, even when one of them is a
 * column's name ("Note, here's the string:"). Anything else is read as a sheet, so text that is neither gets the sheet's own message about its headers.
 */
export function pasteKind(text: string): 'string' | 'sheet' {
  const firstLine = text.replace(/^﻿/, '').split(/\r\n|\n|\r/).find((line) => line.trim() !== '') ?? ''
  const cells = new Set(firstLine.split(/[\t,]/).map((cell) => headerKey(cell.trim().replace(/^"|"$/g, ''))))
  const header = !PREFIX.test(firstLine) && REQUIRED_HEADERS.every((name) => cells.has(name))
  return !header && PREFIX.test(text.replace(/[\r\n\t]/g, '')) ? 'string' : 'sheet'
}
