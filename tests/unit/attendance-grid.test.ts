// The grid of Raid History's Attendance section (RAID-005, slice 2): its periods and weeks, who a saved row counts for today, the figures, the order and
// the words of a cell. Every name and id here is invented: this repository is public.
import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import {
  attendanceGrid, currentPeople, currentPersonKey, gridCellText, gridSince, periodRaids, recentStart, shortDate, sortPeople, weekStart, type GridPeriod, type GridPerson,
} from '../../src/features/raid-history/attendanceGridData.ts'
import { attendanceCredit, attendanceRecordId, attendanceTotals, creditSumText, readAttendanceRecord, totalsPercent, type AttendancePeople, type AttendanceRecord, type AttendanceRow, type AttendanceRun } from '../../src/shared/raids/attendance.ts'

const NOW = Date.parse('2026-12-26T18:00:00Z')
const TODAY = '2026-12-26'
// Three phases: the first with no date, the second from September 1, the third from December 8.
const settings = { phaseHistory: ['Phase 0', 'Phase 1'], phaseStarts: ['', '2026-09-01', '2026-12-08'] }

type Raid = { id: string; name: string; date: string; size: 10 | 20 | 40; zones?: { size: 10 | 20 | 40 }[]; status?: string; startsAt?: { toMillis(): number } }
const raid = (id: string, date: string, more: Partial<Raid> = {}): Raid => ({ id, name: `Raid ${id}`, date, size: 20, startsAt: { toMillis: () => Date.parse(`${date}T23:30:00Z`) }, ...more })

const row = (characterId: string, category: AttendanceRow['category'], more: Partial<AttendanceRow> = {}): AttendanceRow => ({
  name: `Saved ${characterId}`, category, credit: attendanceCredit(category, more.lateStep, more.ready) ?? 0,
  ...(category === 'bench-guild' || category === 'bench-self' ? { ready: false } : {}),
  characterId, characterName: `Played ${characterId}`, className: 'Mage', specialization: 'Frost', role: 'Ranged', ...more,
})
const record = (raidId: string, date: string, people: AttendancePeople): AttendanceRecord => {
  const read = readAttendanceRecord(raidId, { raidDate: date, raidName: `Raid ${raidId}`, people, rev: 1 })
  assert.ok(read)
  assert.equal(read.unreadable, 0, 'the test rows are rows the app could have written')
  return read
}
/** The record of one raid of a night. */
const runRecord = (raidId: string, date: string, run: AttendanceRun, people: AttendancePeople): AttendanceRecord => {
  const read = readAttendanceRecord(attendanceRecordId(raidId, run), { raidId, ...run, raidDate: date, raidName: `Raid ${raidId}`, people, rev: 1 })
  assert.ok(read)
  return read
}
const records = (...list: AttendanceRecord[]) => list

const roster = [
  { id: 'jorren', name: 'Jorren', surname: 'Ashvale', className: 'Warrior', specialization: 'Protection', role: 'Tank' as const, linkedUid: 'u-jorren' },
  { id: 'jorren-alt', name: 'Pell', className: 'Mage', specialization: 'Frost', role: 'Ranged' as const, mainId: 'jorren' },
  { id: 'garrick', name: 'Garrick', surname: 'Vole', className: 'Paladin', specialization: 'Protection', role: 'Tank' as const, linkedUid: 'u-garrick' },
  { id: 'mirelle', name: 'Mirelle', surname: 'Dunmore', className: 'Priest', specialization: 'Holy', role: 'Healer' as const },
  // (its id sorts before its main's)
  { id: 'brisk-alt', name: 'Brisk', className: 'Druid', specialization: 'Restoration', role: 'Healer' as const, mainId: 'garrick' },
]
const displayNames = new Map([['u-jorren', 'Jory']])
const grid = (raids: Raid[], list: AttendanceRecord[], period: GridPeriod = 2, people: typeof roster = roster) =>
  attendanceGrid({ raids, records: list, roster: people, displayNames, settings, period, now: NOW, today: TODAY })
const everyone = <T>(view: { sections: { people: GridPerson<T>[] }[] }) => view.sections.flatMap((section) => section.people)

describe('the periods of the grid', () => {
  test('the last three months start on the same day three calendar months ago, or on the last day a shorter month has', () => {
    assert.equal(recentStart('2026-12-26'), '2026-09-26')
    assert.equal(recentStart('2026-05-31'), '2026-02-28')
    assert.equal(recentStart('2028-05-30'), '2028-02-29')
    assert.equal(recentStart('2027-01-31'), '2026-10-31')
    assert.equal(recentStart('2027-03-15'), '2026-12-15')
  })

  test('a raid week starts on Tuesday, across the end of a month and a year', () => {
    assert.equal(weekStart('2026-12-08'), '2026-12-08')
    assert.equal(weekStart('2026-12-14'), '2026-12-08')
    assert.equal(weekStart('2026-12-15'), '2026-12-15')
    assert.equal(weekStart('2027-01-02'), '2026-12-29')
    assert.equal(weekStart('not a date'), 'not a date')
  })

  const raids = [
    raid('d', '2026-12-22'), raid('a', '2026-09-20'), raid('b', '2026-09-26'), raid('c', '2026-12-08'),
    raid('off', '2026-12-10', { status: 'cancelled' }), raid('soon', '2026-12-29'), raid('old', '2026-12-11', { startsAt: undefined }),
  ]
  test("a phase's raids are those dated in it that have started and are not cancelled, oldest first", () => {
    assert.deepEqual(periodRaids(raids, settings, 2, NOW, TODAY).map(({ id }) => id), ['c', 'd'])
    assert.deepEqual(periodRaids(raids, settings, 1, NOW, TODAY).map(({ id }) => id), ['a', 'b'])
    assert.deepEqual(periodRaids(raids, settings, 'recent', NOW, TODAY).map(({ id }) => id), ['b', 'c', 'd'], 'the first day counts, the day before does not')
  })

  test('records are read from the earliest raid of the phase or of the last three months, and not at all with none', () => {
    assert.equal(gridSince(raids, settings, 2, NOW, TODAY), '2026-09-26', 'the current phase still needs three months')
    assert.equal(gridSince(raids, settings, 1, NOW, TODAY), '2026-09-20', 'an older phase starts before them')
    assert.equal(gridSince([raid('soon', '2026-12-29')], settings, 2, NOW, TODAY), null)
  })
})

describe('who a saved row counts for today', () => {
  const byId = new Map(roster.map((character) => [character.id, character]))
  const linked = new Set(['u-jorren', 'u-garrick'])
  const key = (saved: string, characterId: string) => currentPersonKey(saved, characterId, byId, linked)

  test('someone recorded before their character was linked counts for the account, whatever character they played', () => {
    assert.equal(key('char:jorren', 'jorren'), 'uid:u-jorren')
    assert.equal(key('char:jorren', 'jorren-alt'), 'uid:u-jorren')
    assert.equal(key('char:jorren-alt', 'jorren-alt'), 'uid:u-jorren', 'recorded before the alt had a main')
  })

  test('someone recorded under an account that was unlinked since counts for the character', () => {
    assert.equal(key('uid:u-gone', 'mirelle'), 'char:mirelle')
  })

  test("an account's raids never pass to another account that has the character now", () => {
    assert.equal(key('uid:u-gone', 'jorren'), 'uid:u-gone')
    assert.equal(key('uid:u-garrick', 'jorren'), 'uid:u-garrick')
  })

  test('an account whose link moved to another character keeps its raids, and the character it left does not get them', () => {
    assert.equal(key('uid:u-jorren', 'mirelle'), 'uid:u-jorren')
  })

  test('someone recorded under a main counts for that main, whoever the character they played belongs to now', () => {
    assert.equal(key('char:mirelle', 'jorren-alt'), 'char:mirelle')
    assert.equal(key('char:jorren', 'mirelle'), 'uid:u-jorren')
  })

  test('someone the roster no longer holds keeps the key they were saved with', () => {
    assert.equal(key('uid:u-gone', 'deleted'), 'uid:u-gone')
    assert.equal(key('char:deleted', 'deleted'), 'char:deleted')
    assert.equal(key('char:deleted', 'mirelle'), 'char:mirelle', 'the main is gone and the character is on the roster')
  })

  test('two rows that are one person now are one raid for them, by the better row', () => {
    const merge = (first: AttendanceRow, second: AttendanceRow) => {
      const people = currentPeople({ 'uid:u-jorren': first, 'char:jorren-alt': second }, byId, linked)
      assert.deepEqual(Object.keys(people), ['uid:u-jorren'])
      return people['uid:u-jorren'].category
    }
    assert.equal(merge(row('jorren', 'absent-last-minute'), row('jorren-alt', 'in')), 'in')
    assert.equal(merge(row('jorren', 'in'), row('jorren-alt', 'bench-guild')), 'in')
    assert.equal(merge(row('jorren', 'not-counted'), row('jorren-alt', 'absent-scheduled')), 'absent-scheduled', 'a row that counts wins over one that does not')
    assert.equal(merge(row('jorren', 'bench-self', { ready: true, credit: 1 }), row('jorren-alt', 'in')), 'in', 'the same credit: the category listed first')
  })
})

describe('the grid', () => {
  const raids = [raid('sep', '2026-09-20'), raid('nov', '2026-11-10'), raid('one', '2026-12-08'), raid('two', '2026-12-10'), raid('three', '2026-12-15'), raid('open', '2026-12-22')]
  const list = records(
    record('sep', '2026-09-20', { 'uid:u-garrick': row('garrick', 'absent-last-minute') }),
    record('nov', '2026-11-10', { 'uid:u-jorren': row('jorren', 'absent-scheduled'), 'uid:u-garrick': row('garrick', 'in') }),
    record('one', '2026-12-08', { 'uid:u-jorren': row('jorren', 'in'), 'char:mirelle': row('mirelle', 'bench-self') }),
    record('two', '2026-12-10', { 'char:jorren': row('jorren-alt', 'late', { lateStep: '15-60' }), 'char:mirelle': row('mirelle', 'in'), 'char:gone': row('gone', 'in', { name: 'Tobin Reyes' }) }),
    record('three', '2026-12-15', { 'uid:u-jorren': row('jorren', 'in'), 'char:mirelle': row('mirelle', 'not-counted') }),
  )

  test('has a column for each raid of the phase, recorded or not, under its week, with how many played', () => {
    const view = grid(raids, list)
    assert.deepEqual(view.columns.map((column) => [column.raid.id, column.recorded, column.played]), [['one', true, 1], ['two', true, 3], ['three', true, 1], ['open', false, null]])
    assert.deepEqual(view.weeks, [{ week: '2026-12-08', columns: 2 }, { week: '2026-12-15', columns: 1 }, { week: '2026-12-22', columns: 1 }])
    assert.equal(view.unreadable, 0)
  })

  test('groups everyone by the role of their main, with the played count of each role', () => {
    const view = grid(raids, list)
    assert.deepEqual(view.sections.map((section) => [section.label, section.people.map((person) => person.name), section.played]), [
      ['Tanks', ['Garrick Vole', 'Jory'], [1, 1, 1, null]],
      ['Healers', ['Mirelle Dunmore'], [0, 1, 0, null]],
      ['Ranged', ['Tobin Reyes'], [0, 1, 0, null]],
    ])
  })

  test('works out both figures from the same rows, and leaves out what does not count', () => {
    const [garrick, jorren, mirelle, tobin] = everyone(grid(raids, list))
    // In, Late ½ (on an alt, saved under the main), In: 2½ of 3; three months add an absence.
    assert.deepEqual([jorren.period, jorren.recent], [{ counted: 3, credits: 2.5 }, { counted: 4, credits: 2.5 }])
    // An unconfirmed bench is a missed raid, and Not counted is no raid.
    assert.deepEqual([mirelle.period, mirelle.recent], [{ counted: 2, credits: 1 }, { counted: 2, credits: 1 }])
    // No raid in the phase, one in three months; the September absence is older than both.
    assert.deepEqual([garrick.period, garrick.recent], [{ counted: 0, credits: 0 }, { counted: 1, credits: 1 }])
    assert.deepEqual(tobin.period, { counted: 1, credits: 1 })
    assert.equal(totalsPercent(garrick.period), null)
  })

  test("shows a finished phase with that phase's figure beside the last three months", () => {
    const view = grid(raids, list, 1)
    assert.deepEqual(view.columns.map((column) => column.raid.id), ['sep', 'nov'])
    const garrick = everyone(view).find((person) => person.name === 'Garrick Vole')
    assert.deepEqual([garrick?.period, garrick?.recent], [{ counted: 2, credits: 1 }, { counted: 1, credits: 1 }])
  })

  test('lists every raid behind the figures, newest first, saying which figure each is in', () => {
    const jorren = everyone(grid(raids, list)).find((person) => person.name === 'Jory')
    assert.deepEqual(jorren?.raids.map((entry) => [entry.raid.id, entry.row.category, entry.inPeriod, entry.recent]), [
      ['three', 'in', true, true], ['two', 'late', true, true], ['one', 'in', true, true], ['nov', 'absent-scheduled', false, true],
    ])
    assert.deepEqual([jorren?.mainName, jorren?.className, jorren?.specialization, jorren?.onRoster], ['Jorren Ashvale', 'Warrior', 'Protection', true])
    // A cell each, blank where the person is not listed or the raid is not recorded.
    assert.deepEqual(jorren?.cells.map((cell) => cell?.category ?? null), ['in', 'late', 'in', null])
  })

  test("shows a person as their main, whichever of their characters is first on the roster", () => {
    const garrick = everyone(grid(raids, list)).find((person) => person.key === 'uid:u-garrick')
    assert.deepEqual([garrick?.name, garrick?.className, garrick?.specialization, garrick?.role], ['Garrick Vole', 'Paladin', 'Protection', 'Tank'])
  })

  test('counts a ready bench as a raid earned, and never as played', () => {
    const view = grid(raids, records(record('one', '2026-12-08', { 'char:mirelle': row('mirelle', 'bench-guild', { ready: true }), 'uid:u-jorren': row('jorren', 'late', { lateStep: 'over-60' }) })))
    assert.deepEqual([view.columns[0].played, view.sections.map((section) => section.played[0])], [1, [1, 0]])
    assert.deepEqual(everyone(view).find((person) => person.key === 'char:mirelle')?.period, { counted: 1, credits: 1 })
  })

  test('keeps someone who left the roster, as their latest row has them', () => {
    const tobin = everyone(grid(raids, list)).at(-1)
    assert.deepEqual([tobin?.name, tobin?.mainName, tobin?.className, tobin?.role, tobin?.onRoster], ['Tobin Reyes', null, 'Mage', 'Ranged', false])
  })

  test('a raid cancelled after it was recorded counts for nobody', () => {
    const view = grid(raids.map((entry) => entry.id === 'one' ? { ...entry, status: 'cancelled' } : entry), list)
    assert.deepEqual(view.columns.map((column) => column.raid.id), ['two', 'three', 'open'])
    assert.deepEqual(everyone(view).find((person) => person.name === 'Jory')?.period, { counted: 2, credits: 1.5 })
  })

  test('someone who only has Not counted rows is not listed, and nobody is with no records', () => {
    assert.deepEqual(grid(raids, records(record('one', '2026-12-08', { 'char:mirelle': row('mirelle', 'not-counted') }))).sections, [])
    assert.deepEqual(grid(raids, []).sections, [])
  })

  test('says how many stored rows it could not read', () => {
    const broken = readAttendanceRecord('one', { raidDate: '2026-12-08', raidName: 'Raid one', people: { 'char:mirelle': row('mirelle', 'in'), 'char:bad': { category: 'in' } }, rev: 1 })
    assert.equal(grid(raids, [broken!]).unreadable, 1)
  })
})

describe('a night with several raids', () => {
  const BROWN: AttendanceRun = { size: 40, teamKey: 'brown', teamName: 'Brown Team' }
  const GREEN: AttendanceRun = { size: 20, teamKey: 'green', teamName: 'Green Team' }
  const PINK: AttendanceRun = { size: 20, teamKey: 'pink', teamName: 'Pink Team' }
  const night = raid('night', '2026-12-10', { size: 40, zones: [{ size: 20 }, { size: 40 }] })
  const bench = (id: string, ready = true) => row(id, 'bench-guild', { ready })

  test('has a column for each raid, the 40 first, and one that says what is not recorded yet', () => {
    const view = grid([night], records(runRecord('night', '2026-12-10', GREEN, { 'uid:u-jorren': row('jorren', 'in') })))
    assert.deepEqual(view.columns.map((column) => [column.id, column.run?.teamName ?? null, column.recorded, column.played]), [['night.40', null, false, null], ['night.20.green', 'Green Team', true, 1]])
    assert.deepEqual(view.weeks, [{ week: '2026-12-08', columns: 2 }])
  })

  test('the 40 and the 20 each count for whoever is in them, and for nobody else', () => {
    const view = grid([night], records(
      runRecord('night', '2026-12-10', GREEN, { 'uid:u-jorren': row('jorren', 'absent-last-minute'), 'char:mirelle': row('mirelle', 'in') }),
      runRecord('night', '2026-12-10', BROWN, { 'uid:u-jorren': row('jorren', 'in'), 'uid:u-garrick': row('garrick', 'in') }),
    ))
    const figures = Object.fromEntries(everyone(view).map((person) => [person.name, [person.period.credits, person.period.counted]]))
    assert.deepEqual(figures, { 'Jory': [1, 2], 'Garrick Vole': [1, 1], 'Mirelle Dunmore': [1, 1] })
    const jorren = everyone(view).find((person) => person.name === 'Jory')
    assert.deepEqual(jorren?.raids.map(({ run, row: saved }) => [run?.size, saved.category]), [[20, 'absent-last-minute'], [40, 'in']])
    assert.deepEqual(jorren?.cells.map((cell) => cell?.category), ['in', 'absent-last-minute'])
  })

  test('a bench two teams of a size share counts once, under the person they are today', () => {
    const view = grid([night], records(
      runRecord('night', '2026-12-10', GREEN, { 'char:mirelle': bench('mirelle'), 'char:jorren': bench('jorren'), 'uid:u-garrick': bench('garrick', false) }),
      runRecord('night', '2026-12-10', PINK, { 'char:mirelle': bench('mirelle'), 'uid:u-jorren': row('jorren', 'in'), 'uid:u-garrick': bench('garrick') }),
      runRecord('night', '2026-12-10', BROWN, { 'char:mirelle': bench('mirelle') }),
    ))
    const figures = Object.fromEntries(everyone(view).map((person) => [person.name, [person.period.credits, person.period.counted]]))
    // Mirelle waited for the 40 and for the 20s; Jorren raided with Pink (the bench row is from before their character was linked); Garrick was ready for one.
    assert.deepEqual(figures, { 'Mirelle Dunmore': [2, 2], 'Jory': [1, 1], 'Garrick Vole': [1, 1] })
  })

  test("a whole night's record, from before each raid had its own, stays one column", () => {
    const view = grid([night], records(record('night', '2026-12-10', { 'uid:u-jorren': row('jorren', 'in') })))
    assert.deepEqual(view.columns.map((column) => [column.id, column.run, column.recorded]), [['night', null, true]])
    assert.deepEqual(everyone(view)[0].period, { counted: 1, credits: 1 })
  })
})

describe('the order of a role group', () => {
  const person = (name: string, period: [number, number], recent: [number, number]) => ({
    key: `char:${name}`, name, period: { credits: period[0], counted: period[1] }, recent: { credits: recent[0], counted: recent[1] },
  }) as GridPerson<Raid>
  const people = [person('Bram', [1, 2], [3, 4]), person('Ansel', [2, 4], [1, 4]), person('Cole', [0, 0], [4, 4]), person('Dara', [1, 3], [0, 0]), person('Edda', [3, 3], [2, 4])]
  const names = (key: 'name' | 'period' | 'recent', direction: 'asc' | 'desc') => sortPeople(people, { key, direction }).map(({ name }) => name)

  test('is by name, or by a figure with the lowest first, equal shares by name and nobody without a raid ahead of a figure', () => {
    assert.deepEqual(names('name', 'asc'), ['Ansel', 'Bram', 'Cole', 'Dara', 'Edda'])
    assert.deepEqual(names('name', 'desc'), ['Edda', 'Dara', 'Cole', 'Bram', 'Ansel'])
    assert.deepEqual(names('period', 'asc'), ['Dara', 'Ansel', 'Bram', 'Edda', 'Cole'])
    assert.deepEqual(names('period', 'desc'), ['Edda', 'Ansel', 'Bram', 'Dara', 'Cole'])
    assert.deepEqual(names('recent', 'asc'), ['Ansel', 'Edda', 'Bram', 'Cole', 'Dara'])
  })
})

describe('the words of the grid', () => {
  test('every category is said in words, and a raid that does not count is blank', () => {
    const words = (value: AttendanceRow | null) => { const text = gridCellText(value); return text && [text.word, text.detail] }
    assert.deepEqual(words(row('a', 'in')), ['In', ''])
    assert.deepEqual(words(row('a', 'late', { lateStep: 'under-15' })), ['Late ¾', ''])
    assert.deepEqual(words(row('a', 'late', { lateStep: 'under-15', credit: 0.5 })), ['Late ½', ''], 'the credit it was saved with')
    assert.deepEqual(words(row('a', 'bench-guild', { ready: true })), ['Bench', 'guild, ready'])
    assert.deepEqual(words(row('a', 'bench-self')), ['Bench', 'self, not confirmed'])
    assert.deepEqual(words(row('a', 'absent-scheduled')), ['Absent', 'scheduled'])
    assert.deepEqual(words(row('a', 'absent-last-minute')), ['Absent', 'last-minute'])
    assert.equal(words(row('a', 'not-counted')), null)
    assert.equal(words(null), null)
  })

  test('dates are short, and never shift a day', () => {
    assert.equal(shortDate('2026-12-09'), 'Dec 9')
    assert.equal(shortDate('2026-12-09', true), 'Wed, Dec 9')
  })

  test('a sum of credits reads as a number with a fraction', () => {
    assert.deepEqual([0, 0.5, 1, 2.75, 12.25, 0.6, 1.1 + 2.2].map(creditSumText), ['0', '½', '1', '2¾', '12¼', '0.6', '3.3'])
  })

  test('the totals leave out cancelled raids, Not counted rows and people not listed', () => {
    const people = { 'char:a': row('a', 'in') }
    assert.deepEqual(attendanceTotals([{ people }, { people, cancelled: true }, { people: { 'char:a': row('a', 'not-counted') } }, { people: {} }], 'char:a'), { counted: 1, credits: 1 })
    assert.deepEqual(attendanceTotals([{ people }], 'constructor'), { counted: 0, credits: 0 })
  })
})
