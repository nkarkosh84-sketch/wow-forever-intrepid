// The Attendance section of Raid History (RAID-005): which raids can be recorded, and the editor's rows. Pure, so Node tests it; the components only draw
// what these return. A row here is a stored row (shared/raids/attendance.ts) while it is being edited: a Late row may not have its step yet, which the
// editor refuses to save, and the credit is worked out when it is saved (editorRowCredit), except that a stored Late row keeps the credit it was saved
// with while it stays at the step it was saved with.
import type { PlayerRecord } from '../../shared/game/players.ts'
import type { Role } from '../../shared/game/classes.ts'
import {
  attendanceCredit,
  isBenchCategory,
  personKey,
  type AttendanceCategory,
  type AttendancePeople,
  type AttendanceRecord,
  type AttendanceRow,
  type LateStep,
} from '../../shared/raids/attendance.ts'

export type EditorRow = {
  key: string
  name: string
  category: AttendanceCategory
  lateStep: LateStep | null
  ready: boolean
  characterId: string
  characterName: string
  className: string | null
  specialization: string | null
  role: Role | null
  /**
   * For a Late row read from a record, the step and the credit it was saved with; null for any other row. The row keeps that credit while it stays Late
   * at that step, so a correction never rewrites a past figure when the late steps have changed since.
   */
  savedLate: { lateStep: LateStep; credit: number } | null
  /** What the addon saw, as the record has it; null when it has nothing to say. */
  seen: string | null
}

type ListedRaid = { id: string; date: string; status?: string; startsAt?: { toMillis(): number } }

/** How many raids the list shows at first, and how many more each "Show more" adds. */
export const ATTENDANCE_PAGE_SIZE = 25

/**
 * The raids whose attendance can be recorded, newest first: a saved start that has passed, and not cancelled (the rules refuse anything else). A raid
 * from before start times were saved has none, so it is not listed.
 */
export function recordableRaids<T extends ListedRaid>(raids: readonly T[], now: number): T[] {
  return raids
    .filter((raid) => raid.status !== 'cancelled' && raid.startsAt !== undefined && raid.startsAt.toMillis() <= now)
    .sort((left, right) => (right.startsAt?.toMillis() ?? 0) - (left.startsAt?.toMillis() ?? 0) || right.id.localeCompare(left.id))
}

/** A raid's date as "Wed, Dec 9, 2026" (a plain date, so it never shifts with the viewer's time zone). */
export function raidDateLabel(date: string) {
  const day = new Date(`${date}T12:00:00Z`)
  return Number.isNaN(day.getTime()) ? date : day.toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' })
}

/** The earliest date among the raids shown, from which the list asks for records (one query for all of them), or null when none is shown. */
export function earliestDate(raids: readonly { date: string }[]): string | null {
  return raids.reduce<string | null>((earliest, raid) => earliest === null || raid.date < earliest ? raid.date : earliest, null)
}

const ROLES: readonly string[] = ['Tank', 'Healer', 'Melee', 'Ranged']
export const roleOrNull = (role: unknown): Role | null => typeof role === 'string' && ROLES.includes(role) ? role as Role : null
export const characterLabel = (character: { name?: string | null; surname?: string | null }) => [character.name, character.surname].filter(Boolean).join(' ') || 'Unknown character'

/** The editor's rows for a stored record. */
export function rowsFromRecord(record: Pick<AttendanceRecord, 'people'>): EditorRow[] {
  return Object.entries(record.people).map(([key, row]) => ({
    key,
    name: row.name,
    category: row.category,
    lateStep: row.lateStep ?? null,
    ready: row.ready ?? false,
    characterId: row.characterId,
    characterName: row.characterName,
    className: row.className,
    specialization: row.specialization,
    role: row.role,
    savedLate: row.category === 'late' && row.lateStep ? { lateStep: row.lateStep, credit: row.credit } : null,
    seen: row.seen ?? null,
  }))
}

/** What a row earns as it stands: its saved credit while it is Late at the step it was saved with, else what it earns now (null for Late with no step). */
export function editorRowCredit(row: Pick<EditorRow, 'category' | 'lateStep' | 'ready' | 'savedLate'>): number | null {
  if (row.category === 'late' && row.savedLate && row.lateStep === row.savedLate.lateStep) return row.savedLate.credit
  return attendanceCredit(row.category, row.lateStep, row.ready)
}

/**
 * The rows as they are saved, each with its credit, a late step only on a Late row and a "ready" tick only on a bench row. A Late row with no step cannot
 * be saved: it is left out and named in `missingStep`.
 */
export function rowsToPeople(rows: readonly EditorRow[]): { people: AttendancePeople; missingStep: string[] } {
  const people: AttendancePeople = {}
  const missingStep: string[] = []
  for (const row of rows) {
    const credit = editorRowCredit(row)
    if (credit === null) { missingStep.push(row.name); continue }
    const saved: AttendanceRow = {
      name: row.name,
      category: row.category,
      credit,
      ...(row.category === 'late' && row.lateStep ? { lateStep: row.lateStep } : {}),
      ...(isBenchCategory(row.category) ? { ready: row.ready } : {}),
      characterId: row.characterId,
      characterName: row.characterName,
      className: row.className,
      specialization: row.specialization,
      role: row.role,
      ...(row.seen ? { seen: row.seen } : {}),
    }
    people[row.key] = saved
  }
  return { people, missingStep }
}

/** What the editor says before saving: Late rows with no step (it refuses to save), bench rows not ticked ready (they will count as missed). */
export function editorWarnings(rows: readonly EditorRow[]) {
  return {
    missingStep: rows.filter((row) => row.category === 'late' && !row.lateStep).length,
    unconfirmedBench: rows.filter((row) => isBenchCategory(row.category) && !row.ready).length,
  }
}

export type RoleGroup<T> = { role: Role | null; label: string; rows: T[] }
const GROUPS: { role: Role | null; label: string }[] = [
  { role: 'Tank', label: 'Tanks' },
  { role: 'Healer', label: 'Healers' },
  { role: 'Melee', label: 'Melee' },
  { role: 'Ranged', label: 'Ranged' },
  { role: null, label: 'No role' },
]

/** Rows grouped Tank, Healer, Melee, Ranged, then anyone with no role, each by name; a group with nobody is left out. */
export function groupByRole<T extends { role: Role | null; name: string; key: string }>(rows: readonly T[]): RoleGroup<T>[] {
  return GROUPS.flatMap(({ role, label }) => {
    const inGroup = rows.filter((row) => row.role === role).sort((left, right) => left.name.localeCompare(right.name) || left.key.localeCompare(right.key))
    return inGroup.length ? [{ role, label, rows: inGroup }] : []
  })
}

/** The person a roster character counts toward: its account, its main's account, else its main (or itself). */
export function rosterPersonKey(character: Pick<PlayerRecord, 'id' | 'linkedUid' | 'mainId'>, byId: ReadonlyMap<string, Pick<PlayerRecord, 'linkedUid'>>): string {
  const main = character.mainId ? byId.get(character.mainId) : undefined
  return personKey(character.linkedUid ?? main?.linkedUid ?? null, character.id, character.mainId ?? null)
}

/** A person's name in a record: the account's display name when it is known, else the main's name, else the character's. */
export function personName(key: string, displayNames: ReadonlyMap<string, string>, mainName: string | null, characterName: string): string {
  const uid = key.startsWith('uid:') ? key.slice(4) : null
  const shown = (uid ? displayNames.get(uid)?.trim() : '') || mainName?.trim() || characterName
  return shown.slice(0, 100)
}

type RosterCharacter = Pick<PlayerRecord, 'id' | 'name' | 'className' | 'specialization' | 'role' | 'linkedUid' | 'mainId' | 'surname'>

/**
 * The roster characters whose person is not listed yet, by full name (first name and surname), for "Add from the roster". A row keeps the key it was saved
 * with, so its character is looked up too: someone recorded before their character was linked (or unlinked) is listed already under the other key.
 */
export function rosterChoices<T extends RosterCharacter>(roster: readonly T[], rows: readonly Pick<EditorRow, 'key' | 'characterId'>[]): T[] {
  const byId = new Map(roster.map((character) => [character.id, character]))
  const listed = new Set(rows.flatMap((row) => {
    const character = byId.get(row.characterId)
    return character ? [row.key, rosterPersonKey(character, byId)] : [row.key]
  }))
  return roster.filter((character) => !listed.has(rosterPersonKey(character, byId)))
    .sort((left, right) => characterLabel(left).localeCompare(characterLabel(right)) || left.id.localeCompare(right.id))
}

/** One choice of "Add from the roster": the full name, the class, and for an alt its main's full name ("Elowen Vale (Priest, alt of Aldric Stone)"). */
export function rosterChoiceLabel(character: Pick<RosterCharacter, 'name' | 'surname' | 'className' | 'mainId'>, roster: readonly Pick<RosterCharacter, 'id' | 'name' | 'surname'>[]): string {
  const main = character.mainId ? roster.find((entry) => entry.id === character.mainId) : undefined
  return `${characterLabel(character)} (${character.className}${character.mainId ? `, alt of ${main ? characterLabel(main) : 'a main'}` : ''})`
}

/** A roster character added by hand: In, playing that character. */
export function rowFromRoster(character: RosterCharacter, roster: readonly RosterCharacter[], displayNames: ReadonlyMap<string, string>): EditorRow {
  const byId = new Map(roster.map((entry) => [entry.id, entry]))
  const key = rosterPersonKey(character, byId)
  const main = character.mainId ? byId.get(character.mainId) : undefined
  const characterName = characterLabel(character)
  return {
    key,
    name: personName(key, displayNames, main ? characterLabel(main) : characterName, characterName),
    category: 'in',
    lateStep: null,
    ready: false,
    characterId: character.id,
    characterName,
    className: character.className || null,
    specialization: character.specialization || null,
    role: roleOrNull(character.role),
    savedLate: null,
    seen: null,
  }
}
