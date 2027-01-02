// The attendance prefill (features/raid-history/attendancePrefill.ts, RAID-005): what a night's starting snapshot suggests for each person in each of its
// raids, in the order the plan gives. Every name and id here is invented: this repository is public.
import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { prefillAttendance, unplacedCount, type PrefillAccount, type PrefillCharacter, type PrefillRun } from '../../src/features/raid-history/attendancePrefill.ts'
import { rowsToPeople } from '../../src/features/raid-history/attendanceRows.ts'
import { attendancePeopleProblems } from '../../src/shared/raids/attendance.ts'

type Placement = PrefillCharacter['placements'][number]
const team = (size: 10 | 20 | 40 = 10, key = 'blue'): Placement => ({ size, teamKey: key, teamName: key[0].toUpperCase() + key.slice(1), bench: false })
const bench = (size: 10 | 20 | 40 = 10): Placement => ({ size, teamKey: null, teamName: null, bench: true })
const character = (id: string, name: string, overrides: Partial<PrefillCharacter> = {}): PrefillCharacter => ({
  id, name, surname: null, className: 'Warrior', specialization: 'Protection', role: 'Tank', accountUid: null, mainId: null, placements: [], ...overrides,
})
const account = (uid: string, displayName: string | null, overrides: Partial<PrefillAccount> = {}): PrefillAccount => ({ uid, displayName, invited: false, invitationMainId: null, signup: null, ...overrides })
const invited = (uid: string, displayName: string, mainId: string, signup: PrefillAccount['signup'] = null) => account(uid, displayName, { invited: true, invitationMainId: mainId, signup })

const characters: PrefillCharacter[] = [
  character('char-a', 'Jorren', { accountUid: 'uid-a', placements: [team()] }),
  character('char-b', 'Garrick', { accountUid: 'uid-b', placements: [team(10, 'red')] }),
  character('char-c', 'Mirelle', { accountUid: 'uid-c', role: 'Healer', placements: [bench()] }),
  character('char-d', 'Tamsin', { accountUid: 'uid-d', role: 'Ranged' }),
  character('char-e', 'Oriel', { accountUid: 'uid-e', role: 'Healer' }),
  character('char-f', 'Kestrel', { accountUid: 'uid-f', role: 'Melee' }),
  character('char-g', 'Perrin', { accountUid: 'uid-g', role: 'Ranged' }),
  character('char-h', 'Quilla', { accountUid: 'uid-h', role: 'Ranged' }),
  character('char-i', 'Moss', { role: 'Melee', placements: [team(20, 'green')] }),
  character('char-j', 'Thistle', { mainId: 'char-k', role: 'Healer', placements: [team(10, 'white')] }),
  character('char-l2', 'Elowen', { mainId: 'char-l', role: 'Healer', placements: [team(10, 'yellow')] }),
  character('char-l', 'Aldric', { accountUid: 'uid-l' }),
  character('char-m', 'Vesper', { accountUid: 'uid-m', role: 'Melee', placements: [team(40, 'brown')] }),
  character('char-o', 'Neven', { accountUid: 'uid-o', role: 'Ranged', placements: [team(20, 'pink')] }),
  character('char-p', 'Selene', { accountUid: 'uid-p', role: 'Support' }),
  // Not counted: an account neither invited nor signed up, and an unlinked character nobody placed. Neither is listed.
  character('char-x', 'Wren', { accountUid: 'uid-x', role: 'Melee' }),
  character('char-y', 'Hollis', { role: 'Ranged' }),
]
const accounts: PrefillAccount[] = [
  invited('uid-a', 'Jorren Ashvale', 'char-a', { characterId: 'char-a', status: 'accept' }),
  invited('uid-b', 'Garrick Vole', 'char-b', { characterId: 'char-b', status: 'late' }),
  invited('uid-c', 'Mirelle Dunmore', 'char-c'),
  account('uid-d', 'Tamsin Reed', { invited: true, invitationMainId: 'char-d', signup: { characterId: 'char-d', status: 'bench', benchKind: 'self' } }),
  invited('uid-e', 'Oriel Fane', 'char-e', { characterId: 'char-e', status: 'absent' }),
  invited('uid-f', 'Kestrel Bryce', 'char-f', { characterId: 'char-f', status: 'accept' }),
  invited('uid-g', 'Perrin Holt', 'char-g', { characterId: 'char-g', status: 'tentative' }),
  invited('uid-h', 'Quilla Marsh', 'char-h'),
  invited('uid-l', 'Aldric Stone', 'char-l', { characterId: 'char-l2', status: 'accept' }),
  invited('uid-m', 'Vesper Lark', 'char-m', { characterId: 'char-m', status: 'absent' }),
  account('uid-p', null, { signup: { characterId: 'char-p', status: 'late' } }),
  account('uid-x', 'Wren Ashby'),
  // Not invited, with dates marked unavailable: the server writes an Absent sign-up for them all the same.
  account('uid-y', 'Hollis Crane', { signup: { characterId: 'char-y', status: 'absent' } }),
]
const roster = [
  { id: 'char-k', name: 'Briar', className: 'Paladin', specialization: 'Holy', role: 'Healer' as const },
]
// The night's raids in the order the page lists them, the 40 first.
const RUNS: PrefillRun[] = ([[40, 'brown'], [20, 'green'], [20, 'pink'], [10, 'blue'], [10, 'yellow'], [10, 'red'], [10, 'white']] as const)
  .map(([size, teamKey], index) => ({ size, teamKey, first: index === 0 }))
const rowsOf = (run: PrefillRun) => prefillAttendance({ characters, accounts }, roster, run, new Map([['uid-o', 'Neven Ward']]))
const runOf = (teamKey: string) => RUNS.find((run) => run.teamKey === teamKey)!
const rows = rowsOf(runOf('brown'))
/** Everything the night's raids list, one after another: somebody on two teams is there twice, and so is a bench two teams share. */
const all = RUNS.flatMap(rowsOf)
const summary = (key: string, teamKey = 'brown') => {
  const row = rowsOf(runOf(teamKey)).find((entry) => entry.key === key)
  return row ? [row.category, row.characterId, row.name] : null
}
const one = (key: string) => all.find((row) => row.key === key)

describe('the prefill, in the order of the plan', () => {
  test("placed in this raid's team: In", () => {
    assert.deepEqual(summary('uid:uid-a', 'blue'), ['in', 'char-a', 'Jorren Ashvale'])
  })

  test('placed and signed up Late: Late, with no step until the leader picks one', () => {
    assert.deepEqual(summary('uid:uid-b', 'red'), ['late', 'char-b', 'Garrick Vole'])
    assert.equal(one('uid:uid-b')?.lateStep, null)
  })

  test('otherwise on the bench of its size: Bench (guild), not ticked ready, with every team that could have used them', () => {
    for (const team of ['blue', 'yellow', 'red', 'white']) assert.deepEqual(summary('uid:uid-c', team), ['bench-guild', 'char-c', 'Mirelle Dunmore'], team)
    for (const team of ['brown', 'green', 'pink']) assert.equal(summary('uid:uid-c', team), null, team)
    assert.equal(one('uid:uid-c')?.ready, false)
  })

  test('otherwise signed up Bench: Bench (self), not ticked ready', () => {
    assert.deepEqual(summary('uid:uid-d'), ['bench-self', 'char-d', 'Tamsin Reed'])
    assert.equal(one('uid:uid-d')?.ready, false)
  })

  test('otherwise signed up Absent: Absent, scheduled', () => {
    assert.deepEqual(summary('uid:uid-e'), ['absent-scheduled', 'char-e', 'Oriel Fane'])
  })

  test('not invited: not counted when they signed up, and not listed when they only marked dates unavailable', () => {
    assert.deepEqual(summary('uid:uid-p'), ['not-counted', 'char-p', 'Selene'])
    assert.equal(summary('uid:uid-y'), null)
  })

  test('otherwise signed up to come but not placed (accept or tentative): Bench (guild)', () => {
    assert.deepEqual(summary('uid:uid-f'), ['bench-guild', 'char-f', 'Kestrel Bryce'])
    assert.deepEqual(summary('uid:uid-g'), ['bench-guild', 'char-g', 'Perrin Holt'])
  })

  test('otherwise invited with no response: Absent, last-minute', () => {
    assert.deepEqual(summary('uid:uid-h'), ['absent-last-minute', 'char-h', 'Quilla Marsh'])
  })

  test('counts the rows suggested only for want of a place in the lineup, not those a leader benched', () => {
    // Kestrel and Perrin (signed up), Quilla (no response); Mirelle was put on the bench.
    assert.equal(unplacedCount(rows, characters), 3)
    const benched = rowsOf(runOf('blue')).filter((row) => row.category === 'bench-guild')
    assert.deepEqual([benched.length, unplacedCount(benched, characters)], [1, 0])
  })

  test('being placed wins over an Absent sign-up', () => {
    assert.deepEqual(summary('uid:uid-m'), ['in', 'char-m', 'Vesper Lark'])
  })

  test('nobody else is listed', () => {
    assert.deepEqual([...new Set(all.map((row) => row.key))].sort(), [
      'char:char-i', 'char:char-k', 'uid:uid-a', 'uid:uid-b', 'uid:uid-c', 'uid:uid-d', 'uid:uid-e', 'uid:uid-f', 'uid:uid-g', 'uid:uid-h', 'uid:uid-l', 'uid:uid-m', 'uid:uid-o', 'uid:uid-p',
    ])
  })
})

describe('each raid of the night has its own people', () => {
  const keys = (list: { key: string }[]) => list.map((row) => row.key).sort()

  test("the first raid lists its team and everybody with no place that night; the others only their team and their size's bench", () => {
    assert.deepEqual(keys(rows), ['uid:uid-d', 'uid:uid-e', 'uid:uid-f', 'uid:uid-g', 'uid:uid-h', 'uid:uid-m', 'uid:uid-p'])
    assert.deepEqual(keys(rowsOf(runOf('green'))), ['char:char-i'])
    assert.deepEqual(keys(rowsOf(runOf('blue'))), ['uid:uid-a', 'uid:uid-c'])
  })

  test('somebody only on the 40 is not in a 20, and somebody only on a 20 is not in the 40', () => {
    assert.equal(summary('uid:uid-m', 'green'), null)
    assert.equal(summary('uid:uid-o', 'brown'), null)
  })

  const night = [
    character('char-a', 'Jorren', { accountUid: 'uid-a', placements: [team(40, 'brown'), team(20, 'green')] }),
    character('char-b', 'Garrick', { accountUid: 'uid-b', placements: [team(40, 'brown'), bench(20)] }),
    character('char-c', 'Mirelle', { accountUid: 'uid-c', placements: [team(20, 'pink')] }),
    character('char-c2', 'Pell', { mainId: 'char-c', placements: [bench(20)] }),
    character('char-d', 'Tamsin', { accountUid: 'uid-d', placements: [team(20, 'green')] }),
    character('char-d2', 'Orla', { mainId: 'char-d', placements: [team(20, 'pink')] }),
  ]
  const people = [
    invited('uid-a', 'Jorren Ashvale', 'char-a', { characterId: 'char-a', status: 'accept' }), invited('uid-b', 'Garrick Vole', 'char-b'),
    invited('uid-c', 'Mirelle Dunmore', 'char-c'), invited('uid-d', 'Tamsin Reed', 'char-d'),
  ]
  const marks = (run: PrefillRun) => Object.fromEntries(prefillAttendance({ characters: night, accounts: people }, [], run).map((row) => [row.name, `${row.category} ${row.characterId}`]))

  test('somebody in the 40 and a 20 is in both', () => {
    assert.deepEqual(marks({ size: 40, teamKey: 'brown', first: true }), { 'Jorren Ashvale': 'in char-a', 'Garrick Vole': 'in char-b' })
    assert.equal(marks({ size: 20, teamKey: 'green', first: false })['Jorren Ashvale'], 'in char-a')
  })

  test("a bench is the other team's only for somebody not raiding with it: an alt on the bench does not bench its main's owner", () => {
    assert.deepEqual(marks({ size: 20, teamKey: 'green', first: false }), { 'Jorren Ashvale': 'in char-a', 'Garrick Vole': 'bench-guild char-b', 'Tamsin Reed': 'in char-d' })
    assert.deepEqual(marks({ size: 20, teamKey: 'pink', first: false }), { 'Garrick Vole': 'bench-guild char-b', 'Mirelle Dunmore': 'in char-c', 'Tamsin Reed': 'in char-d2' })
  })

  test('a raid with no team lists everybody placed in its size', () => {
    assert.deepEqual(Object.keys(marks({ size: 20, teamKey: null, first: true })).sort(), ['Garrick Vole', 'Jorren Ashvale', 'Mirelle Dunmore', 'Tamsin Reed'])
  })
})

describe('who a row is', () => {
  test('an unlinked character is its own person, by its name', () => {
    assert.deepEqual(summary('char:char-i', 'green'), ['in', 'char-i', 'Moss'])
  })

  test("an unlinked alt counts toward its main, under the main's name, playing the alt", () => {
    assert.deepEqual(summary('char:char-k', 'white'), ['in', 'char-j', 'Briar'])
  })

  test("an alt counts toward its main's account", () => {
    assert.deepEqual(summary('uid:uid-l', 'yellow'), ['in', 'char-l2', 'Aldric Stone'])
  })

  test("a placed character whose account is not in the snapshot takes a name the viewer can read, else the main's", () => {
    assert.deepEqual(summary('uid:uid-o', 'pink'), ['in', 'char-o', 'Neven Ward'])
    const without = prefillAttendance({ characters, accounts }, roster, runOf('pink'))
    assert.equal(without.find((row) => row.key === 'uid:uid-o')?.name, 'Neven')
  })

  test('an account with no display name is named after its character, and a role that is not one of the four is none', () => {
    assert.equal(one('uid:uid-p')?.name, 'Selene')
    assert.equal(one('uid:uid-p')?.role, null)
  })

  test('each row carries the character played: name, class, spec and role', () => {
    const row = one('uid:uid-c')
    assert.deepEqual([row?.characterName, row?.className, row?.specialization, row?.role], ['Mirelle', 'Warrior', 'Protection', 'Healer'])
  })
})

describe('the prefill and saving', () => {
  test('rows come by name', () => {
    assert.deepEqual(rows.map((row) => row.name), [...rows.map((row) => row.name)].sort((a, b) => a.localeCompare(b)))
  })

  test('a Late row cannot be saved until it has a step; then every row is one the validator accepts', () => {
    const night = [...new Map(all.map((row) => [row.key, row])).values()]
    assert.deepEqual(rowsToPeople(night).missingStep, ['Garrick Vole'])
    const stepped = night.map((row) => row.category === 'late' ? { ...row, lateStep: '15-60' as const } : row)
    const { people, missingStep } = rowsToPeople(stepped)
    assert.deepEqual(missingStep, [])
    assert.deepEqual(attendancePeopleProblems(people), [])
    assert.equal(people['uid:uid-b'].credit, 0.5)
    assert.equal(people['uid:uid-c'].credit, 0, 'an unticked bench earns nothing')
  })

  test('an empty snapshot suggests nobody', () => {
    assert.deepEqual(prefillAttendance({ characters: [], accounts: [] }, [], runOf('brown')), [])
  })
})
