// The grid of Raid History's Attendance section (RAID-005, slice 2): every raider's recorded attendance over a loot phase or the last three months, one column
// per raid (the 40 and a 20 of one night are two), grouped by role. Pure, so Node tests it; AttendanceGrid.tsx only draws what this returns. The figures come from the one shared calculation
// (attendanceTotals in shared/raids/attendance.ts). See docs/design/attendance.md.
import { phaseOfDate, type PhaseSettings } from '../../shared/game/phases.ts'
import type { PlayerRecord } from '../../shared/game/players.ts'
import type { Role } from '../../shared/game/classes.ts'
import {
  attendanceRecordId,
  attendanceTotals,
  betterRow,
  countedPeople,
  creditText,
  type AttendanceFigureRecord,
  type AttendancePeople,
  type AttendanceRecord,
  type AttendanceRow,
  type AttendanceRun,
  type AttendanceTotals,
} from '../../shared/raids/attendance.ts'
import { characterLabel, earliestDate, groupByRole, personName, recordableRaids, roleOrNull, rosterPersonKey } from './attendanceRows.ts'
import { raidRuns, recordsByRaid } from './attendanceRuns.ts'

/** What the grid covers: a loot phase by its number, or the last three months. */
export type GridPeriod = number | 'recent'

type GridRaidLike = { id: string; name: string; date: string; size: AttendanceRun['size']; zones?: readonly { size: AttendanceRun['size'] }[]; status?: string; startsAt?: { toMillis(): number } }
type GridCharacter = Pick<PlayerRecord, 'id' | 'name' | 'className' | 'specialization' | 'role' | 'linkedUid' | 'mainId' | 'surname'>
type DateSettings = Pick<PhaseSettings, 'phaseHistory' | 'phaseStarts'>

const RECENT_MONTHS = 3

/** The first day of the last three calendar months up to `today` ("2026-12-26" gives "2026-09-26"); a day the earlier month does not have is its last day. */
export function recentStart(today: string): string {
  const [year, month, day] = today.split('-').map(Number)
  const lastDay = new Date(Date.UTC(year, month - RECENT_MONTHS, 0)).getUTCDate()
  return new Date(Date.UTC(year, month - 1 - RECENT_MONTHS, Math.min(day, lastDay))).toISOString().slice(0, 10)
}

/** The Tuesday a raid week starts on (the weekly reset), on or before a date. */
export function weekStart(date: string): string {
  const day = new Date(`${date}T00:00:00Z`)
  if (Number.isNaN(day.getTime())) return date
  day.setUTCDate(day.getUTCDate() - (day.getUTCDay() + 5) % 7)
  return day.toISOString().slice(0, 10)
}

/** The raids of a period that can be recorded (started, not cancelled), oldest first. */
export function periodRaids<T extends GridRaidLike>(raids: readonly T[], settings: DateSettings, period: GridPeriod, now: number, today: string): T[] {
  const since = recentStart(today)
  return recordableRaids(raids, now).reverse().filter((raid) => period === 'recent' ? raid.date >= since : phaseOfDate(settings, raid.date) === period)
}

/** The earliest date the grid needs records from: the period's raids and those of the last three months. Null when there are none, so nothing is read. */
export function gridSince(raids: readonly GridRaidLike[], settings: DateSettings, period: GridPeriod, now: number, today: string): string | null {
  return earliestDate([...periodRaids(raids, settings, period, now, today), ...periodRaids(raids, settings, 'recent', now, today)])
}

/**
 * The person a saved row counts for today. A row keeps the key it was saved with, and a character can be linked to an account, or unlinked, afterward:
 * - saved under an account: that account, while any roster character is linked to it or its character now belongs to another account; once the link is
 *   gone, the person that character belongs to;
 * - saved under a main character: the person that main is now, else the person its character is now.
 * Anyone the roster no longer holds keeps the saved key.
 */
export function currentPersonKey(key: string, characterId: string, byId: ReadonlyMap<string, GridCharacter>, linked: ReadonlySet<string>): string {
  const character = byId.get(characterId)
  const now = character ? rosterPersonKey(character, byId) : null
  if (key.startsWith('uid:')) return linked.has(key.slice(4)) || !now || now.startsWith('uid:') ? key : now
  const main = byId.get(key.slice('char:'.length))
  return main ? rosterPersonKey(main, byId) : now ?? key
}

/** A record's rows under the people they count for today. Two rows that are one person now (linked since) are one raid for them, by the better row. */
export function currentPeople(people: Readonly<AttendancePeople>, byId: ReadonlyMap<string, GridCharacter>, linked: ReadonlySet<string>): AttendancePeople {
  const current = new Map<string, AttendanceRow>()
  for (const key of Object.keys(people).sort()) {
    const row = people[key]
    const person = currentPersonKey(key, row.characterId, byId, linked)
    const other = current.get(person)
    current.set(person, other ? betterRow(other, row) : row)
  }
  return Object.fromEntries(current)
}

/** One raid: `id` is its record's; `run` which of its scheduled raid's raids it is, null for a whole night's record. */
export type GridRun<T> = { id: string; raid: T; run: AttendanceRun | null }
export type GridColumn<T> = GridRun<T> & { week: string; recorded: boolean; /** How many played (In or Late); null when the raid is not recorded. */ played: number | null }
export type GridDetail<T> = GridRun<T> & { row: AttendanceRow; inPeriod: boolean; recent: boolean }
export type GridPerson<T> = {
  key: string
  name: string
  /** The main's full name, when it is not the name already shown. */
  mainName: string | null
  className: string | null
  specialization: string | null
  role: Role | null
  onRoster: boolean
  /** One per column: the person's row, or null when they are not listed (or the raid is not recorded). */
  cells: (AttendanceRow | null)[]
  period: AttendanceTotals
  recent: AttendanceTotals
  /** Every raid behind the two figures, newest first. */
  raids: GridDetail<T>[]
}
export type GridSection<T> = { label: string; role: Role | null; played: (number | null)[]; people: GridPerson<T>[] }
export type AttendanceGridView<T> = { columns: GridColumn<T>[]; weeks: { week: string; columns: number }[]; sections: GridSection<T>[]; unreadable: number }

const isPlayed = (row: AttendanceRow | null) => row !== null && (row.category === 'in' || row.category === 'late')

/**
 * The grid: a column for each raid of the period, recorded or not, oldest first, a night's larger size before the smaller. A size nobody recorded is one
 * column, because the teams of its lineup are not read here. And everyone with a raid that counts in the period or in the last three
 * months, under the role of their main. A person who left the roster keeps the name, class and role of their latest row.
 */
export function attendanceGrid<T extends GridRaidLike>({ raids, records, roster, displayNames, settings, period, now, today }: {
  raids: readonly T[]
  records: readonly AttendanceRecord[]
  roster: readonly GridCharacter[]
  displayNames: ReadonlyMap<string, string>
  settings: DateSettings
  period: GridPeriod
  now: number
  today: string
}): AttendanceGridView<T> {
  const byId = new Map(roster.map((character) => [character.id, character]))
  const linked = new Set(roster.flatMap((character) => character.linkedUid ? [character.linkedUid] : []))
  const ofRaid = recordsByRaid(records)
  const byRecord = new Map(records.map((record) => [record.id, record]))
  const runsOf = (raid: T): GridRun<T>[] => raidRuns(raid, [], ofRaid.get(raid.id) ?? []).map((run) => ({ id: attendanceRecordId(raid.id, run), raid, run }))
  const inPeriod = periodRaids(raids, settings, period, now, today).flatMap(runsOf)
  const recent = periodRaids(raids, settings, 'recent', now, today).flatMap(runsOf)
  const periodIds = new Set(inPeriod.map(({ id }) => id))
  const recentIds = new Set(recent.map(({ id }) => id))
  // Both lists are oldest first, and so is every raid that can be recorded.
  const read = recordableRaids(raids, now).reverse().flatMap(runsOf).filter(({ id }) => (periodIds.has(id) || recentIds.has(id)) && byRecord.has(id))
  // The rows of each record as they count: under the people they are today, and the bench two teams of a size share only once.
  const peopleOf = new Map([...new Set(read.map(({ raid }) => raid.id))].flatMap((raidId) => {
    const night = ofRaid.get(raidId)!
    const counted = countedPeople(night.map((record) => ({ size: record.run?.size ?? null, people: currentPeople(record.people, byId, linked) })))
    return night.map((record, index) => [record.id, counted[index]] as const)
  }))
  const figureRecords = (list: readonly GridRun<T>[]): AttendanceFigureRecord[] => list.flatMap(({ id }) => peopleOf.has(id) ? [{ people: peopleOf.get(id)! }] : [])
  const periodRecords = figureRecords(inPeriod)
  const recentRecords = figureRecords(recent)

  // Mains by the person they are: an account's main is its linked character that is not an alt.
  const mains = new Map<string, GridCharacter>()
  for (const character of [...roster].sort((left, right) => left.id.localeCompare(right.id))) {
    if (character.mainId && byId.has(character.mainId)) continue
    const key = rosterPersonKey(character, byId)
    if (!mains.has(key)) mains.set(key, character)
  }
  const onRoster = new Set(roster.map((character) => rosterPersonKey(character, byId)))

  const keys = new Set([...peopleOf.values()].flatMap((people) => Object.keys(people)))
  const people = [...keys].flatMap((key): GridPerson<T>[] => {
    const totals = { period: attendanceTotals(periodRecords, key), recent: attendanceTotals(recentRecords, key) }
    if (!totals.period.counted && !totals.recent.counted) return []
    const details = read.flatMap((one): GridDetail<T>[] => {
      const row = peopleOf.get(one.id)![key]
      return row ? [{ ...one, row, inPeriod: periodIds.has(one.id), recent: recentIds.has(one.id) }] : []
    }).reverse()
    const latest = details[0].row
    const main = mains.get(key)
    const mainName = main ? characterLabel(main) : null
    const name = personName(key, displayNames, mainName, latest.name)
    return [{
      key,
      name,
      mainName: mainName !== null && mainName !== name ? mainName : null,
      className: (main ? main.className : latest.className) || null,
      specialization: (main ? main.specialization : latest.specialization) || null,
      role: main ? roleOrNull(main.role) : latest.role,
      onRoster: onRoster.has(key),
      cells: inPeriod.map(({ id }) => peopleOf.get(id)?.[key] ?? null),
      ...totals,
      raids: details,
    }]
  })

  const played = (list: readonly GridPerson<T>[]) => inPeriod.map(({ id }, index) => peopleOf.has(id) ? list.filter((person) => isPlayed(person.cells[index])).length : null)
  const counts = played(people)
  const columns = inPeriod.map((one, index) => ({ ...one, week: weekStart(one.raid.date), recorded: byRecord.has(one.id), played: counts[index] }))
  const weeks: { week: string; columns: number }[] = []
  for (const { week } of columns) {
    const last = weeks.at(-1)
    if (last?.week === week) last.columns += 1
    else weeks.push({ week, columns: 1 })
  }
  return {
    columns,
    weeks,
    sections: groupByRole(people).map((group) => ({ label: group.label, role: group.role, played: played(group.rows), people: group.rows })),
    unreadable: read.reduce((sum, { id }) => sum + byRecord.get(id)!.unreadable, 0),
  }
}

export type GridSort = { key: 'name' | 'period' | 'recent'; direction: 'asc' | 'desc' }

/** A role group's people in the order asked for: by name, or by a figure (lowest first when ascending). Anyone with no raid for that figure comes last. */
export function sortPeople<T>(people: readonly GridPerson<T>[], { key, direction }: GridSort): GridPerson<T>[] {
  const sign = direction === 'asc' ? 1 : -1
  const byName = (left: GridPerson<T>, right: GridPerson<T>) => left.name.localeCompare(right.name) || left.key.localeCompare(right.key)
  if (key === 'name') return [...people].sort((left, right) => sign * byName(left, right))
  // Compared as fractions (a/b against c/d), so equal shares of different raid counts are equal.
  return [...people].sort((left, right) => {
    const a = left[key]
    const b = right[key]
    if (!a.counted || !b.counted) return Number(!a.counted) - Number(!b.counted) || byName(left, right)
    return sign * (a.credits * b.counted - b.credits * a.counted) || byName(left, right)
  })
}

/** A cell in two short parts, always in words: "In", "Late ½", "Bench" with "guild, ready", "Absent" with "last-minute". Null when it is blank: not listed or not counted. */
export function gridCellText(row: AttendanceRow | null): { word: string; detail: string } | null {
  if (!row || row.category === 'not-counted') return null
  if (row.category === 'in') return { word: 'In', detail: '' }
  if (row.category === 'late') return { word: `Late ${creditText(row.credit)}`, detail: '' }
  if (row.category === 'absent-scheduled') return { word: 'Absent', detail: 'scheduled' }
  if (row.category === 'absent-last-minute') return { word: 'Absent', detail: 'last-minute' }
  return { word: 'Bench', detail: `${row.category === 'bench-guild' ? 'guild' : 'self'}, ${row.ready ? 'ready' : 'not confirmed'}` }
}

/** "2026-12-09" as "Dec 9", with the weekday when asked ("Wed, Dec 9"). A plain date, so it never shifts with the viewer's time zone. */
export function shortDate(date: string, weekday = false): string {
  const day = new Date(`${date}T12:00:00Z`)
  return Number.isNaN(day.getTime()) ? date : day.toLocaleDateString('en-US', { ...(weekday ? { weekday: 'short' as const } : {}), month: 'short', day: 'numeric', timeZone: 'UTC' })
}
