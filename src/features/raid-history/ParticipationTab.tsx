import { Fragment, useEffect, useMemo, useState } from 'react'
import { ArrowDown, ArrowUp, ArrowUpDown, ChevronDown, ChevronRight } from 'lucide-react'
import type { TabContext } from '../../shared/tabs/types'
import { classAccentRow, classSpecializations, raidRoles } from '../../shared/game/classes'
import { easternDateOf } from '../../shared/game/phases'
import { raidCategory } from '../../shared/raids/raidCategory'
import { ClassAvatar } from '../../shared/ui/ClassAvatar'
import type { SnapshotCharacter, SnapshotReport } from './history'
import { DEFAULT_PARTICIPATION_START, daysSinceCapturedBench, formatParticipation, matchesParticipationCharacter, participationAppearances, participationCharacter, participationDateRange, participationRaidDetails, provisionalParticipation, selectParticipationRows, type ParticipationFilter, type ParticipationMetric, type ParticipationRaid, type ParticipationRow, type ParticipationSnapshot, type ParticipationSortKey } from './participation'
import { useRaidHistory } from './useRaidHistory'

export function ParticipationTab({ ctx }: { ctx: TabContext }) {
  const [startDate, setStartDate] = useState(DEFAULT_PARTICIPATION_START)
  const [endDate, setEndDate] = useState(() => easternDateOf(Date.now()))
  const [unplacedOnly, setUnplacedOnly] = useState(false)
  const [search, setSearch] = useState('')
  const [classFilter, setClassFilter] = useState('')
  const [roleFilter, setRoleFilter] = useState('')
  const [benchDaysFilter, setBenchDaysFilter] = useState('all')
  const [expandedKey, setExpandedKey] = useState<string | null>(null)
  const [filters, setFilters] = useState<Record<ParticipationMetric, ParticipationFilter>>({ raided: 'all', benched: 'all', notPlaced: 'all' })
  const [sort, setSort] = useState<{ key: ParticipationSortKey; direction: 'asc' | 'desc' }>({ key: 'name', direction: 'asc' })
  const validRange = Boolean(startDate && endDate && startDate <= endDate)
  const [now, setNow] = useState(Date.now)
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 60_000)
    return () => window.clearInterval(timer)
  }, [])
  const raids = useMemo(() => ctx.data.raids.filter((raid) => {
    const category = raidCategory(raid, now)
    return validRange && raid.date >= startDate && raid.date <= endDate && (category === 'complete' || category === 'in-progress')
  }), [ctx.data.raids, endDate, now, startDate, validRange])
  const { entries, errors, loading, loadReport, loadInvitations, refresh } = useRaidHistory(raids, ctx.data.raidPlanningLoaded)
  const [result, setResult] = useState<{ key: string; rows: ParticipationRow[]; raids: ParticipationRaid[]; appearances: Map<string, SnapshotCharacter>; unknown: number } | null>(null)
  const key = `${startDate}:${endDate}:${raids.map((raid) => raid.id).sort().join(',')}:${entries.map((entry) => `${entry.id}:${entry.progress.status}`).join(',')}`

  useEffect(() => {
    if (loading || !ctx.data.raidPlanningLoaded) return
    let cancelled = false
    const load = async () => {
      const byRaid = new Map<string, SnapshotReport[]>()
      for (const entry of entries) {
        if (entry.kind !== 'team' || entry.progress.status !== 'complete') continue
        const reports = byRaid.get(entry.raidId) ?? []
        reports.push(entry)
        byRaid.set(entry.raidId, reports)
      }
      const results = await Promise.all([...byRaid.entries()].map(async ([raidId, reports]): Promise<{ snapshot: ParticipationSnapshot; rows: ParticipationRow[] } | null> => {
        try {
          const [rosters, invitations] = await Promise.all([Promise.all(reports.map(loadReport)), loadInvitations(reports[0])])
          const snapshot = { raidId, rosters, invitations }
          return { snapshot, rows: provisionalParticipation([snapshot]) }
        } catch {
          return null
        }
      }))
      if (cancelled) return
      const complete = results.filter((entry): entry is { snapshot: ParticipationSnapshot; rows: ParticipationRow[] } => entry !== null)
      const snapshots = complete.map((entry) => entry.snapshot)
      const rowsByRaid = new Map(complete.map((entry) => [entry.snapshot.raidId, entry.rows]))
      setResult({ key, rows: provisionalParticipation(snapshots, ctx.data.roster), raids: raids.map((raid) => ({ raidId: raid.id, name: raid.name, date: raid.date, rows: rowsByRaid.get(raid.id) ?? null })), appearances: participationAppearances(snapshots), unknown: raids.length - complete.length })
    }
    void load()
    return () => { cancelled = true }
  }, [ctx.data.raidPlanningLoaded, ctx.data.roster, entries, key, loadInvitations, loadReport, loading, raids])

  if (ctx.data.dataError) return <p role="alert">Raid history could not be loaded: {ctx.data.dataError}. Reload to retry.</p>
  const current = result?.key === key ? result : null
  const completeCount = current ? raids.length - current.unknown : 0
  const rosterById = new Map(ctx.data.roster.map((character) => [character.id, character]))
  const characterFor = (row: ParticipationRow) => participationCharacter(row, rosterById.get(row.mainId), current?.appearances.get(row.mainId))
  const detailsByMember = new Map(current?.rows.map((row) => [row.key, participationRaidDetails(current.raids, row.key)]) ?? [])
  const benchDays = new Map([...detailsByMember].map(([memberKey, details]) => [memberKey, daysSinceCapturedBench(details, easternDateOf(now))]))
  const visibleRows = selectParticipationRows(current?.rows.filter((row) => (!unplacedOnly || row.raided === 0) && matchesParticipationCharacter(characterFor(row), classFilter, roleFilter) && (benchDaysFilter === 'all' || (benchDaysFilter === 'recorded' ? benchDays.get(row.key) !== null : benchDays.get(row.key) === null))) ?? [], search, filters, sort, benchDays)
  const sortBy = (nextKey: ParticipationSortKey) => setSort((previous) => ({ key: nextKey, direction: previous.key === nextKey && previous.direction === 'asc' ? 'desc' : 'asc' }))
  const headings: { key: ParticipationSortKey; label: string }[] = [{ key: 'name', label: 'Member' }, { key: 'raided', label: 'Raided' }, { key: 'benched', label: 'Benched' }, { key: 'notPlaced', label: 'Not Placed' }, { key: 'daysSinceBenched', label: 'Days Since Benched' }]
  return <div className="raid-participation">
    <p>Provisional attendance uses active placements in the raid's starting snapshot, not verified in-game attendance. Assigned bench is separate and does not imply attendance credit. A raid can count in both columns if a member is active and benched in different lineups. Not Placed counts invited members with neither a team nor bench placement.</p>
    <p>Percentages use all complete snapshots in the selected range. Missing snapshots are excluded; an uninvited raid is not an absence. Currently linked mains with no captured records show zero counts. Character colors, icons, class and role use the current roster or captured main when available.</p>
    <p>Days Since Benched is measured from the latest captured bench in the selected range to today in Eastern time. Unknown snapshots could hide a more recent bench.</p>
    <div className="raid-history-filters"><label className="raid-history-month">From <input type="date" value={startDate} onChange={(event) => setStartDate(event.target.value)} /></label><label className="raid-history-month">To <input type="date" value={endDate} onChange={(event) => setEndDate(event.target.value)} /></label><div className="segmented-control" role="group" aria-label="Date range presets">{([30, 60, 90] as const).map((days) => {
      const preset = participationDateRange(easternDateOf(now), days)
      const selected = startDate === preset.start && endDate === preset.end
      return <button key={days} className={`segment${selected ? ' selected' : ''}`} type="button" aria-pressed={selected} title="Includes today in Eastern time" onClick={() => { const range = participationDateRange(easternDateOf(Date.now()), days); setStartDate(range.start); setEndDate(range.end) }}>Last {days} Days</button>
    })}</div><button className="button button-secondary" type="button" onClick={refresh}>Refresh</button></div>
    {startDate < DEFAULT_PARTICIPATION_START && <p role="status">Earlier raids may have incomplete lineup decisions and should be interpreted with care.</p>}
    {errors.length > 0 && <p role="alert">Some snapshots could not be read. They are counted as unknown.</p>}
    {!validRange ? <p role="alert">Choose a valid date range.</p> : loading || !current ? <p role="status">Loading participation...</p> : <>
      <p>{completeCount} {completeCount === 1 ? 'Raid' : 'Raids'} With Complete Snapshots · {current.unknown} Unknown</p>
      <div className="segmented-control" role="group" aria-label="Filter participation"><button type="button" className={`segment${unplacedOnly ? '' : ' selected'}`} aria-pressed={!unplacedOnly} onClick={() => setUnplacedOnly(false)}>All</button><button type="button" className={`segment${unplacedOnly ? ' selected' : ''}`} aria-pressed={unplacedOnly} onClick={() => setUnplacedOnly(true)}>No Active Placements</button></div>
      <div className="raid-history-filters"><label className="raid-history-month">Class <select aria-label="Filter Class" value={classFilter} onChange={(event) => setClassFilter(event.target.value)}><option value="">All Classes</option>{Object.keys(classSpecializations).map((className) => <option key={className} value={className}>{className}</option>)}<option value="__unknown">Unknown</option></select></label><label className="raid-history-month">Role <select aria-label="Filter Role" value={roleFilter} onChange={(event) => setRoleFilter(event.target.value)}><option value="">All Roles</option>{raidRoles.map((role) => <option key={role} value={role}>{role}</option>)}<option value="__unknown">Unknown</option></select></label></div>
      {current.rows.length ? <div className="table-scroll"><table className="data-table participation-table"><thead><tr>{headings.map(({ key: headingKey, label }) => {
        const active = sort.key === headingKey
        const Icon = active ? (sort.direction === 'asc' ? ArrowUp : ArrowDown) : ArrowUpDown
        return <th key={headingKey} scope="col" aria-sort={active ? (sort.direction === 'asc' ? 'ascending' : 'descending') : undefined}><button type="button" className="participation-sort" onClick={() => sortBy(headingKey)} title={`Sort by ${label}`}>{label} <Icon size={13} aria-hidden="true" /></button></th>
      })}</tr><tr className="participation-filters"><th><input type="search" aria-label="Filter Members" placeholder="Filter Members" value={search} onChange={(event) => setSearch(event.target.value)} /></th>{headings.slice(1, 4).map(({ key: metric, label }) => <th key={metric}><select aria-label={`Filter ${label}`} value={filters[metric as ParticipationMetric]} onChange={(event) => setFilters((previous) => ({ ...previous, [metric]: event.target.value as ParticipationFilter }))}><option value="all">All</option><option value="with">At Least One</option><option value="without">None</option></select></th>)}<th><select aria-label="Filter Days Since Benched" value={benchDaysFilter} onChange={(event) => setBenchDaysFilter(event.target.value)}><option value="all">All</option><option value="recorded">Captured Bench</option><option value="missing">No Captured Bench</option></select></th></tr></thead><tbody>{visibleRows.map((row, index) => {
        const character = characterFor(row)
        const player = { name: row.name, className: character?.className ?? '', specialization: character?.specialization ?? '' }
        const details = detailsByMember.get(row.key) ?? []
        const days = benchDays.get(row.key) ?? null
        const expanded = expandedKey === row.key
        return <Fragment key={row.key}><tr className={`participation-member-row${index % 2 ? ' participation-row-band' : ''} ${classAccentRow(player.className) ?? ''}`}><td><button type="button" className="character-cell participation-member" aria-expanded={expanded} aria-controls={expanded ? `participation-detail-${row.key}` : undefined} title={`${expanded ? 'Hide' : 'Show'} raid details for ${row.name}`} onClick={() => setExpandedKey(expanded ? null : row.key)}><ClassAvatar player={player} /><strong>{row.name}</strong>{expanded ? <ChevronDown size={14} aria-hidden="true" /> : <ChevronRight size={14} aria-hidden="true" />}</button></td><td>{formatParticipation(row.raided, completeCount)}</td><td>{formatParticipation(row.benched, completeCount)}</td><td>{formatParticipation(row.notPlaced, completeCount)}</td><td>{days === null ? 'Not Captured' : days}</td></tr>{expanded && (details.length ? details.map((detail, detailIndex) => <tr key={detail.raidId} className="participation-detail" id={detailIndex === 0 ? `participation-detail-${row.key}` : undefined}><td><span className="participation-detail-name" title={`${detail.date} ${detail.name}`}><time dateTime={detail.date}>{detail.date}</time> {detail.name}</span></td>{detail.statuses.includes('Unknown') || detail.statuses.includes('No Captured Record') ? <td colSpan={3}>{detail.statuses[0]}</td> : <><td>{detail.statuses.includes('Raided') ? 'Raided' : ''}</td><td>{detail.statuses.includes('Benched') ? 'Benched' : ''}</td><td>{detail.statuses.includes('Not Placed') ? 'Not Placed' : ''}</td></>}<td /></tr>) : <tr className="participation-detail" id={`participation-detail-${row.key}`}><td colSpan={5}>No raids in the selected date range.</td></tr>)}</Fragment>
      })}{!visibleRows.length && <tr><td colSpan={5}>No members match these filters.</td></tr>}</tbody></table></div> : <p>No members available for this period.</p>}
    </>}
  </div>
}