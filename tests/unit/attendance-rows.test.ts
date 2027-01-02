// Raid History's Attendance section (RAID-005): which raids are listed, the editor's rows and groups, adding from the roster, and the words of the history.
// Every name and id here is invented: this repository is public.
import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { countsText, entryLines, entryTitle } from '../../src/features/raid-history/attendanceHistory.ts'
import {
  earliestDate, editorRowCredit, editorWarnings, groupByRole, recordableRaids, rosterChoiceLabel, rosterChoices, rosterPersonKey, rowFromRoster, rowsFromRecord, rowsToPeople, type EditorRow,
} from '../../src/features/raid-history/attendanceRows.ts'
import { attendanceChange, attendanceCounts, attendancePeopleProblems, readAttendanceRecord, type AttendanceRow } from '../../src/shared/raids/attendance.ts'

const NOW = Date.parse('2026-12-10T12:00:00Z')
const HOUR = 3_600_000
const at = (hours: number) => ({ toMillis: () => NOW + hours * HOUR })

describe('the raids listed', () => {
  test('are those that have started and are not cancelled, newest first', () => {
    const raids = [
      { id: 'a', date: '2026-12-08', startsAt: at(-50) },
      { id: 'b', date: '2026-12-09', startsAt: at(-10), status: 'complete' },
      { id: 'c', date: '2026-12-10', startsAt: at(-1) },
      { id: 'd', date: '2026-12-11', startsAt: at(20) },
      { id: 'e', date: '2026-12-09', startsAt: at(-12), status: 'cancelled' },
      { id: 'f', date: '2026-12-01' },
      { id: 'g', date: '2026-12-10', startsAt: at(0) },
    ]
    assert.deepEqual(recordableRaids(raids, NOW).map((raid) => raid.id), ['g', 'c', 'b', 'a'])
  })

  test('the list asks for records from the earliest date shown', () => {
    assert.equal(earliestDate([{ date: '2026-12-10' }, { date: '2026-11-03' }, { date: '2026-12-01' }]), '2026-11-03')
    assert.equal(earliestDate([]), null)
  })
})

const editorRow = (overrides: Partial<EditorRow> = {}): EditorRow => ({
  key: 'uid:uid-a', name: 'Jorren Ashvale', category: 'in', lateStep: null, ready: false, characterId: 'char-a', characterName: 'Jorren', className: 'Warrior', specialization: 'Protection', role: 'Tank', savedLate: null, seen: null,
  ...overrides,
})

describe('the rows of the editor', () => {
  test('save with their credit, a step only when Late and a tick only on a bench', () => {
    const { people, missingStep } = rowsToPeople([
      editorRow(),
      editorRow({ key: 'uid:b', name: 'Garrick', category: 'late', lateStep: 'over-60', ready: true }),
      editorRow({ key: 'uid:c', name: 'Mirelle', category: 'bench-self', ready: true, lateStep: 'under-15' }),
      editorRow({ key: 'uid:d', name: 'Oriel', category: 'absent-scheduled', ready: true }),
    ])
    assert.deepEqual(missingStep, [])
    assert.deepEqual(people['uid:uid-a'], { name: 'Jorren Ashvale', category: 'in', credit: 1, characterId: 'char-a', characterName: 'Jorren', className: 'Warrior', specialization: 'Protection', role: 'Tank' })
    assert.equal(people['uid:b'].credit, 0.25)
    assert.equal(people['uid:b'].lateStep, 'over-60')
    assert.equal('ready' in people['uid:b'], false)
    assert.equal(people['uid:c'].ready, true)
    assert.equal(people['uid:c'].credit, 1)
    assert.equal('lateStep' in people['uid:c'], false)
    assert.equal('ready' in people['uid:d'], false)
  })

  test('a Late row with no step is not saved and is named', () => {
    const { people, missingStep } = rowsToPeople([editorRow({ category: 'late' })])
    assert.deepEqual(people, {})
    assert.deepEqual(missingStep, ['Jorren Ashvale'])
  })

  test('a stored record reads back into the same rows', () => {
    const rows = [editorRow({ seen: 'left after Invented Boss' }), editorRow({ key: 'char:char-z', name: 'Moss', category: 'bench-guild', ready: false, role: null, className: null, specialization: null })]
    const record = readAttendanceRecord('raid-1', { raidDate: '2026-12-09', raidName: 'Invented Night', people: rowsToPeople(rows).people, rev: 1 })
    assert.ok(record)
    assert.deepEqual(rowsFromRecord(record), rows)
  })

  test('a stored Late row keeps the credit it was saved with while it stays at that step', () => {
    // Saved when "15 to 60 minutes" earned 0.4 of a raid; it earns ½ now.
    const stored = { 'uid:b': { name: 'Garrick Vole', category: 'late', lateStep: '15-60', credit: 0.4, characterId: 'char-b', characterName: 'Garrick', className: 'Rogue', specialization: 'Combat', role: 'Melee' } }
    const raid = { raidDate: '2026-12-09', raidName: 'Invented Night' }
    const record = readAttendanceRecord('raid-1', { ...raid, people: stored, rev: 1 })
    assert.ok(record)
    const [row] = rowsFromRecord(record)
    assert.deepEqual(row.savedLate, { lateStep: '15-60', credit: 0.4 })
    assert.equal(editorRowCredit(row), 0.4)
    const { people } = rowsToPeople([row])
    assert.deepEqual(people, stored, 'an untouched row is saved exactly as it was')
    assert.equal(attendanceChange(record, { ...raid, people }), null, 'opening a correction changes nothing')
    assert.deepEqual(attendancePeopleProblems(people, record.people), [])
    assert.equal(editorRowCredit({ ...row, lateStep: 'over-60' }), 0.25, 'a new step earns what it earns now')
    assert.equal(editorRowCredit({ ...row, category: 'in' }), 1)
    assert.deepEqual(attendancePeopleProblems(rowsToPeople([{ ...row, lateStep: 'over-60' }]).people, record.people), [])
  })

  test('the warnings before saving count Late rows with no step and unticked bench rows', () => {
    assert.deepEqual(editorWarnings([
      editorRow({ category: 'late' }), editorRow({ category: 'late', lateStep: '15-60' }),
      editorRow({ category: 'bench-guild' }), editorRow({ category: 'bench-self' }), editorRow({ category: 'bench-self', ready: true }),
    ]), { missingStep: 1, unconfirmedBench: 2 })
  })

  test('rows group Tank, Healer, Melee, Ranged, then anyone with no role, each by name', () => {
    const groups = groupByRole([
      editorRow({ key: '1', name: 'Zed', role: 'Ranged' }), editorRow({ key: '2', name: 'Amos', role: null }), editorRow({ key: '3', name: 'Yara', role: 'Tank' }),
      editorRow({ key: '4', name: 'Bryn', role: 'Ranged' }), editorRow({ key: '5', name: 'Cora', role: 'Healer' }),
    ])
    assert.deepEqual(groups.map((group) => [group.label, group.rows.map((row) => row.name)]), [
      ['Tanks', ['Yara']], ['Healers', ['Cora']], ['Ranged', ['Bryn', 'Zed']], ['No role', ['Amos']],
    ])
  })
})

describe('adding from the roster', () => {
  const roster = [
    { id: 'char-a', name: 'Aldric', className: 'Warrior', specialization: 'Protection', role: 'Tank' as const, linkedUid: 'uid-a' },
    { id: 'char-a2', name: 'Elowen', className: 'Druid', specialization: 'Restoration', role: 'Healer' as const, mainId: 'char-a' },
    { id: 'char-b', name: 'Briar', className: 'Paladin', specialization: 'Holy', role: 'Healer' as const },
    { id: 'char-b2', name: 'Thistle', className: 'Priest', specialization: 'Holy', role: 'Healer' as const, mainId: 'char-b' },
    { id: 'char-c', name: 'Cormac', className: 'Mage', specialization: 'Fire', role: 'Ranged' as const, linkedUid: 'uid-c' },
  ]
  const byId = new Map(roster.map((character) => [character.id, character]))

  test('a character counts toward its account, its main\'s account, else its main', () => {
    assert.equal(rosterPersonKey(roster[0], byId), 'uid:uid-a')
    assert.equal(rosterPersonKey(roster[1], byId), 'uid:uid-a')
    assert.equal(rosterPersonKey(roster[2], byId), 'char:char-b')
    assert.equal(rosterPersonKey(roster[3], byId), 'char:char-b')
  })

  test('offers only the characters whose person is not listed, by name', () => {
    const ids = (rows: { key: string; characterId: string }[]) => rosterChoices(roster, rows).map((character) => character.id)
    assert.deepEqual(ids([{ key: 'uid:uid-a', characterId: 'char-a' }]), ['char-b', 'char-c', 'char-b2'])
    assert.deepEqual(ids([{ key: 'char:char-b', characterId: 'char-b' }, { key: 'uid:uid-c', characterId: 'char-c' }]), ['char-a', 'char-a2'])
  })

  test('does not offer someone again who was recorded before their character was linked, or while it still was', () => {
    const ids = (rows: { key: string; characterId: string }[]) => rosterChoices(roster, rows).map((character) => character.id)
    assert.deepEqual(ids([{ key: 'char:char-a', characterId: 'char-a2' }]), ['char-b', 'char-c', 'char-b2'], 'linked since')
    assert.deepEqual(ids([{ key: 'uid:uid-gone', characterId: 'char-b2' }]), ['char-a', 'char-c', 'char-a2'], 'unlinked since')
  })

  test('names each choice by its full name, and an alt by its main\'s full name too, sorted by full name', () => {
    const named = [
      { id: 'char-m', name: 'Rowan', surname: 'Ashby', className: 'Hunter', specialization: 'Marksmanship', role: 'Ranged' as const },
      { id: 'char-n', name: 'Rowan', surname: 'Aldane', className: 'Rogue', specialization: 'Combat', role: 'Melee' as const },
      { id: 'char-n2', name: 'Pell', className: 'Mage', specialization: 'Frost', role: 'Ranged' as const, mainId: 'char-n' },
    ]
    assert.deepEqual(rosterChoices(named, []).map((character) => character.id), ['char-n2', 'char-n', 'char-m'])
    assert.equal(rosterChoiceLabel(named[0], named), 'Rowan Ashby (Hunter)')
    assert.equal(rosterChoiceLabel(named[2], named), 'Pell (Mage, alt of Rowan Aldane)')
    assert.equal(rosterChoiceLabel({ ...named[2], mainId: 'char-gone' }, named), 'Pell (Mage, alt of a main)')
  })

  test('adds them as In, under the account name when it is known, else the main\'s name, playing that character', () => {
    const alt = rowFromRoster(roster[1], roster, new Map([['uid-a', 'Aldric Stone']]))
    assert.deepEqual([alt.key, alt.name, alt.category, alt.characterId, alt.characterName, alt.role], ['uid:uid-a', 'Aldric Stone', 'in', 'char-a2', 'Elowen', 'Healer'])
    assert.equal(rowFromRoster(roster[1], roster, new Map()).name, 'Aldric', 'a Raid Leader cannot read account names: the main\'s name')
    assert.equal(rowFromRoster(roster[3], roster, new Map()).name, 'Briar')
    assert.equal(rowFromRoster(roster[2], roster, new Map()).name, 'Briar')
  })
})

describe('the words of the history', () => {
  const row = (name: string, overrides: Partial<AttendanceRow> = {}): AttendanceRow => ({
    name, category: 'in', credit: 1, characterId: `char-${name}`, characterName: name, className: 'Warrior', specialization: 'Arms', role: 'Melee', ...overrides,
  })

  test('the first record says how many people, in which categories', () => {
    const people = { 'uid:a': row('Jorren'), 'uid:b': row('Garrick'), 'uid:c': row('Mirelle', { category: 'bench-guild', ready: false, credit: 0 }) }
    assert.deepEqual(entryLines({ action: 'create', changed: ['raidDate', 'raidName', 'people'], before: {}, after: { people } }), ['3 people: In 2 · Bench (guild) 1'])
    assert.equal(entryTitle({ action: 'create', byName: 'Local Raider' }), 'Recorded by Local Raider')
  })

  test('a correction lists the raid name or date when they moved, then each person whose row changed', () => {
    const before = { 'uid:a': row('Jorren Ashvale') }
    const after = { 'uid:a': row('Jorren Ashvale', { category: 'late', lateStep: '15-60', credit: 0.5 }) }
    assert.deepEqual(entryLines({ action: 'edit', changed: ['raidName', 'people'], before: { raidName: 'Old Night', people: before }, after: { raidName: 'New Night', people: after } }), [
      'Raid name: Old Night → New Night',
      'Jorren Ashvale: In → Late ½',
    ])
    assert.equal(entryTitle({ action: 'edit', byName: '' }), 'Corrected by a leader')
  })

  test('the counts leave out empty categories', () => {
    assert.equal(countsText(attendanceCounts([])), '')
    assert.equal(countsText(attendanceCounts([{ category: 'absent-last-minute' }, { category: 'in' }])), 'In 1 · Absent, last-minute 1')
  })
})
