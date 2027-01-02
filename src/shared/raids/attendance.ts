// A raid's attendance (RAID-005): what a Guild or Raid Leader records after a raid, and the one calculation every attendance figure uses. Pure, with no
// runtime imports, so Node tests it and the rules tests build their batches with it. See docs/design/attendance.md.
//
// A scheduled raid can be several raids: the 40, then a 20 for each of two teams. Each of those has a record of its own (an AttendanceRun, and the record's
// id from attendanceRecordId), so somebody on the 40 and on a 20 is tracked for both. A record from before that covers its whole scheduled raid: its id is
// the raid's, it has no run, and it is read and corrected as it always was.
//
// A record's `people` is a map from a person to one row. A person is an account (`uid:{accountUid}`) when the character is linked to one, else a roster
// character (`char:{mainId ?? characterId}`), so an alt counts toward its main. Each row holds the category, the credit it earns (saved with the row, so
// changing the late steps later never rewrites a past figure), the late step or the "ready" tick when they apply, and the character played. The Firestore
// rules cannot loop over a map, so they check only that `people` is a map of at most MAX_ATTENDANCE_PEOPLE entries: every row is checked here, by
// attendancePeopleProblems, before the app writes, and read back tolerantly by readAttendanceRow (a Late row with the credit it was saved with).
import type { Role } from '../game/classes.ts'

export type AttendanceCategory = 'in' | 'late' | 'bench-guild' | 'bench-self' | 'absent-scheduled' | 'absent-last-minute' | 'not-counted'

/** The categories in the order the editor offers them and the counts list them. */
export const ATTENDANCE_CATEGORIES: readonly AttendanceCategory[] = ['in', 'late', 'bench-guild', 'bench-self', 'absent-scheduled', 'absent-last-minute', 'not-counted']

export const attendanceCategoryLabel: Readonly<Record<AttendanceCategory, string>> = {
  in: 'In',
  late: 'Late',
  'bench-guild': 'Bench (guild)',
  'bench-self': 'Bench (self)',
  'absent-scheduled': 'Absent, scheduled',
  'absent-last-minute': 'Absent, last-minute',
  'not-counted': 'Not counted',
}

/** How late a Late row was. Each step earns part of a raid (LATE_CREDIT). */
export type LateStep = 'under-15' | '15-60' | 'over-60'
export const LATE_STEPS: readonly LateStep[] = ['under-15', '15-60', 'over-60']
export const lateStepLabel: Readonly<Record<LateStep, string>> = { 'under-15': 'Under 15 minutes', '15-60': '15 to 60 minutes', 'over-60': 'Over an hour' }
export const LATE_CREDIT: Readonly<Record<LateStep, number>> = { 'under-15': 0.75, '15-60': 0.5, 'over-60': 0.25 }

/** The most people one record can hold (the rules check it too). */
export const MAX_ATTENDANCE_PEOPLE = 150
/** The longest reason a correction can give (the rules check it too). */
export const ATTENDANCE_REASON_MAX = 300
/** The longest note of what the addon saw. */
export const ATTENDANCE_SEEN_MAX = 200

export const isBenchCategory = (category: AttendanceCategory) => category === 'bench-guild' || category === 'bench-self'
export const isAttendanceCategory = (value: unknown): value is AttendanceCategory => typeof value === 'string' && (ATTENDANCE_CATEGORIES as readonly string[]).includes(value)
export const isLateStep = (value: unknown): value is LateStep => typeof value === 'string' && (LATE_STEPS as readonly string[]).includes(value)

/**
 * What a row earns: In 1; Late by its step (null while no step is picked, which cannot be saved); either bench 1 when a leader ticked "ready" and 0
 * otherwise (an unconfirmed bench counts as a missed raid); either absence 0. Not counted earns 0 and is left out of every figure.
 */
export function attendanceCredit(category: AttendanceCategory, lateStep?: LateStep | null, ready?: boolean): number | null {
  if (category === 'in') return 1
  if (category === 'late') return lateStep ? LATE_CREDIT[lateStep] : null
  if (isBenchCategory(category)) return ready ? 1 : 0
  return 0
}

/** One person's row in a record. `lateStep` is there only on a Late row and `ready` only on a bench row. */
export type AttendanceRow = {
  name: string
  category: AttendanceCategory
  credit: number
  lateStep?: LateStep
  ready?: boolean
  characterId: string
  characterName: string
  className: string | null
  specialization: string | null
  role: Role | null
  /** What the addon's roll said about them when it was worth a word ("24 min late, left after Shard Lord"). It is a note: it earns and costs nothing. */
  seen?: string
}
export type AttendancePeople = Record<string, AttendanceRow>

/** One raid of a scheduled raid: its size and the team that raided, or no team when its lineup had none. */
export type AttendanceRun = { size: 10 | 20 | 40; teamKey: string | null; teamName: string | null }

/** The id of a raid's record: the scheduled raid's id, the size and the team, joined by dots (no raid id has one); the raid's id alone for a whole night. */
export function attendanceRecordId(raidId: string, run: Pick<AttendanceRun, 'size' | 'teamKey'> | null): string {
  return run ? [raidId, run.size, ...(run.teamKey === null ? [] : [run.teamKey])].join('.') : raidId
}

/** "20-player, Green Team", or "20-player" for a raid with no team. */
export const runLabel = (run: Pick<AttendanceRun, 'size' | 'teamName'>) => `${run.size}-player${run.teamName ? `, ${run.teamName}` : ''}`

const ROLES: readonly string[] = ['Tank', 'Healer', 'Melee', 'Ranged']
const ROW_KEYS = new Set(['name', 'category', 'credit', 'lateStep', 'ready', 'characterId', 'characterName', 'className', 'specialization', 'role', 'seen'])
const PERSON_KEY = /^(uid|char):[^/]{1,200}$/
const ID = /^[^/]{1,1500}$/

/** The key of a person: their account when the character (or its main) is linked to one, else the main character, else the character itself. */
export function personKey(accountUid: string | null | undefined, characterId: string, mainId?: string | null): string {
  return accountUid ? `uid:${accountUid}` : `char:${mainId || characterId}`
}

export const isPersonKey = (key: string) => PERSON_KEY.test(key)

const isRecord = (value: unknown): value is Record<string, unknown> => value !== null && typeof value === 'object' && !Array.isArray(value)
const text = (value: unknown, max: number) => typeof value === 'string' && value.trim().length >= 1 && value.length <= max
const nullableText = (value: unknown, max: number) => value === null || (typeof value === 'string' && value.length <= max)

/** A Late credit as saved: part of a raid, more than nothing and at most a whole one. Whatever the late steps earned when it was saved. */
const isSavedLateCredit = (value: unknown) => typeof value === 'number' && value > 0 && value <= 1

/** Why one row cannot be saved, in plain words, or null when it can. Its credit must be what its category, step or tick earns now. */
export function attendanceRowProblem(key: string, row: unknown): string | null {
  return rowProblem(key, row, false)
}

/**
 * The one row check. With `savedLate`, a Late row may keep any credit it could have been saved with (isSavedLateCredit) instead of what its step earns
 * now: the credit is saved with the row so that changing the late steps later never rewrites a past figure. Every other credit is checked exactly.
 */
function rowProblem(key: string, row: unknown, savedLate: boolean): string | null {
  if (!isPersonKey(key)) return `"${key}" is not a person key (uid:… or char:…).`
  if (!isRecord(row)) return `The row of ${key} is not a record.`
  const who = typeof row.name === 'string' && row.name.trim() ? row.name : key
  const extra = Object.keys(row).filter((field) => !ROW_KEYS.has(field))
  if (extra.length) return `The row of ${who} has fields the app does not write: ${extra.join(', ')}.`
  if (!text(row.name, 100)) return `The row of ${key} has no name.`
  if (!isAttendanceCategory(row.category)) return `${who} has no attendance category.`
  if (row.category === 'late') {
    if (!isLateStep(row.lateStep)) return `${who} is Late: pick how late before saving.`
  } else if ('lateStep' in row) return `${who} is not Late, so the row cannot say how late.`
  if (isBenchCategory(row.category)) {
    if (typeof row.ready !== 'boolean') return `${who} is on the bench: the row must say whether they were ready.`
  } else if ('ready' in row) return `${who} is not on the bench, so the row cannot say whether they were ready.`
  const credit = attendanceCredit(row.category, row.lateStep as LateStep | undefined, row.ready as boolean | undefined)
  const fits = savedLate && row.category === 'late' ? isSavedLateCredit(row.credit) : row.credit === credit
  if (typeof row.credit !== 'number' || !fits) return `The credit of ${who} does not match the category.`
  if (typeof row.characterId !== 'string' || !ID.test(row.characterId)) return `The row of ${who} has no character.`
  if (!text(row.characterName, 100)) return `The row of ${who} has no character name.`
  if (!nullableText(row.className, 60) || !nullableText(row.specialization, 60)) return `The class or specialization of ${who} is not text.`
  if (row.role !== null && !ROLES.includes(row.role as string)) return `The role of ${who} is not Tank, Healer, Melee or Ranged.`
  if ('seen' in row && !text(row.seen, ATTENDANCE_SEEN_MAX)) return `What the addon saw of ${who} is not a short text.`
  return null
}

/**
 * Every reason a whole `people` map cannot be saved (none when it can). A character is listed once: two rows for it are one person under two keys. For a correction, `stored` is the record's rows as read: a Late row still at the
 * step it was saved with keeps the credit it was saved with, even when the late steps have changed since. Every other row must earn what it earns now.
 */
export function attendancePeopleProblems(people: unknown, stored?: Readonly<AttendancePeople>): string[] {
  if (!isRecord(people)) return ['The attendance list is not a record.']
  const entries = Object.entries(people)
  const problems: string[] = []
  if (entries.length > MAX_ATTENDANCE_PEOPLE) problems.push(`A raid can list at most ${MAX_ATTENDANCE_PEOPLE} people; this one lists ${entries.length}.`)
  const playedBy = new Map<string, string>()
  for (const [key, row] of entries) {
    const saved = stored && Object.hasOwn(stored, key) ? stored[key] : undefined
    const keepsSavedLate = isRecord(row) && row.category === 'late' && saved?.category === 'late' && row.lateStep === saved.lateStep && row.credit === saved.credit
    const problem = rowProblem(key, row, keepsSavedLate)
    if (problem) { problems.push(problem); continue }
    const { characterId, characterName, name } = row as AttendanceRow
    const other = playedBy.get(characterId)
    if (other !== undefined) problems.push(`${characterName} is listed twice, for ${other} and ${name}: take one off the list.`)
    else playedBy.set(characterId, name)
  }
  return problems
}

/** A stored row as the app reads it: null when it is not one the app could have written. A Late row keeps the credit it was saved with. */
export function readAttendanceRow(key: string, row: unknown): AttendanceRow | null {
  if (rowProblem(key, row, true) !== null) return null
  const value = row as AttendanceRow
  return {
    name: value.name,
    category: value.category,
    credit: value.credit,
    ...(value.lateStep ? { lateStep: value.lateStep } : {}),
    ...(typeof value.ready === 'boolean' ? { ready: value.ready } : {}),
    characterId: value.characterId,
    characterName: value.characterName,
    className: value.className,
    specialization: value.specialization,
    role: value.role,
    ...(value.seen ? { seen: value.seen } : {}),
  }
}

// ---- The figure: one calculation for the grid and the dashboard, so the two can never disagree.

/** What the figure reads of a record. `cancelled` is true for a raid cancelled after its attendance was recorded: it is left out. */
export type AttendanceFigureRecord = { people: Readonly<Record<string, Pick<AttendanceRow, 'category' | 'credit'>>>; cancelled?: boolean }

/** What a figure is made of: the raids that count for a person, and the credits they earned in them. */
export type AttendanceTotals = { counted: number; credits: number }

/** One person's totals over some records. A record that does not list them, a Not counted row and a cancelled raid are left out. */
export function attendanceTotals(records: readonly AttendanceFigureRecord[], key: string): AttendanceTotals {
  let counted = 0
  let credits = 0
  for (const record of records) {
    if (record.cancelled) continue
    const row = Object.hasOwn(record.people, key) ? record.people[key] : undefined
    if (!row || row.category === 'not-counted') continue
    counted += 1
    credits += row.credit
  }
  return { counted, credits }
}

const earned = (row: Pick<AttendanceRow, 'category' | 'credit'>) => row.category === 'not-counted' ? -1 : row.credit

/** The better of two rows of one person: one that counts, then the higher credit, then the category listed first. */
export function betterRow<T extends Pick<AttendanceRow, 'category' | 'credit'>>(left: T, right: T): T {
  const difference = earned(right) - earned(left) || ATTENDANCE_CATEGORIES.indexOf(left.category) - ATTENDANCE_CATEGORIES.indexOf(right.category)
  return difference > 0 ? right : left
}

/**
 * The records of one scheduled raid as they count, in the order given. Every team's raid counts for its own people, so the 40 and a 20 are two raids for
 * somebody on both. Teams of one size share two things. A size has one bench, listed in the record of each of its teams: a bench row is left out for
 * somebody another team of that size has in any other way (they were called in), and a bench listed for several teams counts once, by the better row. And
 * somebody moved to the other team is missing from their own: an absence is left out for somebody who raided with another team of that size.
 */
export function countedPeople<T extends Pick<AttendanceRow, 'category' | 'credit'>>(records: readonly { size: number | null; people: Readonly<Record<string, T>> }[]): Record<string, T>[] {
  const counted = records.map(({ people }) => ({ ...people }))
  for (const size of new Set(records.map((record) => record.size))) {
    const same = counted.filter((_, index) => records[index].size === size)
    if (same.length < 2) continue
    for (const key of new Set(same.flatMap((people) => Object.keys(people)))) {
      const rows = same.flatMap((people) => Object.hasOwn(people, key) ? [people[key]] : [])
      const benched = rows.filter((row) => isBenchCategory(row.category))
      const elsewhere = rows.some((row) => !isBenchCategory(row.category) && row.category !== 'not-counted')
      const raided = rows.some((row) => row.category === 'in' || row.category === 'late')
      const kept = elsewhere || !benched.length ? null : benched.reduce((best, row) => betterRow(best, row))
      for (const people of same) {
        if (!Object.hasOwn(people, key)) continue
        const { category } = people[key]
        if (isBenchCategory(category) ? people[key] !== kept : raided && (category === 'absent-scheduled' || category === 'absent-last-minute')) delete people[key]
      }
    }
  }
  return counted
}

/**
 * One person's attendance over some records, as a percentage: the credits of their rows divided by the raids that count for them (attendanceTotals).
 * Null when nothing counts, which is shown as "no raids yet", never as 0%.
 */
export function attendancePercent(records: readonly AttendanceFigureRecord[], key: string): number | null {
  return totalsPercent(attendanceTotals(records, key))
}

/** The percentage of some totals. Credits are multiples of ¼, so credits × 100 is a whole number and an exact half stays exact (5¾ of 10 is 57.5, which shows as 58%). */
export const totalsPercent = ({ counted, credits }: AttendanceTotals): number | null => counted ? (credits * 100) / counted : null

/** A figure as it is shown: "83%", or "no raids yet". */
export const attendancePercentText = (percent: number | null) => percent === null ? 'no raids yet' : `${Math.round(percent)}%`

const FRACTIONS: Readonly<Record<string, string>> = { '0.75': '¾', '0.5': '½', '0.25': '¼' }

/** A late credit as a fraction ("½"); any other credit as its number. */
export const creditText = (credit: number) => FRACTIONS[String(credit)] ?? String(credit)

/** A sum of credits as it is shown: "2½", "3", or at most two decimals when a late step once earned something else. */
export function creditSumText(credits: number): string {
  const whole = Math.floor(credits)
  const part = FRACTIONS[String(credits - whole)]
  return part ? `${whole || ''}${part}` : String(Math.round(credits * 100) / 100)
}

/**
 * What a row says in a list, a history line or a grid cell, always in words (a color is never the only sign): "In", "Late ½", "Bench (guild), ready",
 * "Bench (self), not confirmed", "Absent, scheduled". A Late row says the credit it was saved with, or, with no credit yet (a row being edited), what its
 * step earns now; with no step yet it says so.
 */
export function attendanceCellText(row: { category: AttendanceCategory; lateStep?: LateStep | null; ready?: boolean; credit?: number | null }): string {
  if (row.category === 'late') {
    const credit = typeof row.credit === 'number' ? row.credit : row.lateStep ? LATE_CREDIT[row.lateStep] : null
    return credit === null ? 'Late (how late not picked)' : `Late ${creditText(credit)}`
  }
  if (isBenchCategory(row.category)) return `${attendanceCategoryLabel[row.category]}, ${row.ready ? 'ready' : 'not confirmed'}`
  return attendanceCategoryLabel[row.category]
}

/** How many rows each category has. */
export function attendanceCounts(rows: Iterable<{ category: AttendanceCategory }>): Record<AttendanceCategory, number> {
  const counts = Object.fromEntries(ATTENDANCE_CATEGORIES.map((category) => [category, 0])) as Record<AttendanceCategory, number>
  for (const row of rows) counts[row.category] += 1
  return counts
}

// ---- Stored documents.

/** A server time as Firestore hands it back. */
export type TimeLike = { toDate(): Date; toMillis(): number }
const isTime = (value: unknown): value is TimeLike => isRecord(value) && typeof value.toDate === 'function' && typeof value.toMillis === 'function'

/** The three fields a history entry describes. */
export const ATTENDANCE_LOGGED_FIELDS = ['raidDate', 'raidName', 'people'] as const
export type AttendanceLoggedField = typeof ATTENDANCE_LOGGED_FIELDS[number]
export type AttendanceFields = { raidDate: string; raidName: string; people: AttendancePeople }

export type AttendanceRecord = {
  /** The document's id (attendanceRecordId). */
  id: string
  /** The scheduled raid. */
  raidId: string
  /** Which of its raids this is; null for a record of the whole night, as all were at first. */
  run: AttendanceRun | null
  raidDate: string
  raidName: string
  /** The rows the app can read. */
  people: AttendancePeople
  /** How many stored rows could not be read (none, unless something other than the app wrote them). */
  unreadable: number
  rev: number
  createdBy: string
  createdAt: TimeLike | null
  updatedBy: string
  updatedAt: TimeLike | null
  /** The three logged fields exactly as stored: a correction's entry has to give these as its "before". */
  stored: Record<AttendanceLoggedField, unknown>
}

/** The raid a stored record is of: null for a whole night's (none of these fields), undefined when they do not say one or do not match the record's id. */
function readRun(id: string, data: Record<string, unknown>): { raidId: string; run: AttendanceRun | null } | undefined {
  const { raidId, size, teamKey, teamName } = data
  if (raidId === undefined && size === undefined) return { raidId: id, run: null }
  if (typeof raidId !== 'string' || (size !== 10 && size !== 20 && size !== 40)) return undefined
  if (!(teamKey === null && teamName === null) && !(typeof teamKey === 'string' && teamKey && typeof teamName === 'string' && teamName)) return undefined
  const run: AttendanceRun = { size, teamKey: teamKey as string | null, teamName: teamName as string | null }
  return attendanceRecordId(raidId, run) === id ? { raidId, run } : undefined
}

/** A stored record, or null when it is not one the app could have written. Rows that cannot be read are counted in `unreadable` and left out of `people`. */
export function readAttendanceRecord(id: string, data: unknown): AttendanceRecord | null {
  if (!isRecord(data) || typeof data.raidDate !== 'string' || typeof data.raidName !== 'string' || !isRecord(data.people)
    || typeof data.rev !== 'number' || !Number.isSafeInteger(data.rev) || data.rev < 1) return null
  const which = readRun(id, data)
  if (!which) return null
  const people: AttendancePeople = {}
  let unreadable = 0
  for (const [key, row] of Object.entries(data.people)) {
    const read = readAttendanceRow(key, row)
    if (read) people[key] = read
    else unreadable += 1
  }
  return {
    id,
    ...which,
    raidDate: data.raidDate,
    raidName: data.raidName,
    people,
    unreadable,
    rev: data.rev,
    createdBy: typeof data.createdBy === 'string' ? data.createdBy : '',
    createdAt: isTime(data.createdAt) ? data.createdAt : null,
    updatedBy: typeof data.updatedBy === 'string' ? data.updatedBy : '',
    updatedAt: isTime(data.updatedAt) ? data.updatedAt : null,
    stored: { raidDate: data.raidDate, raidName: data.raidName, people: data.people },
  }
}

export type AttendanceAction = 'create' | 'edit'

/** One history entry (guilds/{guild}/attendanceLog/attendance_{record id}_{rev}). */
export type AttendanceLogEntry = {
  id: string
  at: TimeLike | null
  by: string
  byName: string
  raidId: string
  /** The id of the record it is about: the scheduled raid's own for a whole night's. */
  record: string
  rev: number
  action: AttendanceAction
  item: string
  changed: AttendanceLoggedField[]
  before: Partial<Record<AttendanceLoggedField, unknown>>
  after: Partial<Record<AttendanceLoggedField, unknown>>
  reason?: string
}

/** A stored history entry, or null when it is not one the app could have written. */
export function readAttendanceEntry(id: string, data: unknown): AttendanceLogEntry | null {
  if (!isRecord(data) || typeof data.raidId !== 'string' || typeof data.rev !== 'number' || !Number.isSafeInteger(data.rev)
    || (data.action !== 'create' && data.action !== 'edit') || !Array.isArray(data.changed) || !isRecord(data.before) || !isRecord(data.after)) return null
  const changed = data.changed.filter((field): field is AttendanceLoggedField => (ATTENDANCE_LOGGED_FIELDS as readonly unknown[]).includes(field))
  return {
    id,
    at: isTime(data.at) ? data.at : null,
    by: typeof data.by === 'string' ? data.by : '',
    byName: typeof data.byName === 'string' ? data.byName : '',
    raidId: data.raidId,
    record: typeof data.record === 'string' ? data.record : data.raidId,
    rev: data.rev,
    action: data.action,
    item: typeof data.item === 'string' ? data.item : '',
    changed,
    before: data.before,
    after: data.after,
    ...(typeof data.reason === 'string' && data.reason ? { reason: data.reason } : {}),
  }
}

/** Whether two stored values are the same, as Firestore compares them: maps by their keys, whatever their order. */
export function sameValue(left: unknown, right: unknown): boolean {
  if (left === right) return true
  if (Array.isArray(left) || Array.isArray(right)) {
    return Array.isArray(left) && Array.isArray(right) && left.length === right.length && left.every((value, index) => sameValue(value, right[index]))
  }
  if (!isRecord(left) || !isRecord(right)) return false
  const keys = Object.keys(left)
  return keys.length === Object.keys(right).length && keys.every((key) => Object.hasOwn(right, key) && sameValue(left[key], right[key]))
}

/** What a save writes besides the record: its revision and the entry's description (the rules check every part of it). */
export type AttendanceChange = {
  rev: number
  action: AttendanceAction
  item: string
  changed: AttendanceLoggedField[]
  before: Partial<Record<AttendanceLoggedField, unknown>>
  after: Partial<Record<AttendanceLoggedField, unknown>>
}

/**
 * The entry a save needs: revision 1 and 'create' for the first record, the next revision and 'edit' for a correction; the logged fields that differ
 * between what is stored and what is saved, with their old and new values (a first record has nothing before); and `item`, the raid's name as it was
 * before the change (as saved, for the first record). Null when nothing would change.
 */
export function attendanceChange(stored: Pick<AttendanceRecord, 'rev' | 'stored'> | null, next: AttendanceFields): AttendanceChange | null {
  const old: Partial<Record<AttendanceLoggedField, unknown>> = stored ? stored.stored : {}
  const changed = ATTENDANCE_LOGGED_FIELDS.filter((field) => !sameValue(old[field], next[field]))
  if (!changed.length) return null
  return {
    rev: stored ? stored.rev + 1 : 1,
    action: stored ? 'edit' : 'create',
    item: stored && typeof old.raidName === 'string' ? old.raidName : next.raidName,
    changed,
    before: stored ? Object.fromEntries(changed.map((field) => [field, old[field] ?? null])) : {},
    after: Object.fromEntries(changed.map((field) => [field, next[field]])),
  }
}

// ---- What a correction changed, person by person, for the history.

export type PersonChange = { key: string; name: string; from: string | null; to: string | null; fromCharacter: string | null; toCharacter: string | null; fromSeen: string | null; toSeen: string | null }

const rowsOf = (people: unknown): Map<string, AttendanceRow> => {
  const rows = new Map<string, AttendanceRow>()
  if (!isRecord(people)) return rows
  for (const [key, row] of Object.entries(people)) {
    const read = readAttendanceRow(key, row)
    if (read) rows.set(key, read)
  }
  return rows
}

/** The people whose row differs between two `people` maps (an entry's before and after), by name. */
export function peopleChanges(before: unknown, after: unknown): PersonChange[] {
  const old = rowsOf(before)
  const next = rowsOf(after)
  const changes: PersonChange[] = []
  for (const key of new Set([...old.keys(), ...next.keys()])) {
    const from = old.get(key)
    const to = next.get(key)
    if (from && to && sameValue(from, to)) continue
    changes.push({
      key,
      name: (to ?? from)?.name ?? key,
      from: from ? attendanceCellText(from) : null,
      to: to ? attendanceCellText(to) : null,
      fromCharacter: from?.characterName ?? null,
      toCharacter: to?.characterName ?? null,
      fromSeen: from?.seen ?? null,
      toSeen: to?.seen ?? null,
    })
  }
  return changes.sort((left, right) => left.name.localeCompare(right.name) || left.key.localeCompare(right.key))
}

/** One line of the history: "Jorren Ashvale: In → Late ½". */
export function personChangeText(change: PersonChange): string {
  if (change.from === null) return `${change.name}: added as ${change.to}`
  if (change.to === null) return `${change.name}: taken off (was ${change.from})`
  const parts: string[] = []
  if (change.from !== change.to) parts.push(`${change.from} → ${change.to}`)
  if (change.fromCharacter !== change.toCharacter) parts.push(`played ${change.toCharacter} (was ${change.fromCharacter})`)
  if (change.fromSeen !== change.toSeen) parts.push(change.toSeen === null ? `addon note taken off (was "${change.fromSeen}")` : `addon: ${change.toSeen}`)
  return `${change.name}: ${parts.length ? parts.join(', ') : 'details corrected'}`
}
