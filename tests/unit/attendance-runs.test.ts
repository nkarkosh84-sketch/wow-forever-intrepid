// Which raids one scheduled raid has (features/raid-history/attendanceRuns.ts, RAID-005): the 40 and each team's 20 or 10. Every name and id is invented.
import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { clashingRun, raidRuns, raidSizes, recordedMark, recordsByRaid, runOfRoll } from '../../src/features/raid-history/attendanceRuns.ts'
import type { AttendanceRoll } from '../../src/features/raid-history/attendanceString.ts'
import { runLabel, type AttendanceRecord, type AttendanceRun } from '../../src/shared/raids/attendance.ts'

type Size = AttendanceRun['size']
const team = (key: string, people = 1) => ({ key, name: `${key[0].toUpperCase()}${key.slice(1)} Team`, characterIds: Array.from({ length: people }, (_, index) => `${key}-${index}`) })
const lineup = (size: Size, ...teams: ReturnType<typeof team>[]) => ({ size, teams })
const run = (size: Size, key: string | null = null): AttendanceRun => ({ size, teamKey: key, teamName: key && team(key).name })
const raid = (...sizes: Size[]) => ({ id: 'raid-1', size: sizes[0], zones: sizes.map((size) => ({ size })) })
const labels = (runs: (AttendanceRun | null)[]) => runs.map((one) => one && runLabel(one))

describe('the raids of a night', () => {
  test('the largest size first, whatever order the raid lists them in, each size once', () => {
    assert.deepEqual(raidSizes(raid(20, 40, 20)), [40, 20])
    assert.deepEqual(raidSizes({ size: 10 }), [10], 'a raid saved before it could have several')
    assert.deepEqual(raidSizes({ size: 10, zones: [] }), [10])
  })

  test('every team with somebody in its lineup is one, in the order of the lineup', () => {
    const lineups = [lineup(20, team('green'), team('pink')), lineup(40, team('brown', 40))]
    assert.deepEqual(labels(raidRuns(raid(20, 40), lineups, [])), ['40-player, Brown Team', '20-player, Green Team', '20-player, Pink Team'])
  })

  test('a team nobody is in is not, and a size with no team used is one raid with no team', () => {
    const lineups = [lineup(20, team('green'), team('pink', 0)), lineup(40, team('brown', 0))]
    assert.deepEqual(raidRuns(raid(20, 40), lineups, []), [run(40), run(20, 'green')])
    assert.deepEqual(raidRuns(raid(20), [], []), [run(20)])
  })

  test('a lineup of a size the raid no longer has is none', () => {
    assert.deepEqual(raidRuns(raid(20), [lineup(20, team('green')), lineup(10, team('blue'))], []), [run(20, 'green')])
  })

  test('what is recorded stays: a team that is empty now, and a size the raid no longer has', () => {
    const lineups = [lineup(20, team('green'), team('pink', 0))]
    assert.deepEqual(raidRuns(raid(20), lineups, [{ run: run(20, 'pink') }, { run: run(40, 'brown') }]), [run(40, 'brown'), run(20, 'green'), run(20, 'pink')])
    const renamed = { ...run(20, 'green'), teamName: 'Older Name' }
    assert.deepEqual(raidRuns(raid(20), lineups, [{ run: renamed }]), [run(20, 'green')], 'one raid, under the name the team has now')
    const gone = { size: 20 as const, teamKey: 'custom-20-00000000000000000000000000000000', teamName: 'Gone Team' }
    assert.deepEqual(raidRuns(raid(20), lineups, [{ run: gone }]), [run(20, 'green'), gone])
  })

  test('a size recorded with no team stays one raid, also when teams were filled in later', () => {
    assert.deepEqual(raidRuns(raid(20, 40), [lineup(20, team('green')), lineup(40, team('brown'))], [{ run: run(20) }]), [run(40, 'brown'), run(20)])
  })

  test("a whole night's record is all there is", () => {
    assert.deepEqual(raidRuns(raid(20, 40), [lineup(20, team('green'))], [{ run: null }]), [null])
  })
})

describe('a size recorded both as one raid and by team', () => {
  test('clashes either way around, and with nothing else', () => {
    const of = (one: AttendanceRun | null, ...recorded: (AttendanceRun | null)[]) => clashingRun(one, recorded.map((other) => ({ run: other })))
    assert.deepEqual(of(run(20, 'green'), run(40, 'brown'), run(20)), run(20))
    assert.deepEqual(of(run(20), run(20, 'pink')), run(20, 'pink'))
    assert.equal(of(run(20, 'green'), run(20, 'green'), run(20, 'pink'), run(40)), null)
    assert.equal(of(run(20), run(20), run(40, 'brown')), null)
    assert.equal(of(null, run(20)), null)
    assert.equal(of(run(20), null), null)
  })
})

describe('the raid a roll of the addon is about', () => {
  const roll = (size: Size | undefined, teamName: string) => ({ raid: { id: 'raid-1', size }, team: teamName }) as AttendanceRoll
  const runs = [run(40, 'brown'), run(20, 'green'), run(20, 'pink')]

  test('by its size, and by the name of the team when that size has two', () => {
    assert.equal(runOfRoll(roll(20, 'Pink Team'), runs), runs[2])
    assert.equal(runOfRoll(roll(20, 'green team'), runs), runs[1])
    assert.equal(runOfRoll(roll(40, 'Renamed Since'), runs), runs[0], 'the only one of its size')
    assert.equal(runOfRoll(roll(20, 'Renamed Since'), runs), undefined)
    assert.equal(runOfRoll(roll(10, 'Green Team'), runs), undefined)
    assert.equal(runOfRoll(roll(undefined, 'Green Team'), runs), runs[1], 'an addon that did not say the size')
  })

  test("a raid with no team takes its size's, and a whole night's record takes any", () => {
    const alone = [run(40), run(20)]
    assert.equal(runOfRoll(roll(20, 'Green Team'), alone), alone[1])
    assert.equal(runOfRoll(roll(20, 'Green Team'), [null]), null)
  })
})

describe('the mark of a raid in the list', () => {
  const mark = (...runs: (AttendanceRun | null)[]) => recordedMark(raid(20, 40), runs.map((one) => ({ run: one })))

  test('says what is recorded, and is only called recorded when every size is', () => {
    assert.deepEqual(mark(), { tone: 'open', text: 'Not recorded' })
    assert.deepEqual(mark(null), { tone: 'recorded', text: 'Recorded' })
    assert.deepEqual(mark(run(20, 'pink'), run(20, 'green')), { tone: 'partly', text: 'Recorded: 20-player, Green Team; 20-player, Pink Team' })
    assert.deepEqual(mark(run(20, 'green'), run(40)), { tone: 'recorded', text: 'Recorded: 40-player; 20-player, Green Team' })
  })

  test('the records are found by their scheduled raid', () => {
    const record = (id: string, raidId: string) => ({ id, raidId }) as AttendanceRecord
    const found = recordsByRaid([record('a.40', 'a'), record('b', 'b'), record('a.20', 'a')])
    assert.deepEqual([found.get('a')?.map(({ id }) => id), found.get('b')?.map(({ id }) => id), found.get('c')], [['a.40', 'a.20'], ['b'], undefined])
  })
})
