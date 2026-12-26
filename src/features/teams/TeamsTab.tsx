import { setTeamAssignment, type StandingTeam } from '../../guildApi'
import { namedTeams, standingAssignments, standingTeamOptions } from '../../shared/game/teams'
import { isTeamEligible } from '../../shared/members/readiness'
import type { TabContext } from '../../shared/tabs/types'
import { assignTeamMember, removeTeamMember } from './assignment'
import { TeamConflictModal } from './TeamConflictModal'
import { RaidTeamsView } from './RaidTeamsView'
import '../../shared/teams/Teams.css'

export function TeamsTab({ ctx }: { ctx: TabContext }) {
  const { roster, readiness } = ctx.data
  const assignments = standingAssignments(ctx.data, ctx.shell.raidView)
  const { setMutationError } = ctx.feedback
  const teams = standingTeamOptions(ctx.shell.raidView, ctx.data.settings.teamNames, ctx.data.settings.groupNames, ctx.data.extraTeams)
  const size = ctx.shell.raidView
  const persist = (playerId: string, team: StandingTeam | null) => setTeamAssignment(playerId, team, size)
  const eligibleIds = new Set(readiness.filter(isTeamEligible).map((entry) => entry.id))
  const readyIds = new Set(readiness.filter((entry) => entry.ready).map((entry) => entry.id))

  async function assignMember(playerId: string, team: StandingTeam) {
    if (!eligibleIds.has(playerId)) { setMutationError('Save Reached level 60 on this character’s readiness checklist before adding or moving it. Existing assignments can be removed.'); return }
    await assignTeamMember({
      playerId,
      team,
      roster,
      assignments,
      teams,
      persist,
      onConflict: (conflict) => ctx.openModal(({ close }) => <TeamConflictModal conflict={conflict} close={close} />),
      setMutationError,
    })
  }

  async function removeMemberFromTeams(playerId: string) {
    await removeTeamMember(playerId, persist, setMutationError)
  }

  if (ctx.data.readinessError) return <p role="alert">Could not load the available roster: {ctx.data.readinessError}</p>
  if (ctx.data.dataError) return <p role="alert">Could not load standing teams: {ctx.data.dataError}</p>
  if (!ctx.data.readinessLoaded || !ctx.data.raidPlanningLoaded) return <p role="status">Loading standing teams and raid readiness...</p>
  return <RaidTeamsView key={size} teams={namedTeams(ctx.data.settings.teamNames, ctx.data.extraTeams)} currentTeams={teams} groupNames={ctx.data.settings.groupNames} players={roster} eligibleIds={eligibleIds} readyIds={readyIds} assignments={assignments} view={size} canEdit={ctx.identity.canEditRaidData} onAssign={assignMember} onRemove={removeMemberFromTeams} />
}
