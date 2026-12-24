import type { SnapshotCharacter, SnapshotInvitationRow, SnapshotReportRoster } from './history.ts'

export const DEFAULT_PARTICIPATION_START = '2026-12-22'

export function participationDateRange(today: string, days: 30 | 60 | 90): { start: string; end: string } {
  const start = new Date(`${today}T00:00:00Z`)
  start.setUTCDate(start.getUTCDate() - days + 1)
  return { start: start.toISOString().slice(0, 10), end: today }
}

export type ParticipationSnapshot = {
  raidId: string
  rosters: readonly SnapshotReportRoster[]
  invitations: readonly SnapshotInvitationRow[]
}

export type ParticipationRow = {
  key: string
  mainId: string
  name: string
  raided: number
  benched: number
  notPlaced: number
}

export type ParticipationMetric = 'raided' | 'benched' | 'notPlaced'
export type ParticipationSortKey = 'name' | ParticipationMetric | 'daysSinceBenched'
export type ParticipationFilter = 'all' | 'with' | 'without'

export type ParticipationRaid = { raidId: string; name: string; date: string; rows: readonly ParticipationRow[] | null }
export type ParticipationRaidDetail = { raidId: string; name: string; date: string; statuses: string[] }

export function participationRaidDetails(raids: readonly ParticipationRaid[], memberKey: string): ParticipationRaidDetail[] {
  return raids.map((raid) => {
    const row = raid.rows?.find((candidate) => candidate.key === memberKey)
    const statuses = !raid.rows ? ['Unknown'] : !row ? ['No Captured Record'] : [
      ...(row.raided ? ['Raided'] : []),
      ...(row.benched ? ['Benched'] : []),
      ...(row.notPlaced ? ['Not Placed'] : []),
    ]
    return { raidId: raid.raidId, name: raid.name, date: raid.date, statuses }
  }).sort((left, right) => right.date.localeCompare(left.date) || left.name.localeCompare(right.name) || left.raidId.localeCompare(right.raidId))
}

export function daysSinceCapturedBench(details: readonly ParticipationRaidDetail[], today: string): number | null {
  const dateValue = (date: string) => {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) return NaN
    const time = Date.parse(`${date}T00:00:00Z`)
    return Number.isFinite(time) && new Date(time).toISOString().slice(0, 10) === date ? time : NaN
  }
  const todayValue = dateValue(today)
  const dates = details.filter((detail) => detail.statuses.includes('Benched')).map((detail) => dateValue(detail.date)).filter((date) => Number.isFinite(date) && date <= todayValue)
  return Number.isFinite(todayValue) && dates.length ? (todayValue - Math.max(...dates)) / 86_400_000 : null
}

export type ParticipationCharacter = {
  name: string | null
  surname?: string | null
  className?: string | null
  specialization?: string | null
  role?: string | null
}

export function participationCharacter(row: ParticipationRow, current?: ParticipationCharacter, captured?: ParticipationCharacter): ParticipationCharacter | undefined {
  return [current, captured].find((candidate) => candidate && [candidate.name, candidate.surname].filter(Boolean).join(' ') === row.name)
}

export function matchesParticipationCharacter(character: ParticipationCharacter | undefined, classFilter: string, roleFilter: string): boolean {
  const matches = (value: string | null | undefined, filter: string) => !filter || (filter === '__unknown' ? !value : value === filter)
  return matches(character?.className, classFilter) && matches(character?.role, roleFilter)
}

export function participationAppearances(snapshots: readonly ParticipationSnapshot[]): Map<string, SnapshotCharacter> {
  const characters = new Map<string, SnapshotCharacter>()
  for (const snapshot of snapshots) {
    for (const roster of snapshot.rosters) {
      for (const character of [...roster.team, ...roster.bench]) characters.set(character.id, character)
    }
    for (const invitation of snapshot.invitations) {
      if (invitation.invitationCharacter) characters.set(invitation.invitationCharacter.id, invitation.invitationCharacter)
      if (invitation.signupCharacter) characters.set(invitation.signupCharacter.id, invitation.signupCharacter)
    }
  }
  return characters
}

export function formatParticipation(count: number, total: number): string {
  return `${count}/${total} (${total ? `${Math.round(count / total * 100)}%` : 'N/A'})`
}

export function selectParticipationRows(rows: readonly ParticipationRow[], search: string, filters: Record<ParticipationMetric, ParticipationFilter>, sort: { key: ParticipationSortKey; direction: 'asc' | 'desc' }, benchDays: ReadonlyMap<string, number | null> = new Map()): ParticipationRow[] {
  const query = search.trim().toLocaleLowerCase()
  const metrics: ParticipationMetric[] = ['raided', 'benched', 'notPlaced']
  return rows.filter((row) => row.name.toLocaleLowerCase().includes(query) && metrics.every((metric) =>
    filters[metric] === 'all' || (filters[metric] === 'with' ? row[metric] > 0 : row[metric] === 0)))
    .sort((left, right) => {
      if (sort.key === 'daysSinceBenched') {
        const leftDays = benchDays.get(left.key) ?? null
        const rightDays = benchDays.get(right.key) ?? null
        if (leftDays === null && rightDays !== null) return 1
        if (rightDays === null && leftDays !== null) return -1
        const difference = (leftDays ?? 0) - (rightDays ?? 0)
        return (sort.direction === 'asc' ? difference : -difference) || left.name.localeCompare(right.name) || left.key.localeCompare(right.key)
      }
      const difference = sort.key === 'name' ? left.name.localeCompare(right.name) : left[sort.key] - right[sort.key]
      return (sort.direction === 'asc' ? difference : -difference) || left.name.localeCompare(right.name) || left.key.localeCompare(right.key)
    })
}

type CurrentCharacter = { id: string; name: string; surname?: string; mainId?: string; linkedUid?: string }

export function provisionalParticipation(snapshots: readonly ParticipationSnapshot[], currentRoster: readonly CurrentCharacter[] = []): ParticipationRow[] {
  const rows = new Map<string, ParticipationRow>()
  const seenRaids = new Set<string>()
  for (const snapshot of snapshots) {
    if (seenRaids.has(snapshot.raidId)) throw new Error('Duplicate raid snapshot in participation report.')
    seenRaids.add(snapshot.raidId)
    const characters = new Map<string, SnapshotCharacter>()
    for (const roster of snapshot.rosters) {
      if (roster.notWritten.team || roster.notWritten.bench) throw new Error('Snapshot roster is incomplete.')
      for (const character of [...roster.team, ...roster.bench]) characters.set(character.id, character)
    }
    for (const invitation of snapshot.invitations) {
      if (invitation.account.invited && !invitation.invitationCharacter) throw new Error('Snapshot invitation is incomplete.')
      if (invitation.invitationCharacter) characters.set(invitation.invitationCharacter.id, invitation.invitationCharacter)
      if (invitation.signupCharacter) characters.set(invitation.signupCharacter.id, invitation.signupCharacter)
    }
    const selectedMains = new Map(snapshot.invitations.flatMap(({ account }) =>
      account.invitationMainId && account.signup ? [[account.signup.characterId, account.invitationMainId] as const] : []))
    const invitedMains = new Set(snapshot.invitations.flatMap(({ account }) => account.invitationMainId ? [account.invitationMainId] : []))
    const accountsByMain = new Map(snapshot.invitations.flatMap(({ account }) => account.invitationMainId ? [[account.invitationMainId, account.uid] as const] : []))
    const identity = (character: SnapshotCharacter) => {
      if (character.mainId) return character.mainId
      if (character.mainId === null || invitedMains.has(character.id)) return character.id
      const selectedMain = selectedMains.get(character.id)
      if (selectedMain) return selectedMain
      throw new Error('Snapshot character identity cannot be resolved.')
    }
    const events = new Map<string, { mainId: string; active: boolean; bench: boolean; invited: boolean; name: string }>()
    const eventFor = (character: SnapshotCharacter) => {
      const mainId = identity(character)
      const accountUid = accountsByMain.get(mainId) ?? characters.get(mainId)?.accountUid
      const key = accountUid ? `account:${accountUid}` : `main:${mainId}`
      let event = events.get(key)
      if (!event) {
        const main = characters.get(mainId)
        const named = main ?? (mainId === character.id ? character : undefined)
        const name = [named?.name, named?.surname].filter(Boolean).join(' ') || 'Unknown Main'
        event = { mainId, active: false, bench: false, invited: false, name }
        events.set(key, event)
      }
      return event
    }
    for (const roster of snapshot.rosters) {
      for (const character of roster.team) eventFor(character).active = true
      for (const character of roster.bench) eventFor(character).bench = true
    }
    for (const invitation of snapshot.invitations) {
      if (invitation.account.invited && invitation.invitationCharacter) eventFor(invitation.invitationCharacter).invited = true
    }
    for (const [key, event] of events) {
      let row = rows.get(key)
      if (!row) {
        row = { key, mainId: event.mainId, name: event.name, raided: 0, benched: 0, notPlaced: 0 }
        rows.set(key, row)
      }
      if (row.name === 'Unknown Main' && event.name !== 'Unknown Main') row.name = event.name
      if (event.active) row.raided += 1
      if (event.bench) row.benched += 1
      if (event.invited && !event.active && !event.bench) row.notPlaced += 1
    }
  }
  for (const character of currentRoster) {
    if (character.mainId || !character.linkedUid) continue
    const key = `account:${character.linkedUid}`
    if (rows.has(key)) continue
    rows.set(key, { key, mainId: character.id, name: [character.name, character.surname].filter(Boolean).join(' '), raided: 0, benched: 0, notPlaced: 0 })
  }
  return [...rows.values()].sort((left, right) => left.name.localeCompare(right.name) || left.mainId.localeCompare(right.mainId))
}