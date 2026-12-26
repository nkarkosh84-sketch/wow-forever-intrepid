import type { PlayerRecord } from '../game/players.ts'
import { samePlayer } from '../game/teams.ts'
import type { RaidSignup } from '../../raidSignups.ts'
import type { StandingTeam } from '../../guildApi.ts'
import { isTeamEligible, type CharacterReadiness } from '../members/readiness.ts'
import { isTeamKey } from '../game/extraTeams.ts'

export type ScheduledTeam = { key: StandingTeam; name: string; color?: string; characterIds: string[]; overflowCharacterIds?: string[]; excludedCharacterIds?: string[] }
export type ScheduledLineup = { size: 10 | 20 | 40; teams: ScheduledTeam[]; bench: string[] }
export type RaidInvitation = { uid: string; mainId: string }
export type ScheduledRoster = { schemaVersion: 1; revision: number; invitations: RaidInvitation[]; lineups: ScheduledLineup[] }
type Readiness = Pick<CharacterReadiness, 'id' | 'ready' | 'checklist'>
type Absence = { userId: string; startDate: string; endDate: string }

const object = (value: unknown): value is Record<string, unknown> => !!value && typeof value === 'object' && !Array.isArray(value)
const identifier = (value: unknown): value is string => typeof value === 'string' && !!value && value.length <= 1500 && !value.includes('/')
const identifiers = (value: unknown): value is string[] => Array.isArray(value) && value.every(identifier) && new Set(value).size === value.length
const keysBySize = { 10: ['blue', 'yellow', 'red', 'white'], 20: ['green', 'pink'], 40: ['brown'] } as const
const isSize = (value: unknown): value is 10 | 20 | 40 => value === 10 || value === 20 || value === 40

export function readScheduledRoster(value: unknown): ScheduledRoster | null {
  if (!object(value) || value.schemaVersion !== 1 || !Number.isSafeInteger(value.revision) || typeof value.revision !== 'number' || value.revision < 1
    || !Array.isArray(value.invitations) || !Array.isArray(value.lineups) || value.lineups.length !== 3) return null
  const invitations: RaidInvitation[] = []
  for (const entry of value.invitations) {
    if (!object(entry) || !identifier(entry.uid) || !identifier(entry.mainId) || invitations.some((invited) => invited.uid === entry.uid)) return null
    invitations.push({ uid: entry.uid, mainId: entry.mainId })
  }
  const lineups: ScheduledLineup[] = []
  for (const entry of value.lineups) {
    if (!object(entry) || !isSize(entry.size) || !Array.isArray(entry.teams) || !identifiers(entry.bench) || lineups.some((lineup) => lineup.size === entry.size)) return null
    const bench = entry.bench
    const keys: readonly StandingTeam[] = keysBySize[entry.size]
    if (entry.teams.length < keys.length || entry.teams.length > 10) return null
    const teams: ScheduledTeam[] = []
    for (const team of entry.teams) {
      if (!object(team)) return null
      if (!isTeamKey(team.key, entry.size) || teams.some((existing) => existing.key === team.key)
        || typeof team.name !== 'string' || !team.name.trim() || !identifiers(team.characterIds)
        || (team.overflowCharacterIds !== undefined && !identifiers(team.overflowCharacterIds))
        || (team.excludedCharacterIds !== undefined && !identifiers(team.excludedCharacterIds))
        || (team.color !== undefined && (typeof team.color !== 'string' || !/^#[0-9a-fA-F]{6}$/.test(team.color)))) return null
      teams.push({ key: team.key, name: team.name, characterIds: team.characterIds, ...(team.overflowCharacterIds !== undefined ? { overflowCharacterIds: team.overflowCharacterIds } : {}), ...(team.excludedCharacterIds !== undefined ? { excludedCharacterIds: team.excludedCharacterIds } : {}), ...(typeof team.color === 'string' ? { color: team.color } : {}) })
    }
    if (keys.some((key) => !teams.some((team) => team.key === key))) return null
    const activeAndBench = [...teams.flatMap((team) => team.characterIds), ...bench]
    if (new Set(activeAndBench).size !== activeAndBench.length) return null
    const normalizedTeams = teams.map((team) => {
      const active = new Set(team.characterIds)
      const overflowCharacterIds = team.overflowCharacterIds?.filter((characterId) =>
        !active.has(characterId) && !bench.includes(characterId) && !teams.some((other) => other.characterIds.includes(characterId)))
      const excludedCharacterIds = team.excludedCharacterIds?.filter((characterId) => !active.has(characterId) && !bench.includes(characterId))
      return { ...team, ...(overflowCharacterIds ? { overflowCharacterIds: [...new Set(overflowCharacterIds)] } : {}), ...(excludedCharacterIds ? { excludedCharacterIds: [...new Set(excludedCharacterIds)] } : {}) }
    })
    lineups.push({ size: entry.size, teams: normalizedTeams, bench })
  }
  return { schemaVersion: 1, revision: value.revision, invitations, lineups }
}

export function characterAccount(characterId: string, roster: PlayerRecord[]) {
  const character = roster.find((entry) => entry.id === characterId)
  const main = character?.mainId ? roster.find((entry) => entry.id === character.mainId && !entry.mainId) : character
  if (!character || !main || main.mainId || !main.linkedUid || (character.linkedUid && character.linkedUid !== main.linkedUid)) return undefined
  return { uid: main.linkedUid, main }
}

export function scheduledCandidates(roster: PlayerRecord[], readiness: Readiness[], responses: RaidSignup[]) {
  const eligible = new Set(readiness.filter(isTeamEligible).map((entry) => entry.id))
  return roster.filter((character) => {
    const account = characterAccount(character.id, roster)
    if (!account || !eligible.has(character.id)) return false
    const signup = responses.find((entry) => entry.id === account.uid)
    return character.id === (signup?.characterId ?? account.main.id)
  }).sort((a, b) => a.name.localeCompare(b.name))
}

export function scheduledRosterGroups(lineup: ScheduledLineup, invitations: RaidInvitation[], roster: PlayerRecord[], responses: RaidSignup[]) {
  const placed = [...lineup.teams.flatMap((team) => [...team.characterIds, ...(team.overflowCharacterIds ?? [])]), ...lineup.bench]
  const extraTeamIds = new Map<string, string[]>()
  for (const invitation of invitations) {
    const selected = responses.find((response) => response.id === invitation.uid)?.characterId
    if (!selected || !characterAccount(selected, roster)?.uid || placed.includes(selected)) continue
    const selectedTeam = lineup.teams.find((team) => [...team.characterIds, ...(team.overflowCharacterIds ?? [])].includes(selected))
    if (selectedTeam) continue
    const main = roster.find((character) => !character.mainId && character.linkedUid === invitation.uid)
    if (!main) continue
    const mainTeam = lineup.teams.find((team) => [...team.characterIds, ...(team.overflowCharacterIds ?? [])].includes(main.id))
    if (!mainTeam) continue
    extraTeamIds.set(mainTeam.key, [...(extraTeamIds.get(mainTeam.key) ?? []), selected])
  }
  const unassigned = invitations.filter((invitation) => !placed.some((characterId) =>
    characterAccount(characterId, roster)?.uid === invitation.uid || characterId === invitation.mainId)
    && ![...extraTeamIds.values()].flat().some((characterId) =>
      characterAccount(characterId, roster)?.uid === invitation.uid))
    .map((invitation) => {
      const selected = responses.find((response) => response.id === invitation.uid)?.characterId
      const main = roster.find((character) => !character.mainId && character.linkedUid === invitation.uid)
      return selected && characterAccount(selected, roster)?.uid === invitation.uid ? selected : main?.id ?? invitation.mainId
    })
  const sorted = (ids: string[]) => [...ids].sort((a, b) =>
    (roster.find((character) => character.id === a)?.name ?? a).localeCompare(roster.find((character) => character.id === b)?.name ?? b))
  return [
    ...lineup.teams.map((team) => ({ ...team, characterIds: sorted([...team.characterIds, ...(team.overflowCharacterIds ?? []), ...(extraTeamIds.get(team.key) ?? [])]) })),
    { key: 'bench', name: 'Assigned bench', characterIds: sorted(lineup.bench) },
    { key: 'unassigned', name: 'Unassigned invitees', characterIds: sorted(unassigned) },
  ]
}

export function scheduledCharacterResponse(characterId: string, invitations: RaidInvitation[], roster: PlayerRecord[], responses: RaidSignup[]) {
  const uid = characterAccount(characterId, roster)?.uid ?? invitations.find((invitation) => invitation.mainId === characterId)?.uid
  return responses.find((response) => response.id === uid)
}

export function scheduledAvailableCharacters(lineup: ScheduledLineup, invitations: RaidInvitation[], roster: PlayerRecord[], responses: RaidSignup[]) {
  const placed = new Set([...lineup.teams.flatMap((team) => team.characterIds), ...lineup.bench])
  return invitations.flatMap((invitation) => {
    const selected = responses.find((response) => response.id === invitation.uid)?.characterId
    const main = roster.find((character) => !character.mainId && character.linkedUid === invitation.uid)
    const character = selected && characterAccount(selected, roster)?.uid === invitation.uid
      ? roster.find((character) => character.id === selected)
      : main ?? roster.find((character) => character.id === invitation.mainId)
    return character && !placed.has(character.id) ? [character] : []
  }).sort((a, b) => a.name.localeCompare(b.name))
}

export function scheduledResponseCounts(characterIds: string[], invitations: RaidInvitation[], roster: PlayerRecord[], responses: RaidSignup[]) {
  const counts = { accept: 0, tentative: 0, absent: 0, late: 0, bench: 0, unanswered: 0 }
  for (const characterId of characterIds) {
    const response = scheduledCharacterResponse(characterId, invitations, roster, responses)
    counts[response?.status ?? 'unanswered']++
  }
  return counts
}

export function scheduledResponseSummary(characterIds: string[], invitations: RaidInvitation[], roster: PlayerRecord[], responses: RaidSignup[]) {
  const counts = scheduledResponseCounts(characterIds, invitations, roster, responses)
  return [
    `${counts.accept} Accepted`, `${counts.tentative} Tentative`, `${counts.absent} Absent`,
    ...(counts.late ? [`${counts.late} Late`] : []),
    ...(counts.bench ? [`${counts.bench} Bench (voluntary)`] : []),
    `${counts.unanswered} Not Responded`,
  ].join(' / ')
}

export function placementWarnings(characterId: string, roster: PlayerRecord[], readiness: Readiness[], responses: RaidSignup[], absences: Absence[], date: string) {
  const warnings: string[] = []
  const character = roster.find((entry) => entry.id === characterId)
  if (!character) return ['Character no longer on roster']
  if (!readiness.some((entry) => entry.id === characterId && entry.ready)) warnings.push('Character has not completed all raid readiness checkpoints')
  const account = characterAccount(characterId, roster)
  if (!account) return [...warnings, 'No consistent member link; leader review needed']
  if (!readiness.some((entry) => entry.id === account.main.id && entry.ready)) warnings.push('Main not raid ready; review readiness')
  const response = responses.find((entry) => entry.id === account.uid)
  if (response && response.characterId !== characterId) {
    warnings.push(`Signed up as ${roster.find((entry) => entry.id === response.characterId)?.name ?? 'another character'}; leader must resolve`)
  }
  if (response?.status === 'absent' || absences.some((entry) => entry.userId === account.uid && entry.startDate <= date && date <= entry.endDate)) warnings.push('Absent or unavailable')
  return warnings
}

export function lineupWarnings(lineup: ScheduledLineup, roster: PlayerRecord[]) {
  return lineup.teams.flatMap((team) => {
    const warnings: string[] = []
    if (team.characterIds.length > lineup.size) warnings.push(`${team.name} is over capacity`)
    if (team.characterIds.some((first, index) => team.characterIds.slice(index + 1).some((second) => samePlayer(first, second, roster)))) warnings.push(`${team.name} has multiple characters belonging to one player`)
    return warnings
  })
}
