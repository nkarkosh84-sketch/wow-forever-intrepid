// The raids of one scheduled raid (RAID-005): the 40, then each team's 20 or 10, every one recorded by itself. They come from the raid's lineups and from what
// is recorded already. Pure, so Node tests it.
import { dropsNameKey as nameKey } from '../../shared/game/dropsString.ts'
import { runLabel, type AttendanceRecord, type AttendanceRun } from '../../shared/raids/attendance.ts'
import type { AttendanceRoll } from './attendanceString.ts'

type Size = AttendanceRun['size']
type RaidLike = { id: string; size: Size; zones?: readonly { size: Size }[] }
type LineupLike = { size: Size; teams: readonly { key: string; name: string; characterIds: readonly string[] }[] }
type RecordLike = Pick<AttendanceRecord, 'run'>

/** The sizes a scheduled raid is raided in, the largest first. */
export const raidSizes = (raid: Omit<RaidLike, 'id'>): Size[] => [...new Set(raid.zones?.length ? raid.zones.map((zone) => zone.size) : [raid.size])].sort((left, right) => right - left)

/**
 * The raids to record, the larger size first, then the lineup's own order of teams: each team with somebody in its lineup, or the size alone when none has.
 * A recorded raid stays when its team is empty now or the raid no longer has that size, and a size recorded with no team stays one raid. A whole night's
 * record leaves nothing else to record: null is that record.
 */
export function raidRuns(raid: RaidLike, lineups: readonly LineupLike[], records: readonly RecordLike[]): (AttendanceRun | null)[] {
  if (records.some((record) => !record.run)) return [null]
  const recorded = records.flatMap((record) => record.run ?? [])
  const sizes = [...new Set([...raidSizes(raid), ...recorded.map((run) => run.size)])].sort((left, right) => right - left)
  return sizes.flatMap((size): AttendanceRun[] => {
    const known = recorded.filter((run) => run.size === size)
    if (known.some((run) => run.teamKey === null)) return known
    const planned = lineups.filter((lineup) => lineup.size === size).flatMap((lineup) => lineup.teams)
      .filter((team) => team.characterIds.length > 0 || known.some((run) => run.teamKey === team.key))
      .map((team): AttendanceRun => ({ size, teamKey: team.key, teamName: team.name }))
    const runs = [...planned, ...known.filter((run) => !planned.some((team) => team.teamKey === run.teamKey))]
    return runs.length ? runs : [{ size, teamKey: null, teamName: null }]
  })
}

/**
 * The recorded raid that counts the same people as `run`: a size recorded as one raid with no team, and a team of that size, are the same evening twice.
 * (Two leaders can get there at once, when one of them records without teams.) Null when there is none.
 */
export function clashingRun(run: AttendanceRun | null, records: readonly RecordLike[]): AttendanceRun | null {
  return records.flatMap((record) => record.run ?? []).find((other) => run !== null && other.size === run.size && (other.teamKey === null) !== (run.teamKey === null)) ?? null
}

/** Which of the raids a roll of the addon is about: the one of its size, and by the team's name when that size has several. Undefined when it is none of them. */
export function runOfRoll(roll: AttendanceRoll, runs: readonly (AttendanceRun | null)[]): AttendanceRun | null | undefined {
  if (runs.includes(null)) return null
  const sized = runs.flatMap((run) => run && (roll.raid.size === undefined || run.size === roll.raid.size) ? [run] : [])
  return sized.length === 1 ? sized[0] : sized.find((run) => run.teamName !== null && nameKey(run.teamName) === nameKey(roll.team))
}

export type RecordedMark = { tone: 'open' | 'partly' | 'recorded'; text: string }

/**
 * The mark of a scheduled raid in the list. The lineups are not read for a list, so it cannot know every team: where a team is recorded it says which, and it
 * is only called recorded when every size is.
 */
export function recordedMark(raid: RaidLike, records: readonly RecordLike[]): RecordedMark {
  if (!records.length) return { tone: 'open', text: 'Not recorded' }
  const runs = records.flatMap((record) => record.run ?? []).sort((left, right) => right.size - left.size || (left.teamName ?? '').localeCompare(right.teamName ?? ''))
  if (!runs.length) return { tone: 'recorded', text: 'Recorded' }
  const tone = raidSizes(raid).every((size) => runs.some((run) => run.size === size)) ? 'recorded' : 'partly'
  return { tone, text: `Recorded: ${runs.map(runLabel).join('; ')}` }
}

/** The records of each scheduled raid, by its id. */
export function recordsByRaid(records: readonly AttendanceRecord[]): Map<string, AttendanceRecord[]> {
  const byRaid = new Map<string, AttendanceRecord[]>()
  for (const record of records) byRaid.set(record.raidId, [...byRaid.get(record.raidId) ?? [], record])
  return byRaid
}
