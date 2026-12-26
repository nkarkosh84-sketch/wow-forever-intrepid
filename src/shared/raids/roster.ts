import type { GuildSettings, PlayerRecord, TenManTeam } from '../../guildApi'
import type { RaidSignup } from '../../raidSignups'
import { namedTeams } from '../game/teams.ts'
import type { ExtraTeam } from '../game/extraTeams.ts'

export function signupCharacters(roster: PlayerRecord[], uid: string): PlayerRecord[] {
  const main = uid ? roster.find((player) => player.linkedUid === uid && !player.mainId) : undefined
  return main ? [main, ...roster.filter((player) => player.mainId === main.id && (!player.linkedUid || player.linkedUid === uid))] : []
}

export function canViewRaidTeam(signup?: RaidSignup): boolean {
  return signup !== undefined && ['accept', 'tentative', 'late'].includes(signup.status)
}

export function raidSignupTeam(signup: RaidSignup | undefined, roster: PlayerRecord[], assignments: Record<string, TenManTeam>, settings: GuildSettings, extraTeams: ExtraTeam[] = []) {
  if (!canViewRaidTeam(signup) || !signup) return undefined
  const team = namedTeams(settings.teamNames, extraTeams).find((entry) => entry.key === assignments[signup.characterId])
  if (!team) return undefined
  return {
    key: team.key,
    name: team.name,
    players: roster.filter((player) => assignments[player.id] === team.key).sort((a, b) => a.name.localeCompare(b.name)),
  }
}
