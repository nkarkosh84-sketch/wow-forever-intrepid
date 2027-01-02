// What the addon's rolls do to a raid's attendance list (docs/spec/exchange-v0.md section 16.2, RAID-005). Every name and id here is invented.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { describe, test } from 'node:test'
import { addRolls, fillFromRolls, rollLine, rollNotes, rollsOfRun, rowsWithSeen, someNames, type FillOptions } from '../../src/features/raid-history/attendanceFill.ts'
import { rowFromRoster, rowsToPeople, type EditorRow } from '../../src/features/raid-history/attendanceRows.ts'
import type { AttendanceRoll, RollPerson } from '../../src/features/raid-history/attendanceString.ts'
import { ATTENDANCE_SEEN_MAX, attendancePeopleProblems, type AttendanceRun } from '../../src/shared/raids/attendance.ts'
import type { Role } from '../../src/shared/game/classes.ts'

const T = 1_798_679_220
const MIN = 60
const say = (seconds: number) => `+${Math.round((seconds - T) / 60)}`

const character = (id: string, name: string, surname: string | undefined, linkedUid: string | null = `u-${id}`, mainId: string | null = null, className = 'Warrior', role: Role = 'Tank') =>
  ({ id, name, surname, className, specialization: 'Test', role, linkedUid, mainId })
const roster = [
  character('jorren', 'Jorren', 'Ashvale'),
  character('mirelle', 'Mirelle', 'Dunmore', 'u-mirelle', null, 'Priest', 'Healer'),
  character('tobin', 'Tobin', 'Ashvale'),
  character('zoe', 'Zoë', 'Ærinwald', null),
  character('bram', 'Bram', 'Tollet'),
  character('ness', 'Ness', 'Coyle'),
  character('pell', 'Pell', undefined),
  character('nessalt', 'Orla', 'Coyle', null, 'ness', 'Mage', 'Ranged'),
  character('twin1', 'Wren', 'Calloway'),
  character('twin2', 'Wren', 'Calloway'),
]
const options: FillOptions = { roster, displayNames: new Map([['u-jorren', 'Jorren the Test']]), neverLower: false }
const row = (id: string, change: Partial<EditorRow> = {}): EditorRow => ({ ...rowFromRoster(roster.find((entry) => entry.id === id)!, roster, options.displayNames), ...change })

const CHECKS: AttendanceRoll['checks'] = [
  { at: T, kind: 'start' }, { at: T + 30 * MIN, kind: 'boss', name: 'Test Warden', id: 901 }, { at: T + 60 * MIN, kind: 'boss', name: 'Shard Lord', id: 902 },
]
const roll = (people: RollPerson[], change: Partial<AttendanceRoll> = {}): AttendanceRoll => ({
  schema: 1, id: 'r-1', at: T + 7200, by: 'IntrepidManager/test', raid: { id: 'raid-1', date: '2026-12-30', name: 'Test Summit', size: 20 }, team: 'Green Team',
  start: T, how: 'fight', last: T + 60 * MIN, checks: CHECKS, people, ...change,
})
const seen = (name: string, there: number[], change: Partial<RollPerson> = {}): RollPerson => ({ name, list: 'team', first: T, last: T + 60 * MIN, there, ...change })
const missing = (name: string, change: Partial<RollPerson> = {}): RollPerson => ({ name, list: 'team', there: [], ...change })
const fill = (rows: EditorRow[], rolls: AttendanceRoll[], change: Partial<FillOptions> = {}, before: AttendanceRoll[] = []) => fillFromRolls(rows, before, rolls, { ...options, ...change })
const marks = (rows: readonly EditorRow[]) => Object.fromEntries(rows.map((one) => [one.characterId, one.category === 'late' ? `late ${one.lateStep}` : one.category]))
const words = (rows: EditorRow[], rolls: AttendanceRoll[], id: string, sizes: number[] = [20]) => rollNotes(rows, rolls, roster, say, sizes).words.get(rows.find((one) => one.characterId === id)!.key)

describe('one roll fills the list', () => {
  test('from the start is In, later is Late by its minutes, never seen is Absent, last-minute', () => {
    const late = (minutes: number, seconds = 0) => {
      const [filled] = fill([row('jorren')], [roll([seen('Jorren Ashvale', [2, 3], { first: T + minutes * MIN + seconds })])]).rows
      return filled.lateStep
    }
    assert.deepEqual([late(10, 1), late(14, 59), late(15), late(60, 59), late(61)], ['under-15', 'under-15', '15-60', '15-60', 'over-60'])
    const filled = fill([row('jorren', { category: 'late' }), row('mirelle'), row('tobin')], [roll([
      seen('Jorren Ashvale', [1, 2, 3], { first: T + 5 * MIN }), // (within the grace: they have the start's check)
      seen('Mirelle Dunmore', [2, 3], { first: T + 24 * MIN }),
      missing('Tobin Ashvale'),
    ])])
    assert.deepEqual(marks(filled.rows), { jorren: 'in', mirelle: 'late 15-60', tobin: 'absent-last-minute' })
    assert.equal(filled.changed, 3)
    assert.deepEqual(rowsToPeople(filled.rows).missingStep, [])
    assert.equal(rowsToPeople(filled.rows).people['uid:u-mirelle'].credit, 0.5)
  })

  test('never seen leaves a mark that says more: scheduled, a bench, not counted', () => {
    const rows = [row('jorren', { category: 'absent-scheduled' }), row('mirelle', { category: 'bench-self', ready: true }), row('tobin', { category: 'not-counted' })]
    const filled = fill(rows, [roll([missing('Jorren Ashvale'), missing('Mirelle Dunmore'), missing('Tobin Ashvale')])])
    assert.deepEqual(filled, { rows, changed: 0 })
  })

  test('nobody is late who was not expected: the bench and a guest who come later are In; the bench keeps its mark and is never ticked', () => {
    const rows = [row('bram', { category: 'bench-guild' }), row('ness', { category: 'bench-guild' }), row('tobin', { category: 'absent-scheduled' })]
    const rolls = [roll([
      seen('Bram Tollet', [3], { list: 'bench', first: T + 31 * MIN }), missing('Ness Coyle', { list: 'bench', asked: T - 15 * MIN }),
      seen('Tobin Ashvale', [2, 3], { list: undefined, first: T + 20 * MIN }), seen('Jorren Ashvale', [2, 3], { list: undefined, first: T + 20 * MIN }),
    ])]
    const filled = fill(rows, rolls)
    assert.deepEqual(marks(filled.rows), { bram: 'in', ness: 'bench-guild', tobin: 'in', jorren: 'in' })
    assert.equal(filled.rows[1].ready, false)
    assert.equal(filled.rows[3].name, 'Jorren the Test')
    assert.deepEqual(words(filled.rows, rolls, 'bram'), { text: 'joined +31', tone: 'good' })
    assert.deepEqual(words(filled.rows, rolls, 'ness'), { text: 'bench, asked +-15', tone: 'muted' })
  })

  test('an empty list is filled with everybody the roll can place', () => {
    const filled = fill([], [roll([seen('Jorren Ashvale', [1, 2, 3]), missing('Mirelle Dunmore'), missing('Bram Tollet', { list: 'bench' }), seen('Edda Pyre', [1], { list: undefined }), missing('Tobin Ashvale', { list: undefined })])])
    assert.deepEqual(marks(filled.rows), { jorren: 'in', mirelle: 'absent-last-minute', bram: 'bench-guild' })
  })

  test('leaving early and a missed boss are said and change nothing', () => {
    const rows = [row('jorren'), row('mirelle'), row('tobin'), row('bram')]
    const rolls = [roll([
      seen('Jorren Ashvale', [1, 2], { last: T + 40 * MIN }), seen('Mirelle Dunmore', [1, 3]), seen('Tobin Ashvale', [1], { last: T + 3 * MIN }), seen('Bram Tollet', [2], { first: T + 20 * MIN, last: T + 31 * MIN }),
    ])]
    const filled = fill(rows, rolls)
    assert.deepEqual(marks(filled.rows), { jorren: 'in', mirelle: 'in', tobin: 'in', bram: 'late 15-60' })
    assert.equal(filled.changed, 1)
    assert.deepEqual(['jorren', 'mirelle', 'tobin', 'bram'].map((id) => words(filled.rows, rolls, id)?.text), ['left after Test Warden', 'missed Test Warden', 'left after the start', '20 min late, left after Test Warden'])
    assert.equal(words(filled.rows, rolls, 'jorren')?.tone, 'warn')
  })

  test('the shared fixture, from a list as the snapshot suggests it', () => {
    const model = JSON.parse(readFileSync(new URL('../../docs/spec/fixtures/attendance-small.model.json', import.meta.url), 'utf8')) as AttendanceRoll
    const rows = [row('jorren'), row('mirelle'), row('tobin'), row('zoe'), row('pell'), row('bram', { category: 'bench-guild' })]
    const filled = fill(rows, [model])
    assert.deepEqual(marks(filled.rows), { jorren: 'in', mirelle: 'in', tobin: 'in', zoe: 'late 15-60', pell: 'in', bram: 'in' })
    const notes = rollNotes(filled.rows, [model], roster, say, [20])
    assert.deepEqual([...notes.words.values()].map((one) => one.text), ['from the start', 'from the start', 'left after Test Warden', '24 min late', 'joined +31'])
    assert.deepEqual(notes.unplaced, { noSurname: ['Pell'], notOnRoster: ['Edda Pyre'], twoOfThem: [] })
    assert.deepEqual([notes.neverSeen, notes.notInRolls], [[], []])
    assert.equal(rollLine(model, say), '20-player Test Summit, Green Team: started +0, 3 of 5 there at the start, 2 bosses')
  })
})

describe('who a name is', () => {
  test('the full name only, as the spec compares names; a realm is dropped for a guest', () => {
    const rolls = [roll([seen('jorren  ASHVALE', [1, 2, 3]), seen('Mirelle', [1, 2, 3], { list: undefined }), seen('Ness Coyle-Test Realm', [1, 2, 3], { list: undefined }), seen('Zoë ærinwald', [1], { list: undefined })])]
    assert.deepEqual(marks(fill([], rolls).rows), { jorren: 'in', ness: 'in' })
    assert.deepEqual(rollNotes([], rolls, roster, say, [20]).unplaced.notOnRoster, ['Mirelle', 'Zoë ærinwald'])
  })

  test('two characters with one name match nobody and are named once', () => {
    const rolls = [roll([seen('Wren Calloway', [1, 2, 3])]), roll([missing('Wren Calloway')], { team: 'Pink Team' })]
    assert.deepEqual(fill([row('twin1')], rolls), { rows: [row('twin1')], changed: 0 })
    assert.deepEqual(rollNotes([row('twin1')], rolls, roster, say, [20]).unplaced.twoOfThem, ['Wren Calloway'])
  })

  test('an alt counts for its person, and the row names the character that was played', () => {
    const filled = fill([row('ness')], [roll([missing('Ness Coyle'), seen('Orla Coyle', [1, 2, 3], { list: undefined })])])
    assert.equal(filled.rows.length, 1)
    assert.deepEqual([filled.rows[0].key, filled.rows[0].category, filled.rows[0].characterName, filled.rows[0].className, filled.rows[0].role], ['uid:u-ness', 'in', 'Orla Coyle', 'Mage', 'Ranged'])
    // a main who changes to the alt halfway was there for all of it
    const both = [roll([seen('Ness Coyle', [1, 2], { last: T + 31 * MIN }), seen('Orla Coyle', [3], { list: undefined, first: T + 40 * MIN })])]
    assert.deepEqual(words([row('ness')], both, 'ness'), { text: 'from the start', tone: 'good', plain: 'in' })
    assert.equal(fill([row('ness')], both).changed, 0)
  })

  test('a row saved before its character was linked is found by the character, not added again', () => {
    const old = row('jorren', { key: 'char:jorren', category: 'absent-last-minute' })
    const filled = fill([old], [roll([seen('Jorren Ashvale', [1, 2, 3])])])
    assert.deepEqual(filled.rows, [{ ...old, category: 'in' }])
    assert.equal(words(filled.rows, [roll([seen('Jorren Ashvale', [1, 2, 3])])], 'jorren')?.text, 'from the start')
  })
})

describe('the 40 and the 20 of one night', () => {
  const forty = (people: RollPerson[], change: Partial<AttendanceRoll> = {}) => roll(people, { raid: { id: 'raid-1', date: '2026-12-30', name: 'Hollow Test Barrow', size: 40 }, team: 'Brown Team', ...change })
  const twenty = (people: RollPerson[], change: Partial<AttendanceRoll> = {}) => roll(people, { start: T + 9000, ...change })

  test('somebody in both has the better result, whichever is pasted first, and the words tell both', () => {
    const inForty = forty([seen('Jorren Ashvale', [1, 2, 3]), seen('Mirelle Dunmore', [2, 3], { first: T + 24 * MIN })])
    const inTwenty = twenty([missing('Jorren Ashvale'), seen('Mirelle Dunmore', [3], { first: T + 9000 + 70 * MIN, last: T + 9000 + 80 * MIN })])
    const rows = [row('jorren'), row('mirelle')]
    for (const [first, second] of [[inForty, inTwenty], [inTwenty, inForty]]) {
      const one = fill(rows, [first])
      const two = fill(one.rows, [first, second], {}, [first])
      assert.deepEqual(marks(two.rows), { jorren: 'in', mirelle: 'late 15-60' })
    }
    assert.deepEqual(words(rows, [inForty, inTwenty], 'jorren', [40, 20]), { text: '40: from the start · 20: not here', tone: 'warn' })
    assert.equal(words(rows, [inTwenty], 'jorren', [40, 20])?.text, '20: not here')
  })

  test("missing from one raid's team and on the other's bench is Absent, whichever is pasted first", () => {
    const team = forty([missing('Jorren Ashvale')])
    const bench = twenty([missing('Jorren Ashvale', { list: 'bench' })])
    for (const [first, second] of [[team, bench], [bench, team]]) assert.equal(marks(fill(fill([row('jorren')], [first]).rows, [first, second], {}, [first]).rows).jorren, 'absent-last-minute')
    assert.equal(marks(fill([row('jorren')], [bench, team]).rows).jorren, 'absent-last-minute')
  })

  test('nobody is called missing before there is a roll of each size', () => {
    const rows = [row('jorren'), row('mirelle'), row('tobin')]
    const inTwenty = twenty([missing('Jorren Ashvale'), seen('Mirelle Dunmore', [1, 2, 3])])
    const half = rollNotes(rows, [inTwenty], roster, say, [40, 20])
    assert.deepEqual([half.neverSeen, half.notInRolls], [[], []])
    const both = rollNotes(rows, [forty([seen('Mirelle Dunmore', [1, 2, 3])]), inTwenty], roster, say, [40, 20])
    assert.deepEqual([both.neverSeen, both.notInRolls], [['Jorren the Test'], ['Tobin Ashvale']])
  })

  test('what a leader set by hand stays when the other raid says nothing new about that player', () => {
    const inForty = forty([seen('Jorren Ashvale', [1, 2, 3]), missing('Mirelle Dunmore')])
    const one = fill([row('jorren'), row('mirelle')], [inForty])
    const byHand = one.rows.map((entry) => entry.characterId === 'mirelle' ? { ...entry, category: 'absent-scheduled' as const } : { ...entry, category: 'not-counted' as const })
    const two = fill(byHand, [inForty, twenty([seen('Jorren Ashvale', [1, 2, 3]), missing('Mirelle Dunmore'), seen('Tobin Ashvale', [1, 2, 3])])], {}, [inForty])
    assert.deepEqual(marks(two.rows), { jorren: 'not-counted', mirelle: 'absent-scheduled', tobin: 'in' })
    assert.equal(two.changed, 1)
  })

  test('a correction is never made worse by the other raid, and may be made better', () => {
    const saved = [row('jorren'), row('mirelle', { category: 'late', lateStep: 'over-60' }), row('tobin', { category: 'absent-last-minute' }), row('bram', { category: 'bench-guild', ready: true })]
    const rolls = [twenty([missing('Jorren Ashvale'), seen('Mirelle Dunmore', [1, 2, 3]), seen('Tobin Ashvale', [2, 3], { first: T + 9000 + 12 * MIN }), seen('Bram Tollet', [2, 3], { first: T + 9000 + 12 * MIN })])]
    assert.deepEqual(marks(fill(saved, rolls, { neverLower: true }).rows), { jorren: 'in', mirelle: 'in', tobin: 'late under-15', bram: 'bench-guild' })
    assert.deepEqual(rollNotes(saved, rolls, roster, say, [20]).neverSeen, ['Jorren the Test'])
    // with one size only, the roll is about the same raid as the record
    assert.equal(marks(fill(saved, rolls).rows).jorren, 'absent-last-minute')
  })

  test("a team's raid has one roll, its newest copy; the others are told apart by size and team", () => {
    const of = (one: AttendanceRoll) => ({ roll: one })
    const early = of(forty([], { id: 'r-early', at: T + 100 }))
    const late = of(forty([], { id: 'r-late', at: T + 900 }))
    const other = of(twenty([], { id: 'r-20' }))
    assert.deepEqual(addRolls([late], [other, early]).map((one) => one.roll.id), ['r-late', 'r-20'])
    assert.deepEqual(addRolls([early, other], [late]).map((one) => one.roll.id), ['r-late', 'r-20'])
    const elsewhere = of(roll([], { raid: { id: 'raid-2', date: '2026-12-29' } }))
    const runs: AttendanceRun[] = [{ size: 40, teamKey: 'brown', teamName: 'Brown Team' }, { size: 20, teamKey: 'green', teamName: 'Green Team' }]
    assert.deepEqual(rollsOfRun('raid-1', runs[0], runs, [late, other, elsewhere]), { mine: [late], others: [other, elsewhere] })
    assert.deepEqual(rollsOfRun('raid-1', runs[1], runs, [late, other, elsewhere]), { mine: [other], others: [late, elsewhere] })
    assert.deepEqual(rollsOfRun('raid-1', null, [null], [late, other, elsewhere]), { mine: [late, other], others: [elsewhere] }, "a whole night's record takes them all")
  })
})

describe('what is left for the leader', () => {
  test('In or Late and never seen, or not in the roll at all', () => {
    const rows = [row('jorren'), row('mirelle', { category: 'late', lateStep: 'under-15' }), row('tobin'), row('ness', { category: 'absent-scheduled' }), row('pell')]
    const notes = rollNotes(rows, [roll([missing('Jorren Ashvale', { list: 'bench' }), missing('Mirelle Dunmore')])], roster, say, [20])
    assert.deepEqual(notes.neverSeen, ['Jorren the Test', 'Mirelle Dunmore'])
    assert.deepEqual(notes.notInRolls, ['Tobin Ashvale'])
    assert.deepEqual(rollNotes(rows, [], roster, say, [20]), { words: new Map(), unplaced: { noSurname: [], notOnRoster: [], twoOfThem: [] }, neverSeen: [], notInRolls: [] })
  })

  test('a save keeps what the roll saw when the mark alone does not say it', () => {
    const rows = [row('jorren'), row('mirelle', { seen: 'left after Test Warden' }), row('tobin', { seen: 'an older note' }), row('bram')]
    const rolls = [roll([seen('Jorren Ashvale', [1, 2], { last: T + 30 * MIN }), seen('Mirelle Dunmore', [1, 2, 3]), seen('Bram Tollet', [2, 3], { first: T + 24 * MIN })])]
    const notes = rollNotes(rows, rolls, roster, say, [20]).words
    const kept = rowsWithSeen(rows, notes)
    assert.deepEqual(kept.map((one) => one.seen), [notes.get('uid:u-jorren')!.text, null, 'an older note', notes.get('uid:u-bram')!.text])
    assert.match(kept[0].seen!, /left/)
    const { people } = rowsToPeople(kept)
    assert.deepEqual(attendancePeopleProblems(people), [])
    assert.deepEqual(['uid:u-jorren', 'uid:u-mirelle'].map((key) => 'seen' in people[key]), [true, false])
    assert.deepEqual(rowsWithSeen(rows, new Map()), rows, 'with no roll nothing changes')
    const [long] = rowsWithSeen([row('jorren')], new Map([['uid:u-jorren', { text: 'left after '.repeat(40), tone: 'warn' }]]))
    assert.ok(long.seen!.length <= ATTENDANCE_SEEN_MAX)
  })

  test('a mark that says it all keeps no note, and a leader who decided otherwise than the roll leaves one', () => {
    const people = [seen('Jorren Ashvale', [1, 2, 3]), missing('Mirelle Dunmore'), missing('Bram Tollet', { list: 'bench' }), missing('Ness Coyle', { list: 'bench', asked: T - 600 })]
    const notesOf = (rows: EditorRow[], rolls: AttendanceRoll[], sizes = [20]) => rowsWithSeen(rows, rollNotes(rows, rolls, roster, say, sizes).words).map((one) => one.seen)
    const marked = (...marks: EditorRow['category'][]) => [row('jorren', { category: marks[0] }), row('mirelle', { category: marks[1] }), row('bram', { category: marks[2] }), row('ness', { category: marks[3] })]
    const agreed = marked('in', 'absent-last-minute', 'bench-guild', 'bench-guild')
    assert.deepEqual(notesOf(agreed, [roll(people)]), [null, null, null, 'bench, asked +-10'])
    assert.deepEqual(notesOf(marked('late', 'in', 'in', 'in'), [roll(people)]), ['from the start', 'not here', 'bench', 'bench, asked +-10'])
    // The words name the raid when there is more than one, and say no more for it.
    assert.deepEqual(notesOf(agreed, [roll(people)], [40, 20]), [null, null, null, '20: bench, asked +-10'])
    const pink = roll([missing('Bram Tollet', { list: 'bench' }), seen('Mirelle Dunmore', [1, 2, 3], { list: undefined })], { id: 'r-2', team: 'Pink Team' })
    const both = rollNotes(agreed, [roll(people), pink], roster, say, [20]).words
    assert.equal(both.get('uid:u-bram')!.text, 'Green Team: bench · Pink Team: bench')
    assert.deepEqual(notesOf(marked('in', 'in', 'bench-guild', 'bench-guild'), [roll(people), pink]), [null, 'Green Team: not here · Pink Team: from the start', null, 'Green Team: bench, asked +-10'])
  })

  test('long lists of names are cut', () => {
    assert.equal(someNames(['A', 'B']), 'A, B')
    assert.equal(someNames(['A', 'B', 'C', 'D'], 2), 'A, B and 2 more')
  })
})
