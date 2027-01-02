// A raid's attendance (shared/raids/attendance.ts, RAID-005): the categories and their words, the credits, the row validator the rules rely on, the one
// percentage every figure uses, and the entry a save writes. Every name and id here is invented: this repository is public.
import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import {
  ATTENDANCE_CATEGORIES,
  ATTENDANCE_SEEN_MAX,
  attendanceCategoryLabel,
  attendanceCellText,
  attendanceChange,
  attendanceCounts,
  attendanceCredit,
  attendancePeopleProblems,
  attendancePercent,
  attendancePercentText,
  attendanceRecordId,
  attendanceRowProblem,
  countedPeople,
  creditText,
  LATE_CREDIT,
  LATE_STEPS,
  lateStepLabel,
  MAX_ATTENDANCE_PEOPLE,
  peopleChanges,
  personChangeText,
  personKey,
  readAttendanceEntry,
  readAttendanceRecord,
  readAttendanceRow,
  runLabel,
  sameValue,
  type AttendanceFigureRecord,
  type AttendancePeople,
  type AttendanceRow,
  type AttendanceRun,
} from '../../src/shared/raids/attendance.ts'

const row = (overrides: Partial<AttendanceRow> = {}): AttendanceRow => ({
  name: 'Jorren Ashvale', category: 'in', credit: 1, characterId: 'char-jorren', characterName: 'Jorren', className: 'Warrior', specialization: 'Protection', role: 'Tank',
  ...overrides,
})

describe('the categories', () => {
  test('are the seven the plan names, in order, each with its words', () => {
    assert.deepEqual([...ATTENDANCE_CATEGORIES], ['in', 'late', 'bench-guild', 'bench-self', 'absent-scheduled', 'absent-last-minute', 'not-counted'])
    assert.deepEqual(ATTENDANCE_CATEGORIES.map((category) => attendanceCategoryLabel[category]), [
      'In', 'Late', 'Bench (guild)', 'Bench (self)', 'Absent, scheduled', 'Absent, last-minute', 'Not counted',
    ])
  })

  test('the late steps earn three quarters, a half and a quarter of a raid', () => {
    assert.deepEqual([...LATE_STEPS], ['under-15', '15-60', 'over-60'])
    assert.deepEqual(LATE_STEPS.map((step) => [lateStepLabel[step], LATE_CREDIT[step]]), [['Under 15 minutes', 0.75], ['15 to 60 minutes', 0.5], ['Over an hour', 0.25]])
  })
})

describe('the credit of a row', () => {
  test('In earns 1, Late its step, a bench 1 only when ready, an absence 0', () => {
    assert.equal(attendanceCredit('in'), 1)
    assert.equal(attendanceCredit('late', 'under-15'), 0.75)
    assert.equal(attendanceCredit('late', '15-60'), 0.5)
    assert.equal(attendanceCredit('late', 'over-60'), 0.25)
    for (const bench of ['bench-guild', 'bench-self'] as const) {
      assert.equal(attendanceCredit(bench, null, true), 1)
      assert.equal(attendanceCredit(bench, null, false), 0, 'an unconfirmed bench is a missed raid')
      assert.equal(attendanceCredit(bench), 0)
    }
    assert.equal(attendanceCredit('absent-scheduled'), 0)
    assert.equal(attendanceCredit('absent-last-minute'), 0)
    assert.equal(attendanceCredit('not-counted'), 0)
  })

  test('a Late row with no step has no credit yet', () => {
    assert.equal(attendanceCredit('late'), null)
    assert.equal(attendanceCredit('late', null), null)
  })
})

describe('the words of a row', () => {
  test('say the category, the late credit and whether a bench was ready', () => {
    assert.equal(attendanceCellText({ category: 'in' }), 'In')
    assert.equal(attendanceCellText({ category: 'late', lateStep: 'under-15' }), 'Late ¾')
    assert.equal(attendanceCellText({ category: 'late', lateStep: '15-60' }), 'Late ½')
    assert.equal(attendanceCellText({ category: 'late', lateStep: 'over-60' }), 'Late ¼')
    assert.equal(attendanceCellText({ category: 'late', lateStep: null }), 'Late (how late not picked)')
    assert.equal(attendanceCellText({ category: 'bench-guild', ready: true }), 'Bench (guild), ready')
    assert.equal(attendanceCellText({ category: 'bench-self', ready: false }), 'Bench (self), not confirmed')
    assert.equal(attendanceCellText({ category: 'absent-scheduled' }), 'Absent, scheduled')
    assert.equal(attendanceCellText({ category: 'absent-last-minute' }), 'Absent, last-minute')
    assert.equal(attendanceCellText({ category: 'not-counted' }), 'Not counted')
  })

  test('a credit reads as a fraction when it is part of a raid', () => {
    assert.deepEqual([0.75, 0.5, 0.25, 1, 0].map(creditText), ['¾', '½', '¼', '1', '0'])
  })

  test('the counts give every category, zero included', () => {
    const counts = attendanceCounts([row(), row(), row({ category: 'absent-scheduled', credit: 0 })])
    assert.equal(counts.in, 2)
    assert.equal(counts['absent-scheduled'], 1)
    assert.equal(counts['not-counted'], 0)
    assert.equal(Object.keys(counts).length, 7)
  })
})

describe('the key of a person', () => {
  test('is the account when there is one, else the main, else the character', () => {
    assert.equal(personKey('uid-a', 'char-1'), 'uid:uid-a')
    assert.equal(personKey('uid-a', 'char-alt', 'char-1'), 'uid:uid-a')
    assert.equal(personKey(null, 'char-alt', 'char-1'), 'char:char-1', 'an alt counts toward its main')
    assert.equal(personKey(null, 'char-1'), 'char:char-1')
    assert.equal(personKey(undefined, 'char-1', null), 'char:char-1')
  })
})

describe('the row validator (the rules cannot look inside the map)', () => {
  test('accepts every row the editor can make', () => {
    const rows: AttendanceRow[] = [
      row(),
      row({ category: 'late', lateStep: '15-60', credit: 0.5 }),
      row({ category: 'bench-guild', ready: true, credit: 1 }),
      row({ category: 'bench-self', ready: false, credit: 0 }),
      row({ category: 'absent-scheduled', credit: 0 }),
      row({ category: 'absent-last-minute', credit: 0 }),
      row({ category: 'not-counted', credit: 0, className: null, specialization: null, role: null }),
    ]
    for (const value of rows) assert.equal(attendanceRowProblem('uid:uid-a', value), null, value.category)
    assert.equal(attendanceRowProblem('char:char-1', row()), null)
  })

  test('refuses a Late row with no step, and says so', () => {
    assert.match(attendanceRowProblem('uid:uid-a', row({ category: 'late', credit: 0.5 })) ?? '', /pick how late/)
  })

  test('refuses a credit that does not match the category', () => {
    assert.ok(attendanceRowProblem('uid:uid-a', row({ credit: 0.5 })))
    assert.ok(attendanceRowProblem('uid:uid-a', row({ category: 'late', lateStep: 'under-15', credit: 0.5 })))
    assert.ok(attendanceRowProblem('uid:uid-a', row({ category: 'bench-guild', ready: false, credit: 1 })), 'an unconfirmed bench earns nothing')
    assert.ok(attendanceRowProblem('uid:uid-a', row({ category: 'absent-scheduled', credit: 1 })))
  })

  test('refuses a step or a tick where it does not belong, and a bench with no tick', () => {
    assert.ok(attendanceRowProblem('uid:uid-a', row({ lateStep: 'under-15' })))
    assert.ok(attendanceRowProblem('uid:uid-a', row({ ready: true })))
    assert.ok(attendanceRowProblem('uid:uid-a', row({ category: 'bench-self', credit: 0 })))
  })

  test('refuses a bad key, an unknown field, a missing name or character and an unknown role', () => {
    assert.ok(attendanceRowProblem('player-1', row()))
    assert.ok(attendanceRowProblem('uid:', row()))
    assert.ok(attendanceRowProblem('char:a/b', row()))
    assert.ok(attendanceRowProblem('uid:uid-a', { ...row(), note: 'extra' }))
    assert.ok(attendanceRowProblem('uid:uid-a', row({ name: ' ' })))
    assert.ok(attendanceRowProblem('uid:uid-a', row({ characterId: '' })))
    assert.ok(attendanceRowProblem('uid:uid-a', row({ characterName: '' })))
    assert.ok(attendanceRowProblem('uid:uid-a', row({ role: 'Support' as AttendanceRow['role'] })))
    assert.ok(attendanceRowProblem('uid:uid-a', row({ category: 'present' as AttendanceRow['category'] })))
    assert.ok(attendanceRowProblem('uid:uid-a', 'In'))
  })

  test('a whole map: every problem, and no more than 150 people', () => {
    const people = (count: number) => Object.fromEntries(Array.from({ length: count }, (_, index) => [`char:char-${index}`, row({ characterId: `char-${index}` })]))
    assert.deepEqual(attendancePeopleProblems(people(MAX_ATTENDANCE_PEOPLE)), [])
    assert.equal(attendancePeopleProblems(people(MAX_ATTENDANCE_PEOPLE + 1)).length, 1)
    assert.equal(attendancePeopleProblems({ 'uid:a': row({ credit: 2 }), 'uid:b': row({ category: 'late', credit: 0 }) }).length, 2)
    assert.deepEqual(attendancePeopleProblems({}), [])
    const twice = attendancePeopleProblems({ 'char:char-moss': row({ name: 'Moss', characterId: 'char-moss', characterName: 'Moss' }), 'uid:uid-moss': row({ name: 'Moss Hale', characterId: 'char-moss', characterName: 'Moss' }) })
    assert.deepEqual(twice, ['Moss is listed twice, for Moss and Moss Hale: take one off the list.'], 'one person under the key from before and after a link')
    assert.equal(attendancePeopleProblems(['uid:a']).length, 1)
  })

  test('reading a stored row keeps only what the app writes', () => {
    assert.deepEqual(readAttendanceRow('uid:uid-a', row()), row())
    assert.equal(readAttendanceRow('uid:uid-a', row({ credit: 3 })), null)
  })
})

describe('a Late row saved when the late steps earned something else', () => {
  // The credit is saved with the row so that changing the steps later never rewrites a past figure: here "15 to 60 minutes" was saved at 0.4, and earns ½ now.
  const old = row({ category: 'late', lateStep: '15-60', credit: 0.4 })

  test('still reads, says its saved credit and counts with it', () => {
    assert.deepEqual(readAttendanceRow('uid:uid-a', old), old)
    const record = readAttendanceRecord('raid-1', { raidDate: '2026-12-09', raidName: 'Invented Night', people: { 'uid:uid-a': old }, rev: 1 })
    assert.ok(record)
    assert.equal(record.unreadable, 0)
    assert.deepEqual(record.people['uid:uid-a'], old)
    assert.equal(attendancePercent([record, { people: { 'uid:uid-a': row() } }], 'uid:uid-a'), 70)
    assert.equal(attendanceCellText(old), 'Late 0.4')
    assert.equal(attendanceCellText(row({ category: 'late', lateStep: '15-60', credit: 0.5 })), 'Late ½')
  })

  test('a stored Late credit must still be part of a raid, and every other credit exact', () => {
    for (const credit of [0, -0.25, 1.25, Number.NaN, Number.POSITIVE_INFINITY]) {
      assert.equal(readAttendanceRow('uid:uid-a', row({ category: 'late', lateStep: '15-60', credit })), null, String(credit))
    }
    assert.equal(readAttendanceRow('uid:uid-a', { ...old, credit: '0.4' }), null)
    assert.equal(readAttendanceRow('uid:uid-a', row({ category: 'late', credit: 0.4 })), null, 'a Late row still needs its step')
    assert.equal(readAttendanceRow('uid:uid-a', row({ category: 'bench-guild', ready: true, credit: 0.5 })), null)
  })

  test('a save needs what the step earns now, unless the row stays Late at the step it was saved with', () => {
    assert.ok(attendanceRowProblem('uid:uid-a', old))
    assert.equal(attendancePeopleProblems({ 'uid:uid-a': old }).length, 1, 'a first record has nothing saved')
    assert.deepEqual(attendancePeopleProblems({ 'uid:uid-a': old }, { 'uid:uid-a': old }), [])
    assert.deepEqual(attendancePeopleProblems({ 'uid:uid-a': { ...old, characterId: 'char-jorrin', characterName: 'Jorrin' } }, { 'uid:uid-a': old }), [], 'the step and the credit are what count')
    assert.equal(attendancePeopleProblems({ 'uid:uid-a': { ...old, lateStep: 'over-60' } }, { 'uid:uid-a': old }).length, 1, 'a new step earns what it earns now')
    assert.equal(attendancePeopleProblems({ 'uid:uid-a': { ...old, credit: 0.3 } }, { 'uid:uid-a': old }).length, 1)
    assert.equal(attendancePeopleProblems({ 'uid:uid-b': old }, { 'uid:uid-a': old }).length, 1, 'only the same person keeps it')
    assert.deepEqual(attendancePeopleProblems({ 'uid:uid-a': row({ category: 'late', lateStep: 'over-60', credit: 0.25 }) }, { 'uid:uid-a': old }), [])
  })

  test('a history line says the credits as saved', () => {
    const after = { 'uid:uid-a': row({ category: 'late', lateStep: 'over-60', credit: 0.25 }) }
    assert.deepEqual(peopleChanges({ 'uid:uid-a': old }, after).map(personChangeText), ['Jorren Ashvale: Late 0.4 → Late ¼'])
  })
})

describe('the percentage', () => {
  const KEY = 'uid:uid-jorren'
  const raid = (value: Pick<AttendanceRow, 'category' | 'credit'> | null, cancelled = false): AttendanceFigureRecord => ({ people: value ? { [KEY]: value } : {}, ...(cancelled ? { cancelled } : {}) })

  test('is credits divided by counted raids', () => {
    // In, In, Late ½: 2.5 of 3.
    const percent = attendancePercent([raid({ category: 'in', credit: 1 }), raid({ category: 'in', credit: 1 }), raid({ category: 'late', credit: 0.5 })], KEY)
    assert.ok(Math.abs((percent ?? 0) - 250 / 3) < 1e-9)
    assert.equal(attendancePercentText(percent), '83%')
  })

  test('counts an unconfirmed bench and an absence as missed raids', () => {
    assert.equal(attendancePercent([raid({ category: 'in', credit: 1 }), raid({ category: 'bench-guild', credit: 0 }), raid({ category: 'absent-last-minute', credit: 0 }), raid({ category: 'bench-self', credit: 1 })], KEY), 50)
  })

  test('leaves out Not counted rows, raids that do not list them and cancelled raids', () => {
    assert.equal(attendancePercent([raid({ category: 'in', credit: 1 }), raid({ category: 'not-counted', credit: 0 }), raid(null), raid({ category: 'absent-scheduled', credit: 0 }, true)], KEY), 100)
  })

  test('is null, shown as "no raids yet", when nothing counts', () => {
    assert.equal(attendancePercent([], KEY), null)
    assert.equal(attendancePercent([raid({ category: 'not-counted', credit: 0 }), raid(null)], KEY), null)
    assert.equal(attendancePercentText(null), 'no raids yet')
    assert.equal(attendancePercentText(0), '0%')
  })

  test('an exact half rounds up', () => {
    const tenRaids = [...Array.from({ length: 5 }, () => raid({ category: 'in', credit: 1 })), raid({ category: 'late', credit: 0.75 }), ...Array.from({ length: 4 }, () => raid({ category: 'absent-last-minute', credit: 0 }))]
    assert.equal(attendancePercent(tenRaids, KEY), 57.5)
    assert.equal(attendancePercentText(attendancePercent(tenRaids, KEY)), '58%')
    assert.equal(attendancePercentText(attendancePercent([raid({ category: 'in', credit: 1 }), ...Array.from({ length: 7 }, () => raid({ category: 'absent-scheduled', credit: 0 }))], KEY)), '13%')
  })
})

describe('stored documents', () => {
  const stored = { raidDate: '2026-12-09', raidName: 'Invented Night', people: { 'uid:uid-a': row(), 'uid:uid-b': { name: 'Broken' } }, rev: 2, createdBy: 'uid-l', updatedBy: 'uid-r' }

  test('a record keeps the rows it can read, counts the others and keeps what is stored for the entry', () => {
    const record = readAttendanceRecord('raid-1', stored)
    assert.ok(record)
    assert.deepEqual(Object.keys(record.people), ['uid:uid-a'])
    assert.equal(record.unreadable, 1)
    assert.equal(record.rev, 2)
    assert.equal(record.stored.people, stored.people)
  })

  test('a record with no revision or no people is not read', () => {
    assert.equal(readAttendanceRecord('raid-1', { ...stored, rev: 0 }), null)
    assert.equal(readAttendanceRecord('raid-1', { ...stored, people: [] }), null)
    assert.equal(readAttendanceRecord('raid-1', null), null)
  })

  test('an entry is read with its changed fields; a broken one is not', () => {
    const entry = readAttendanceEntry('attendance_raid-1_2', { raidId: 'raid-1', rev: 2, action: 'edit', item: 'Invented Night', changed: ['people', 'phase'], before: {}, after: {}, by: 'uid-r', byName: 'Invented Raider', reason: 'Came late' })
    assert.deepEqual(entry?.changed, ['people'])
    assert.equal(entry?.reason, 'Came late')
    assert.equal(readAttendanceEntry('x', { raidId: 'raid-1', rev: 1, action: 'delete', changed: [], before: {}, after: {} }), null)
  })
})

describe('the record of one raid of a night', () => {
  const green: AttendanceRun = { size: 20, teamKey: 'green', teamName: 'Green Team' }
  const noTeam: AttendanceRun = { size: 40, teamKey: null, teamName: null }
  const stored = { raidDate: '2026-12-09', raidName: 'Invented Night', people: { 'uid:uid-a': row() }, rev: 1 }

  test('its id is the scheduled raid, the size and the team; a whole night has the raid alone', () => {
    assert.equal(attendanceRecordId('raid-1', green), 'raid-1.20.green')
    assert.equal(attendanceRecordId('raid-1', noTeam), 'raid-1.40')
    assert.equal(attendanceRecordId('raid-1', null), 'raid-1')
    assert.deepEqual([green, noTeam].map(runLabel), ['20-player, Green Team', '40-player'])
  })

  test('reads back as that raid, and a whole night as no raid in particular', () => {
    const record = readAttendanceRecord('raid-1.20.green', { ...stored, raidId: 'raid-1', ...green })
    assert.deepEqual([record?.id, record?.raidId, record?.run], ['raid-1.20.green', 'raid-1', green])
    assert.deepEqual(readAttendanceRecord('raid-1.40', { ...stored, raidId: 'raid-1', ...noTeam })?.run, noTeam)
    const night = readAttendanceRecord('raid-1', stored)
    assert.deepEqual([night?.id, night?.raidId, night?.run], ['raid-1', 'raid-1', null])
  })

  test('a record whose raid cannot be read is not taken for a whole night', () => {
    assert.equal(readAttendanceRecord('raid-1.25', { ...stored, raidId: 'raid-1', size: 25, teamKey: null, teamName: null }), null)
    assert.equal(readAttendanceRecord('raid-1.20.green', { ...stored, raidId: 'raid-1', size: 20, teamKey: 'green', teamName: null }), null)
  })

  test('somebody on the bench two teams of a size share is counted once, and an In always stays', () => {
    const person = (category: AttendanceRow['category'], ready?: boolean) => row({ category, ...(ready === undefined ? {} : { ready }), credit: attendanceCredit(category, undefined, ready) ?? 0 })
    const counted = (...records: [number | null, AttendanceRow][]) => countedPeople(records.map(([size, one]) => ({ size, people: { 'uid:a': one } }))).map((people) => people['uid:a']?.category ?? null)
    assert.deepEqual(counted([20, person('bench-guild', true)], [20, person('bench-guild', true)]), ['bench-guild', null])
    assert.deepEqual(counted([20, person('bench-guild', false)], [20, person('bench-guild', true)]), [null, 'bench-guild'], 'the one they were ready for')
    assert.deepEqual(counted([20, person('bench-guild', true)], [20, person('in')]), [null, 'in'])
    assert.deepEqual(counted([20, person('bench-guild', true)], [20, person('absent-last-minute')]), [null, 'absent-last-minute'], 'their own team is what they are held to')
    assert.deepEqual(counted([40, person('bench-guild', true)], [20, person('bench-guild', true)]), ['bench-guild', 'bench-guild'], 'the 40 and the 20 are two raids')
    assert.deepEqual(counted([20, person('in')], [20, person('in')]), ['in', 'in'], 'a main in one 20 and an alt in the other raided twice')
    assert.deepEqual(counted([20, person('bench-guild', true)], [20, person('not-counted')]), ['bench-guild', 'not-counted'])
  })

  test('somebody moved to the other team of a size is not missed from their own, and somebody who came to neither or only to the 40 is', () => {
    const person = (category: AttendanceRow['category'], lateStep?: AttendanceRow['lateStep']) => row({ category, ...(lateStep ? { lateStep } : {}), credit: attendanceCredit(category, lateStep) ?? 0 })
    const counted = (...records: [number | null, AttendanceRow][]) => countedPeople(records.map(([size, one]) => ({ size, people: { 'uid:a': one } }))).map((people) => people['uid:a']?.category ?? null)
    assert.deepEqual(counted([20, person('absent-last-minute')], [20, person('in')]), [null, 'in'])
    assert.deepEqual(counted([20, person('late', 'over-60')], [20, person('absent-scheduled')]), ['late', null])
    assert.deepEqual(counted([20, person('absent-last-minute')], [20, person('absent-scheduled')]), ['absent-last-minute', 'absent-scheduled'])
    assert.deepEqual(counted([40, person('in')], [20, person('absent-last-minute')]), ['in', 'absent-last-minute'])
    assert.deepEqual(counted([20, person('absent-last-minute')], [20, person('not-counted')]), ['absent-last-minute', 'not-counted'])
  })
})

describe('what the addon saw', () => {
  test('is a short note on a row, kept as it is, and nothing else', () => {
    const noted = row({ seen: 'left after Invented Boss' })
    assert.equal(attendanceRowProblem('uid:uid-a', noted), null)
    assert.deepEqual(readAttendanceRow('uid:uid-a', noted), noted)
    assert.equal(attendanceRowProblem('uid:uid-a', row({ seen: 'x'.repeat(ATTENDANCE_SEEN_MAX) })), null)
    for (const seen of ['', 'x'.repeat(ATTENDANCE_SEEN_MAX + 1), 5, null]) assert.ok(attendanceRowProblem('uid:uid-a', { ...row(), seen } as AttendanceRow), JSON.stringify(seen)?.slice(0, 20))
  })

  test('changes no credit, and the history says it', () => {
    const before = { 'uid:a': row() }
    const after = { 'uid:a': row({ seen: 'left after Invented Boss' }) }
    assert.deepEqual(peopleChanges(before, after).map(personChangeText), ['Jorren Ashvale: addon: left after Invented Boss'])
    assert.deepEqual(peopleChanges(after, before).map(personChangeText), ['Jorren Ashvale: addon note taken off (was "left after Invented Boss")'])
  })
})

describe('the entry a save writes', () => {
  const people: AttendancePeople = { 'uid:uid-a': row(), 'char:char-2': row({ name: 'Mirelle Dunmore', characterId: 'char-2', characterName: 'Mirelle', category: 'absent-scheduled', credit: 0 }) }
  const next = { raidDate: '2026-12-09', raidName: 'Invented Night', people }

  test('the first record is revision 1, a create of all three fields with nothing before', () => {
    assert.deepEqual(attendanceChange(null, next), { rev: 1, action: 'create', item: 'Invented Night', changed: ['raidDate', 'raidName', 'people'], before: {}, after: next })
  })

  test('a correction is the next revision and lists only what differs, with the stored values before', () => {
    const record = readAttendanceRecord('raid-1', { ...next, rev: 1 })
    assert.ok(record)
    const corrected = { ...people, 'uid:uid-a': row({ category: 'late', lateStep: '15-60', credit: 0.5 }) }
    const change = attendanceChange(record, { ...next, raidName: 'Renamed Night', people: corrected })
    assert.deepEqual(change, {
      rev: 2, action: 'edit', item: 'Invented Night', changed: ['raidName', 'people'],
      before: { raidName: 'Invented Night', people }, after: { raidName: 'Renamed Night', people: corrected },
    })
  })

  test('nothing to save when nothing differs, whatever the order of the keys', () => {
    const record = readAttendanceRecord('raid-1', { ...next, rev: 3 })
    assert.ok(record)
    const reordered = Object.fromEntries(Object.entries(people).reverse().map(([key, value]) => [key, Object.fromEntries(Object.entries(value).reverse())]))
    assert.equal(attendanceChange(record, { ...next, people: reordered as AttendancePeople }), null)
  })

  test('sameValue compares maps by key and lists by position', () => {
    assert.ok(sameValue({ a: 1, b: { c: [1, 2] } }, { b: { c: [1, 2] }, a: 1 }))
    assert.ok(!sameValue({ a: 1 }, { a: 1, b: undefined }))
    assert.ok(!sameValue([1, 2], [2, 1]))
    assert.ok(!sameValue(null, {}))
  })
})

describe('what a correction changed, person by person', () => {
  test('one line per person whose row differs, by name', () => {
    const before = { 'uid:a': row({ name: 'Jorren Ashvale' }), 'uid:b': row({ name: 'Garrick Vole', characterId: 'char-g', characterName: 'Garrick' }), 'uid:c': row({ name: 'Mirelle Dunmore' }) }
    const after = {
      'uid:a': row({ name: 'Jorren Ashvale', category: 'late', lateStep: '15-60', credit: 0.5 }),
      'uid:b': row({ name: 'Garrick Vole', characterId: 'char-g2', characterName: 'Garrock' }),
      'uid:c': row({ name: 'Mirelle Dunmore' }),
      'char:d': row({ name: 'Tamsin Reed', category: 'bench-self', ready: true, credit: 1 }),
    }
    assert.deepEqual(peopleChanges(before, after).map(personChangeText), [
      'Garrick Vole: played Garrock (was Garrick)',
      'Jorren Ashvale: In → Late ½',
      'Tamsin Reed: added as Bench (self), ready',
    ])
    assert.deepEqual(peopleChanges(after, before).map(personChangeText), [
      'Garrick Vole: played Garrick (was Garrock)',
      'Jorren Ashvale: Late ½ → In',
      'Tamsin Reed: taken off (was Bench (self), ready)',
    ])
  })
})
