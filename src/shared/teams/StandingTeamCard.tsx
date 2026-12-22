import { useState, type DragEvent as ReactDragEvent, type FormEvent, type ReactNode } from 'react'
import { Check, Plus, X } from 'lucide-react'
import type { PlayerRecord as Player, StandingTeam } from '../../guildApi'
import type { StandingTeamOption } from '../game/teams'
import { conflictingTeamGroups, orderTeamMembers, standingTeamSize } from '../game/teams'
import { classAccent } from '../game/classes'
import { ClassAvatar } from '../ui/ClassAvatar'
import { TeamRoleComposition } from './TeamRoleComposition'

export function StandingTeamCard({ teams, team, members, roster, assignments, available, canEdit, coverage, responseSummary, dropActive, onDragStart, onDragOver, onDrop, onAssign, onMove, onRemove, subtitle, memberNote, memberStatus, extraDestinations = [], onExtraMove, onConfirm, canConfirm = true, confirmedCharacterIds, showConflicts = true, busy = false, occupiedCount = members.length, allowOverflow = false, overflowMembers = [] }: {
  teams: StandingTeamOption[]
  team: StandingTeamOption
  members: Player[]
  roster: Player[]
  assignments: Record<string, StandingTeam>
  available: Player[]
  canEdit: boolean
  coverage?: ReactNode
  responseSummary?: ReactNode
  subtitle?: string
  memberNote?: (player: Player) => ReactNode
  memberStatus?: (player: Player) => ReactNode
  extraDestinations?: { key: string; name: string }[]
  onExtraMove?: (playerId: string, destination: string) => void
  onConfirm?: (playerId: string) => void
  canConfirm?: boolean
  confirmedCharacterIds?: ReadonlySet<string>
  showConflicts?: boolean
  busy?: boolean
  occupiedCount?: number
  allowOverflow?: boolean
  overflowMembers?: Player[]
  dropActive: boolean
  onDragStart: (event: ReactDragEvent<HTMLDivElement>, playerId: string) => void
  onDragOver: (event: ReactDragEvent<HTMLElement>) => void
  onDrop: (event: ReactDragEvent<HTMLElement>) => void
  onAssign: (playerId: string, team: StandingTeam) => void
  onMove: (playerId: string, team: StandingTeam) => void
  onRemove: (playerId: string) => void
}) {
  const [selectedId, setSelectedId] = useState('')
  const size = standingTeamSize(team.key)
  const conflictGroups = conflictingTeamGroups(team.key, roster, assignments)
  const orderedMembers = orderTeamMembers([...members, ...overflowMembers.filter((player) => !members.some((member) => member.id === player.id))])
  function addMember(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (selectedId) onAssign(selectedId, team.key)
    setSelectedId('')
  }
  function dropCard(event: ReactDragEvent<HTMLElement>) {
    event.preventDefault()
    event.stopPropagation()
    onDrop(event)
  }
  return <article className={`team-card team-card-${team.key}${dropActive ? ' drop-active' : ''}`} style={team.color ? { borderTop: `3px solid ${team.color}` } : undefined} onDragEnter={onDragOver} onDragOver={onDragOver} onDrop={dropCard}>
    <header className="team-card-header"><div className="team-title"><span className={`team-color-mark mark-${team.key}`} style={team.color ? { backgroundColor: team.color } : undefined} /><div><h3>{team.name}</h3><p>{subtitle ?? `Independent ${size}-player team`}</p></div></div><span className="team-capacity"><strong>{occupiedCount}</strong> / {size}</span></header>
    <TeamRoleComposition members={members} responseSummary={responseSummary} />
    {coverage}{overflowMembers.length > 0 && <div className="team-overflow-list"><strong>{orderedMembers.length} Team Members</strong><span className="team-overflow-in-lineup"><strong>{members.length}</strong> In Lineup</span><span className="team-overflow-pending"><strong>{overflowMembers.length}</strong> Awaiting Decisions</span>{orderedMembers.length > size && <span className="team-overflow-warning"><strong>{orderedMembers.length - size}</strong> Over Raid Size</span>}</div>}    <div className="team-member-list">{showConflicts && conflictGroups.length > 0 && <aside className="teams-conflict-warning" role="note"><strong>Same-player assignments</strong><ul>{conflictGroups.map((group) => <li key={group.map((player) => player.id).sort().join(':')}>{group.map((player) => player.name).join(', ')} belong to the same player.</li>)}</ul></aside>}{orderedMembers.map((player, index) => <div className={`team-member-row ${classAccent(player.className)}${index > 0 && orderedMembers[index - 1].role !== player.role ? ' team-member-role-start' : ''}${memberStatus ? ` team-member-row-with-status${canEdit ? ' team-member-row-editable' : ''}` : ''}`} key={player.id} draggable={canEdit && !busy} onDragStart={(event) => onDragStart(event, player.id)}>
      <ClassAvatar player={player} /><span className="team-member-info"><strong>{player.name}</strong><small>{player.specialization || player.className} · {player.role}</small>{memberNote?.(player)}</span>
      {memberStatus && <span className="team-member-status">{memberStatus(player)}</span>}
      {canEdit ? <><select className="move-team-select" value={team.key} disabled={busy} onChange={(event) => { const destination = teams.find((option) => option.key === event.target.value); if (destination) onMove(player.id, destination.key); else if (extraDestinations.some((option) => option.key === event.target.value)) onExtraMove?.(player.id, event.target.value) }} aria-label={`Move ${player.name} to another ${size}-player team`}>{teams.map((option) => <option key={option.key} value={option.key}>{option.name}</option>)}{extraDestinations.map((option) => <option key={option.key} value={option.key}>{option.name}</option>)}</select>{onConfirm && <button className={`confirm-lineup-button${confirmedCharacterIds?.has(player.id) ? ' confirmed' : !canConfirm ? ' full' : ''}`} type="button" disabled={busy || confirmedCharacterIds?.has(player.id) || !canConfirm} onClick={() => onConfirm(player.id)} aria-label={confirmedCharacterIds?.has(player.id) ? `${player.name} confirmed for ${team.name}` : canConfirm ? `Confirm ${player.name} for ${team.name}` : `${team.name} is full; move ${player.name} to bench or unassigned`}><Check size={14} aria-hidden="true" /><span>{confirmedCharacterIds?.has(player.id) ? 'Confirmed' : canConfirm ? 'Confirm' : 'Full'}</span></button>}<button className="remove-member-button" disabled={busy} onClick={() => onRemove(player.id)} title={`Remove ${player.name} from ${team.name}`} aria-label={`Remove ${player.name} from ${team.name}`}><X size={15} /></button></> : <span />}
    </div>)}{!orderedMembers.length && <p className="team-empty">{occupiedCount ? 'Assigned characters no longer on roster' : 'No members assigned'}</p>}</div>
    {canEdit && <form className="team-add-form" onSubmit={addMember}><select value={selectedId} onChange={(event) => setSelectedId(event.target.value)} aria-label={`Choose a guild member to add to ${team.name}`} disabled={busy || !available.length || (!allowOverflow && occupiedCount >= size)}><option value="">{available.length ? 'Add from available roster' : 'No eligible unassigned characters'}</option>{available.map((player) => <option key={player.id} value={player.id}>{player.name} · {player.specialization || player.className}</option>)}</select><button className="add-team-member" type="submit" disabled={busy || !selectedId || (!allowOverflow && occupiedCount >= size)} aria-label={`Add member to ${team.name}`} title={`Add member to ${team.name}`}><Plus size={16} /></button></form>}
  </article>
}
