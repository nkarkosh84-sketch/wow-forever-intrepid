// What the addon's rolls (attendanceString.ts) mean for a raid's attendance list (RAID-005; docs/spec/exchange-v0.md section 16.2): who came from the
// start, late or never, the change to each row, and the words beside it. Pure, so Node tests it. It only changes the editor's draft: a leader sees every
// row, can change any of them, and saves. Who left early or missed a boss stands beside the row and is saved with it as a note: it changes no mark.
import type { PlayerRecord } from '../../shared/game/players.ts'
import { dropsNameKey as nameKey } from '../../shared/game/dropsString.ts'
import { ATTENDANCE_CATEGORIES, ATTENDANCE_SEEN_MAX, attendanceCredit, attendanceRecordId, isBenchCategory, type AttendanceRun, type LateStep } from '../../shared/raids/attendance.ts'
import { editorRowCredit, rosterPersonKey, rowFromRoster, type EditorRow } from './attendanceRows.ts'
import { runOfRoll } from './attendanceRuns.ts'
import type { AttendanceRoll, RollPerson } from './attendanceString.ts'

type RosterCharacter = Pick<PlayerRecord, 'id' | 'name' | 'surname' | 'className' | 'specialization' | 'role' | 'linkedUid' | 'mainId'>
/** A time of a roll (seconds) as a leader reads it: "8:07 PM". */
type Say = (seconds: number) => string
export type RollTone = 'good' | 'warn' | 'bad' | 'muted'
type Mark = 'in' | 'late' | 'bench' | 'absent'
/** `plain`: the words say no more than this mark does. */
export type RollWords = { text: string; tone: RollTone; plain?: Mark }
type Standing = { character: RosterCharacter; mark: Mark; lateStep: LateStep | null; words: RollWords }

/** The rolls of the open raid (`run`, one of the night's `runs`) among those pasted, and the others: another team's or size's, or another night's. */
export function rollsOfRun<T extends { roll: AttendanceRoll }>(raidId: string, run: AttendanceRun | null, runs: readonly (AttendanceRun | null)[], pasted: readonly T[]): { mine: T[]; others: T[] } {
  const isMine = ({ roll }: T) => {
    const found = roll.raid.id === raidId ? runOfRoll(roll, runs) : undefined
    return found !== undefined && attendanceRecordId(raidId, found) === attendanceRecordId(raidId, run)
  }
  return { mine: pasted.filter(isMine), others: pasted.filter((one) => !isMine(one)) }
}

const rollKey = (roll: AttendanceRoll) => `${roll.raid.size ?? ''}|${nameKey(roll.team)}`

/** The rolls with the pasted ones added. A team's raid has one roll: the copy made last, whichever was pasted first. */
export function addRolls<T extends { roll: AttendanceRoll }>(kept: readonly T[], pasted: readonly T[]): T[] {
  const byRaid = new Map<string, T>()
  for (const one of [...kept, ...pasted]) {
    const there = byRaid.get(rollKey(one.roll))
    if (!there || one.roll.at >= there.roll.at) byRaid.set(rollKey(one.roll), one)
  }
  return [...byRaid.values()].sort((left, right) => left.roll.start - right.roll.start)
}

/** "20-player Test Summit, Green Team". */
export const rollName = (roll: AttendanceRoll) => `${[roll.raid.size ? `${roll.raid.size}-player` : '', roll.raid.name?.trim() ?? ''].filter(Boolean).join(' ') || 'Raid'}, ${roll.team}`

/** "20-player Test Summit, Green Team: started 8:07 PM, 3 of 5 there at the start, 2 bosses". */
export function rollLine(roll: AttendanceRoll, say: Say): string {
  const team = roll.people.filter((person) => person.list === 'team')
  const bosses = roll.checks.filter((check) => check.kind === 'boss').length
  return `${rollName(roll)}: started ${say(roll.start)}, ${team.filter((person) => person.there.includes(1)).length} of ${team.length} there at the start, ${bosses} ${bosses === 1 ? 'boss' : 'bosses'}`
}

/** Whole minutes after the start, never 0. */
const minutesLate = (roll: AttendanceRoll, first: number) => Math.max(1, Math.floor((first - roll.start) / 60))
const lateStepOf = (minutes: number): LateStep => minutes < 15 ? 'under-15' : minutes <= 60 ? '15-60' : 'over-60'

/** How one person stands in one roll. Nobody is late who was not expected: somebody of the bench, or on neither list, is In when they came at all. */
function standingOf(roll: AttendanceRoll, person: RollPerson, say: Say): Omit<Standing, 'character'> {
  const { first, there, list } = person
  if (first === undefined) {
    if (list === 'team') return { mark: 'absent', lateStep: null, words: { text: 'not here', tone: 'bad', plain: 'absent' } }
    return { mark: 'bench', lateStep: null, words: person.asked === undefined ? { text: 'bench', tone: 'muted', plain: 'bench' } : { text: `bench, asked ${say(person.asked)}`, tone: 'muted' } }
  }
  const nameOf = (n: number) => { const check = roll.checks[n - 1]; return check.kind === 'start' ? 'the start' : check.kind === 'look' ? 'a check' : check.name?.trim() || 'a boss' }
  const parts: string[] = []
  const late = list === 'team' && !there.includes(1) ? minutesLate(roll, first) : null
  if (late !== null) parts.push(`${late} min late`)
  else if (!there.includes(1)) parts.push(`joined ${say(first)}`)
  const lastThere = there.at(-1)
  const missed = roll.checks.map((_, index) => index + 1).filter((n) => n > (there[0] ?? Infinity) && n < (lastThere ?? 0) && !there.includes(n))
  if (missed.length) parts.push(missed.length === 1 ? `missed ${nameOf(missed[0])}` : `missed ${missed.length} checks`)
  const left = lastThere !== roll.checks.length && (person.last ?? first) <= roll.checks[roll.checks.length - 1].at
  if (left) parts.push(lastThere !== undefined && roll.checks[lastThere - 1].kind !== 'look' ? `left after ${nameOf(lastThere)}` : `left ${say(person.last ?? first)}`)
  return {
    mark: late === null ? 'in' : 'late',
    lateStep: late === null ? null : lateStepOf(late),
    words: parts.length ? { text: parts.join(', '), tone: late !== null || missed.length || left ? 'warn' : 'good' } : { text: 'from the start', tone: 'good', plain: 'in' },
  }
}

/** Two entries of one person in one roll (a main and an alt): there whenever either was, and on the team when either is. */
function joined(left: RollPerson, right: RollPerson): RollPerson {
  const least = (a?: number, b?: number) => a === undefined ? b : b === undefined ? a : Math.min(a, b)
  const list = left.list === 'team' || right.list === 'team' ? 'team' : left.list ?? right.list
  const last = left.last === undefined ? right.last : right.last === undefined ? left.last : Math.max(left.last, right.last)
  return { name: left.name, list, asked: least(left.asked, right.asked), first: least(left.first, right.first), last, there: [...new Set([...left.there, ...right.there])].sort((a, b) => a - b) }
}

type Unplaced = { /** The roster has no surname for them, so the addon could not see them. */ noSurname: string[]; notOnRoster: string[]; twoOfThem: string[] }
type Reading = { standings: Map<string, Standing>; unplaced: Unplaced }

function readRoll(roll: AttendanceRoll, roster: readonly RosterCharacter[], say: Say): Reading {
  const byId = new Map(roster.map((character) => [character.id, character]))
  const byName = new Map<string, RosterCharacter[]>()
  for (const character of roster) {
    if (!nameKey(character.surname ?? '')) continue // (never by the first name alone: section 2)
    const key = nameKey(`${character.name} ${character.surname}`)
    byName.set(key, [...byName.get(key) ?? [], character])
  }
  const unplaced: Unplaced = { noSurname: [], notOnRoster: [], twoOfThem: [] }
  const people = new Map<string, { character: RosterCharacter; most: number; person: RollPerson }>()
  for (const person of roll.people) {
    if (!person.list && person.first === undefined) continue // (on neither list and never seen: nothing to tell)
    const realm = person.list ? -1 : person.name.lastIndexOf('-') // (the game may end a guest's name with a realm)
    const found = byName.get(nameKey(person.name)) ?? (realm > 0 ? byName.get(nameKey(person.name.slice(0, realm))) : undefined) ?? []
    if (found.length !== 1) {
      const names = found.length ? unplaced.twoOfThem : person.list && !nameKey(person.name).includes(' ') ? unplaced.noSurname : unplaced.notOnRoster
      names.push(person.name)
      continue
    }
    const key = rosterPersonKey(found[0], byId)
    const before = people.get(key)
    // The character they played: the one seen at more checks, else the one listed first.
    const played = !before || person.there.length > before.most ? { character: found[0], most: person.there.length } : before
    people.set(key, { character: played.character, most: played.most, person: before ? joined(before.person, person) : person })
  }
  return { standings: new Map([...people].map(([key, { character, person }]) => [key, { character, ...standingOf(roll, person, say) }])), unplaced }
}

// (missing as one of the team says more than waiting on the other raid's bench)
const RANK: Record<Mark, number> = { in: 4, late: 3, absent: 2, bench: 1 }
/** The better of two results for one person in one raid, as the grid counts two rows of one person. */
function better(left: Standing, right: Standing): Standing {
  const difference = RANK[right.mark] - RANK[left.mark] || (attendanceCredit('late', right.lateStep) ?? 0) - (attendanceCredit('late', left.lateStep) ?? 0)
  return difference > 0 ? right : left
}

/** Every person of the rolls and how they stand in all of them together. `sized`: the words say which raid (the 40 or a 20, or the team when two have one size) they are about. */
function readRolls(rolls: readonly AttendanceRoll[], roster: readonly RosterCharacter[], say: Say, sized: boolean): Reading {
  const standings = new Map<string, Standing>()
  const unplaced: Unplaced = { noSurname: [], notOnRoster: [], twoOfThem: [] }
  for (const roll of rolls) {
    const one = readRoll(roll, roster, say)
    const which = roll.raid.size !== undefined && rolls.every((other) => other === roll || other.raid.size !== roll.raid.size) ? roll.raid.size : roll.team
    for (const name of ['noSurname', 'notOnRoster', 'twoOfThem'] as const) unplaced[name] = [...new Set([...unplaced[name], ...one.unplaced[name]])]
    for (const [key, standing] of one.standings) {
      const words = sized || rolls.length > 1 ? { ...standing.words, text: `${which}: ${standing.words.text}` } : standing.words
      const before = standings.get(key)
      standings.set(key, before
        ? { ...better(before, standing), words: { text: `${before.words.text} · ${words.text}`, tone: before.words.tone === words.tone ? words.tone : 'warn', ...(before.words.plain && before.words.plain === words.plain ? { plain: words.plain } : {}) } }
        : { ...standing, words })
    }
  }
  return { standings, unplaced }
}

/** The person a row is about today, under the key it was saved with or its character's (as "Add from the roster" looks them up). */
function standingOfRow(row: Pick<EditorRow, 'key' | 'characterId'>, standings: ReadonlyMap<string, Standing>, byId: ReadonlyMap<string, RosterCharacter>): Standing | undefined {
  const character = byId.get(row.characterId)
  return standings.get(row.key) ?? (character ? standings.get(rosterPersonKey(character, byId)) : undefined)
}

const isHere = (row: Pick<EditorRow, 'category'>) => row.category === 'in' || row.category === 'late'

export type FillOptions = {
  roster: readonly RosterCharacter[]
  displayNames: ReadonlyMap<string, string>
  /**
   * For a correction of a raid with more than one size: a row is never made worse. The record may already count the raid this roll is not about (In from the
   * 40, and never on the 20), and it does not say which.
   */
  neverLower: boolean
}

/**
 * The editor's rows after the rolls: `before` are the rolls used already, `rolls` all of them now. Only people whose result the new rolls change are touched,
 * so what a leader set by hand since the last paste stays. In, Late with its step, or for somebody of the team who was never seen, Absent, last-minute when
 * the row said In or Late (any other mark says more than the roll knows). A bench player who was never seen keeps their mark, and "ready" is never ticked.
 */
export function fillFromRolls(rows: readonly EditorRow[], before: readonly AttendanceRoll[], rolls: readonly AttendanceRoll[], { roster, displayNames, neverLower }: FillOptions): { rows: EditorRow[]; changed: number } {
  const say = () => ''
  const byId = new Map(roster.map((character) => [character.id, character]))
  const old = readRolls(before, roster, say, false).standings
  const next = [...rows]
  let changed = 0
  for (const [key, standing] of readRolls(rolls, roster, say, false).standings) {
    const { mark, lateStep, character } = standing
    const known = old.get(key)
    if (known && known.mark === mark && known.lateStep === lateStep && known.character.id === character.id) continue
    const places = next.flatMap((row, index) => {
      const rowCharacter = byId.get(row.characterId)
      return row.key === key || row.characterId === character.id || (rowCharacter && rosterPersonKey(rowCharacter, byId) === key) ? [index] : []
    })
    const place = places.find((index) => next[index].characterId === character.id) ?? places.find((index) => next[index].key === key) ?? places[0]
    const fresh = rowFromRoster(character, roster, displayNames)
    if (place === undefined) {
      next.push({ ...fresh, category: mark === 'bench' ? 'bench-guild' : mark === 'absent' ? 'absent-last-minute' : mark, lateStep })
      changed++
      continue
    }
    const row = next[place]
    if (mark === 'bench' || (mark === 'absent' && !isHere(row))) continue
    const category = mark === 'absent' ? 'absent-last-minute' : mark
    const played = mark !== 'absent' && row.characterId !== character.id
      ? { characterId: fresh.characterId, characterName: fresh.characterName, className: fresh.className, specialization: fresh.specialization, role: fresh.role }
      : {}
    const filled: EditorRow = { ...row, ...played, category, lateStep: mark === 'late' ? lateStep : row.lateStep }
    if (neverLower) {
      const gain = (editorRowCredit(filled) ?? 0) - (editorRowCredit(row) ?? 0) || ATTENDANCE_CATEGORIES.indexOf(row.category) - ATTENDANCE_CATEGORIES.indexOf(filled.category)
      if (row.category !== 'not-counted' && gain <= 0) continue
    }
    if (JSON.stringify(filled) === JSON.stringify(row)) continue
    next[place] = filled
    changed++
  }
  return { rows: next, changed }
}

export type RollNotes = {
  /** What the rolls say about each row, by its key. */
  words: Map<string, RollWords>
  unplaced: Unplaced
  /** Rows that are In or Late though the rolls never saw the person. */
  neverSeen: string[]
  /** Rows that are In or Late and not in the rolls at all. Somebody with no surname is in `unplaced` instead. */
  notInRolls: string[]
}

/**
 * What the editor shows beside the rows and above them, worked out again whenever a row changes. `sizes`: the raid's, so the words say which one they are
 * about, and nobody is called missing before there is a roll of each.
 */
export function rollNotes(rows: readonly EditorRow[], rolls: readonly AttendanceRoll[], roster: readonly RosterCharacter[], say: Say, sizes: readonly number[]): RollNotes {
  const byId = new Map(roster.map((character) => [character.id, character]))
  const { standings, unplaced } = readRolls(rolls, roster, say, sizes.length > 1)
  const complete = sizes.length < 2 || sizes.every((size) => rolls.some((roll) => roll.raid.size === size))
  const words = new Map<string, RollWords>()
  const neverSeen: string[] = []
  const notInRolls: string[] = []
  for (const row of rolls.length ? rows : []) {
    const standing = standingOfRow(row, standings, byId)
    if (standing) words.set(row.key, standing.words)
    if (!complete || !isHere(row)) continue
    const character = byId.get(row.characterId)
    if (standing) { if (standing.mark === 'absent' || standing.mark === 'bench') neverSeen.push(row.name) }
    else if (!character || nameKey(character.surname ?? '')) notInRolls.push(row.name)
  }
  return { words, unplaced, neverSeen, notInRolls }
}

/** Whether the row's mark says all that the words do. Where a leader decided otherwise than the roll (In, and it never saw them), it does not. */
function saidByMark({ category }: Pick<EditorRow, 'category'>, { plain }: RollWords): boolean {
  if (plain === 'absent') return category === 'absent-scheduled' || category === 'absent-last-minute' || category === 'not-counted'
  return plain === 'bench' ? isBenchCategory(category) : plain === 'in' && category === 'in'
}

/** The rows with what the rolls saw, for the save: only what the mark alone does not say. A row the rolls say nothing about keeps what was saved with it. */
export function rowsWithSeen(rows: readonly EditorRow[], words: ReadonlyMap<string, RollWords>): EditorRow[] {
  return rows.map((row) => {
    const seen = words.get(row.key)
    if (!seen) return row
    const { text } = seen
    const short = text.length > ATTENDANCE_SEEN_MAX ? `${[...text].slice(0, ATTENDANCE_SEEN_MAX / 2).join('')}...` : text
    return { ...row, seen: saidByMark(row, seen) ? null : short }
  })
}

/** Names in a sentence: "Jorren Ashvale, Ness Coyle and 3 more". */
export function someNames(names: readonly string[], most = 8): string {
  if (names.length <= most) return names.join(', ')
  return `${names.slice(0, most).join(', ')} and ${names.length - most} more`
}
