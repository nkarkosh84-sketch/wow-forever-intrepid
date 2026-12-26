export type CustomTeamKey = `custom-${10 | 20 | 40}-${string}`
export type ExtraTeam = { key: CustomTeamKey; size: 10 | 20 | 40; name: string; color: string }

const fixed = { 10: ['blue', 'yellow', 'red', 'white'], 20: ['green', 'pink'], 40: ['brown'] } as const

export function isCustomTeamKey(value: unknown, size: 10 | 20 | 40): value is CustomTeamKey {
  return typeof value === 'string' && new RegExp(`^custom-${size}-[0-9a-f]{32}$`).test(value)
}

export function readExtraTeams(value: unknown): ExtraTeam[] {
  if (!Array.isArray(value)) throw new Error('Saved raid teams have no valid team list.')
  const counts = { 10: 4, 20: 2, 40: 1 }
  const keys = new Set<string>()
  const teams: ExtraTeam[] = []
  for (const entry of value) {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) throw new Error('A saved raid team is invalid.')
    const team = entry as Record<string, unknown>
    const size = team.size
    if ((size !== 10 && size !== 20 && size !== 40) || !isCustomTeamKey(team.key, size)
      || keys.has(team.key) || Object.keys(team).length !== 4
      || typeof team.name !== 'string' || !team.name.trim() || team.name.trim() !== team.name || team.name.length > 40
      || typeof team.color !== 'string' || !/^#[0-9a-fA-F]{6}$/.test(team.color) || ++counts[size] > 10) {
      throw new Error('A saved raid team has an invalid key, name, color, or size limit.')
    }
    keys.add(team.key)
    teams.push({ key: team.key, size, name: team.name, color: team.color })
  }
  return teams
}

export function isTeamKey(value: unknown, size: 10 | 20 | 40): value is StandingTeam {
  return typeof value === 'string' && ((fixed[size] as readonly string[]).includes(value) || isCustomTeamKey(value, size))
}

export function isRaidGroupKey(value: unknown, size: 20 | 40): value is RaidGroup {
  return isTeamKey(value, size)
}
import type { RaidGroup, StandingTeam } from '../../guildApi'
