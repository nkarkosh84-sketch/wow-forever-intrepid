import type { FixedRaidGroup, FixedTenManTeam, RaidGroup, StandingTeam, TenManTeam } from '../../guildApi'
import type { Role } from './classes'
import type { ExtraTeam } from './extraTeams'

export type RaidView = 10 | 20 | 40
export type TeamCharacter = { id: string; mainId?: string }

const teamRoleOrder: Record<Role, number> = { Tank: 0, Healer: 1, Ranged: 2, Melee: 3 }

export function orderTeamMembers<T extends { id: string; name: string; role: Role }>(members: readonly T[]): T[] {
  return [...members].sort((a, b) => teamRoleOrder[a.role] - teamRoleOrder[b.role]
    || a.name.localeCompare(b.name) || a.id.localeCompare(b.id))
}

// Only a valid direct link to a main identifies two character ids as the same player.
export function playerIdentity(characterId: string, roster: TeamCharacter[]) {
  const character = roster.find((entry) => entry.id === characterId)
  if (!character?.mainId || character.mainId === character.id) return characterId
  const main = roster.find((entry) => entry.id === character.mainId)
  return main && !main.mainId ? main.id : characterId
}

export function samePlayer(firstId: string, secondId: string, roster: TeamCharacter[]) {
  return playerIdentity(firstId, roster) === playerIdentity(secondId, roster)
}

export function conflictingAssignedCharacter<T extends TeamCharacter>(characterId: string, team: StandingTeam, roster: T[], assignments: Record<string, StandingTeam>) {
  return roster.find((character) => character.id !== characterId
    && assignments[character.id] === team
    && samePlayer(characterId, character.id, roster))
}

export function conflictingTeamGroups<T extends TeamCharacter>(team: StandingTeam, roster: T[], assignments: Record<string, StandingTeam>) {
  const groups = new Map<string, T[]>()
  for (const character of roster) {
    if (assignments[character.id] !== team) continue
    const identity = playerIdentity(character.id, roster)
    groups.set(identity, [...(groups.get(identity) ?? []), character])
  }
  return [...groups.values()].filter((group) => group.length > 1)
}

export const tenManTeams: { key: FixedTenManTeam; name: string }[] = [
  { key: 'blue', name: 'Blue' },
  { key: 'yellow', name: 'Yellow' },
  { key: 'red', name: 'Red' },
  { key: 'white', name: 'White' },
]

export type TeamOption = { key: TenManTeam; name: string; color?: string }
export type StandingTeamOption = { key: StandingTeam; name: string; color?: string }

// The four 10-player teams with the names a Guild Leader chose in Settings.
export const namedTeams = (names: Record<FixedTenManTeam, string>, extra: ExtraTeam[] = []): TeamOption[] => [
  ...tenManTeams.map((team) => ({ key: team.key, name: names[team.key] })),
  ...extra.filter((team): team is ExtraTeam & { key: `custom-10-${string}` } => team.size === 10 && team.key.startsWith('custom-10-')),
]

export type GroupDefinition = { key: FixedRaidGroup; size: 20 | 40 }

export const groups20: GroupDefinition[] = [
  { key: 'green', size: 20 },
  { key: 'pink', size: 20 },
]

export const group40: GroupDefinition = { key: 'brown', size: 40 }

export function standingTeamOptions(size: RaidView, teamNames: Record<FixedTenManTeam, string>, groupNames: Record<FixedRaidGroup, string>, extra: ExtraTeam[] = []): StandingTeamOption[] {
  return size === 10 ? namedTeams(teamNames, extra) : [
    ...(size === 20 ? groups20 : [group40]).map((team) => ({ key: team.key, name: groupNames[team.key] })),
    ...extra.filter((team) => team.size === size),
  ]
}

export function standingAssignments(data: {
  assignments: Record<string, TenManTeam>
  assignments20: Record<string, RaidGroup>
  assignments40: Record<string, RaidGroup>
}, size: RaidView): Record<string, StandingTeam> {
  return size === 10 ? data.assignments : size === 20 ? data.assignments20 : data.assignments40
}

export const standingTeamSize = (team: StandingTeam): RaidView => team === 'brown' || team.startsWith('custom-40-') ? 40 : team === 'green' || team === 'pink' || team.startsWith('custom-20-') ? 20 : 10
