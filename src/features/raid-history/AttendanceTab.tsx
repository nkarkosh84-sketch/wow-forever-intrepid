import { useCallback, useEffect, useRef, useState } from 'react'
import { formatRaidTime, raidTimeOf, type RaidRecord } from '../../guildApi'
import { attendanceRecordId, runLabel, type AttendanceRecord, type AttendanceRun } from '../../shared/raids/attendance'
import { useScheduledRoster } from '../../shared/raids/useScheduledRoster'
import type { TabContext } from '../../shared/tabs/types'
import { AttendanceEditor } from './AttendanceEditor'
import { AttendanceGrid } from './AttendanceGrid'
import { AttendanceRecordView } from './AttendanceRecordView'
import { prefillAttendance, unplacedCount } from './attendancePrefill'
import { ATTENDANCE_PAGE_SIZE, earliestDate, raidDateLabel, recordableRaids, rowsFromRecord } from './attendanceRows'
import { clashingRun, raidRuns, recordedMark, recordsByRaid } from './attendanceRuns'
import { snapshotFailureMessage } from './history'
import { useAttendanceIndex, usePrefillSnapshot, useRaidAttendance } from './useAttendance'
import './RaidAttendance.css'

const MINUTE = 60_000
/** What is open, or was asked for: a scheduled raid, and which of its raids (the id of its record; empty for the first, until its raids are read). */
type Target = { raid: RaidRecord; id: string; label: string }
/** Whether a record's id is the one asked for. The grid asks for a size nobody recorded by the size alone, which any of its teams answers. */
const answers = (id: string, asked: string) => id === asked || id.startsWith(`${asked}.`)
const targetName = ({ raid, label }: Target) => `${raid.name}${label ? `, ${label}` : ''}, ${raidDateLabel(raid.date)},`

/**
 * Raid History's Attendance section (RAID-005), for Guild and Raid Leaders only: RaidHistoryTab mounts it only for them, so a Member or a VIEW AS Member
 * preview never runs its reads. It lists the raids that have started and are not cancelled, newest first, each marked with what is recorded (one listener
 * for the records of the raids shown). Opening one shows its record, with Edit attendance and its history, or the editor prefilled from its starting
 * snapshot; a night with several raids, a 40 and a 20 or two teams, has a button for each. Opening another raid while the editor holds unsaved changes asks
 * first. The Grid view (slice 2) mounts the first time it is opened;
 * both views then stay mounted, so an edit in progress survives a look at it.
 */
export function AttendanceTab({ ctx }: { ctx: TabContext }) {
  const [now, setNow] = useState(Date.now)
  const [shown, setShown] = useState(ATTENDANCE_PAGE_SIZE)
  const [opened, setOpened] = useState<Target | null>(null)
  const [view, setView] = useState<'raid' | 'grid'>('raid')
  const [gridOpened, setGridOpened] = useState(false)
  const [unsaved, setUnsaved] = useState(false)
  // The raid someone picked while another one's editor held unsaved changes: nothing opens until they choose.
  const [asking, setAsking] = useState<Target | null>(null)
  const detail = useRef<HTMLDivElement>(null)
  const noteShown = useCallback((raidId: string, id: string, label: string) => setOpened((current) =>
    current?.raid.id === raidId && (current.id !== id || current.label !== label) ? { ...current, id, label } : current), [])
  const noteUnsaved = useCallback((value: boolean) => {
    setUnsaved(value)
    if (!value) setAsking(null)
  }, [])
  // A raid joins the list when it starts, so the list looks again every minute.
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), MINUTE)
    return () => window.clearInterval(timer)
  }, [])
  const raids = recordableRaids(ctx.data.raids, now)
  const visible = raids.slice(0, shown)
  const index = useAttendanceIndex(earliestDate(visible))
  const recorded = recordsByRaid(index.records)
  const selected = raids.find((raid) => raid.id === opened?.raid.id) ?? null

  if (ctx.data.dataError) return <p role="alert">Raids could not be loaded: {ctx.data.dataError}. Reload to retry.</p>
  if (!ctx.data.raidPlanningLoaded) return <p role="status">Loading raids...</p>

  // The question's buttons go when it is answered, so the keyboard's place moves to the raid shown.
  const answer = (target: Target) => {
    setAsking(null)
    setOpened(target)
    window.setTimeout(() => detail.current?.querySelector('h2')?.focus(), 0)
  }

  // True when it opened. Picking what is open already keeps it, and changes nothing else. `anyTeam`: the target is a size, and any team of it will do.
  const open = (target: Target, anyTeam = false) => {
    const same = target.raid.id === opened?.raid.id && (!target.id || target.id === opened.id || (anyTeam && answers(opened.id, target.id)))
    if (unsaved && !same) {
      setAsking(target)
      return false
    }
    setAsking(null)
    if (!same) setOpened(target)
    return true
  }

  const openRaid = (raid: RaidRecord) => {
    // On a phone the record is under the list: bring it into view.
    if (open({ raid, id: '', label: '' }) && window.matchMedia('(max-width: 760px)').matches) window.setTimeout(() => detail.current?.scrollIntoView({ block: 'start', behavior: 'smooth' }), 0)
  }

  const openFromGrid = (raid: RaidRecord, run: AttendanceRun | null) => {
    setShown((current) => Math.max(current, raids.findIndex((entry) => entry.id === raid.id) + 1))
    setView('raid')
    // The click came from a page of its own, so the record comes to the top with the keyboard's place on it. (The question about unsaved changes takes both itself.)
    const id = attendanceRecordId(raid.id, run)
    if (open({ raid, id, label: run ? runLabel(run) : '' }, !index.records.some((record) => record.id === id))) window.setTimeout(() => {
      detail.current?.scrollIntoView({ block: 'start' })
      detail.current?.querySelector('h2')?.focus({ preventScroll: true })
    }, 0)
  }

  return <div className="raid-attendance">
    <div className="segmented-control raid-attendance-views" role="group" aria-label="Attendance view">
      <button type="button" className={view === 'raid' ? 'segment selected' : 'segment'} aria-pressed={view === 'raid'} onClick={() => setView('raid')}>By raid</button>
      <button type="button" className={view === 'grid' ? 'segment selected' : 'segment'} aria-pressed={view === 'grid'} onClick={() => { setView('grid'); setGridOpened(true) }}>Grid</button>
    </div>
    <div className="raid-attendance-view" hidden={view !== 'raid'}>
      <p className="raid-attendance-intro">Record who came to each raid once it has started. Only Guild and Raid Leaders can see attendance, and every save is kept in the raid's history.</p>
      {index.error && <p className="raid-history-inline-error" role="alert">{index.error}</p>}
      {!raids.length
        ? <div className="empty-state raid-history-empty"><strong>No raid has started yet</strong><p>A raid appears here once it starts, unless it is cancelled.</p></div>
        : <div className="raid-attendance-browser">
          <section className="raid-attendance-list" aria-label="Raids that have started, newest first">
            <ul className="raid-attendance-raids">
              {visible.map((raid) => {
                const mark = recordedMark(raid, recorded.get(raid.id) ?? [])
                return <li key={raid.id}>
                  <button type="button" className={raid.id === selected?.id ? 'raid-attendance-raid selected' : 'raid-attendance-raid'} aria-pressed={raid.id === selected?.id} onClick={() => openRaid(raid)}>
                    <strong>{raid.name}</strong>
                    <small>{raidDateLabel(raid.date)} · {formatRaidTime(raidTimeOf(raid))}</small>
                    {index.loaded && !index.error && <span className={`raid-attendance-mark raid-attendance-mark-${mark.tone}`}>{mark.text}</span>}
                  </button>
                </li>
              })}
            </ul>
            <div className="raid-history-more">
              <span>Showing {visible.length} of {raids.length} {raids.length === 1 ? 'raid' : 'raids'}</span>
              {visible.length < raids.length && <button type="button" className="button button-secondary" onClick={() => setShown((current) => current + ATTENDANCE_PAGE_SIZE)}>Show more</button>}
            </div>
          </section>
          <div className="raid-attendance-detail" ref={detail}>
            {selected && opened && asking && <div key={`${asking.raid.id}|${asking.id}`} className="raid-attendance-caution raid-attendance-unsaved" role="alert">
              <strong>{targetName(opened)} has unsaved attendance.</strong>
              <span>Opening {targetName(asking)} now would lose it.</span>
              <div className="raid-attendance-actions">
                <button type="button" className="button button-secondary" disabled={ctx.feedback.busy} onClick={() => answer(asking)}>Discard changes</button>
                <button type="button" className="button button-primary" autoFocus onClick={() => answer(opened)}>Keep editing</button>
              </div>
            </div>}
            {selected && opened
              ? <RaidAttendance key={selected.id} raid={selected} ctx={ctx} pickedId={opened.id} onPick={(id, label) => open({ raid: selected, id, label })} onShown={noteShown} onUnsaved={noteUnsaved} />
              : <p className="raid-attendance-pick">Pick a raid to record its attendance or see its record.</p>}
          </div>
        </div>}
    </div>
    {gridOpened && <div className="raid-attendance-view" hidden={view !== 'grid'}><AttendanceGrid ctx={ctx} now={now} onOpenRaid={openFromGrid} /></div>}
  </div>
}

type NightRun = { id: string; run: AttendanceRun | null; label: string }

/**
 * One scheduled raid: its raids, and the one that is open. With one raid that is all there is; with several, a button for each says whether it is recorded.
 * The lineups say which teams raided; when they cannot be read, the leader can go on with one raid per size. What is open stays open (`held`) when somebody changes a lineup meanwhile, so nobody loses a list they are working on.
 */
function RaidAttendance({ raid, ctx, pickedId, onPick, onShown, onUnsaved }: {
  raid: RaidRecord
  ctx: TabContext
  pickedId: string
  onPick: (id: string, label: string) => void
  onShown: (raidId: string, id: string, label: string) => void
  onUnsaved: (unsaved: boolean) => void
}) {
  const { records, loaded, error, retry } = useRaidAttendance(raid.id)
  const lineups = useScheduledRoster(raid.id)
  const [held, setHeld] = useState<NightRun | null>(null)
  const [withoutTeams, setWithoutTeams] = useState(false)
  const settled = lineups.loaded || withoutTeams || held !== null
  const noTeams = !settled && lineups.error
  const ready = loaded && !error && settled
  const planned = raidRuns(raid, lineups.roster?.lineups ?? [], records).map((run): NightRun => ({ id: attendanceRecordId(raid.id, run), run, label: run ? runLabel(run) : '' }))
  // (a size is asked for only from the grid: when the id asked for is that of the raid that is open, a team of its size is another raid)
  const ofSize = pickedId && held?.id !== pickedId ? planned.find(({ id }) => answers(id, pickedId)) : undefined
  const picked = planned.find(({ id }) => id === pickedId) ?? ofSize
  const open = picked ?? planned.find(({ id }) => id === held?.id) ?? held ?? planned[0]
  if (ready && held?.id !== open.id) setHeld(open)
  const runs = planned.some(({ id }) => id === open.id) ? planned : [...planned, open]
  useEffect(() => { if (ready) onShown(raid.id, open.id, open.label) }, [ready, raid.id, open.id, open.label, onShown])

  return <section className="raid-attendance-panel" aria-label={`${raid.name} attendance`}>
    <div className="raid-attendance-heading">
      <h2 tabIndex={-1}>{raid.name}</h2>
      <p>{[raidDateLabel(raid.date), formatRaidTime(raidTimeOf(raid)), ready && runs.length === 1 ? open.label : ''].filter(Boolean).join(' · ')}</p>
    </div>
    {error || noTeams
      ? <p className="raid-history-inline-error" role="alert">
        {error || `Could not read this raid's teams. ${noTeams}`}{' '}
        <button type="button" className="button button-secondary" onClick={error ? retry : lineups.retry}>Retry</button>
        {!error && <>{' '}<button type="button" className="button button-secondary" onClick={() => setWithoutTeams(true)}>Record without teams</button></>}
      </p>
      : !ready
        ? <p role="status">Loading attendance...</p>
        : <>
          {runs.length > 1 && <div className="raid-attendance-runs" role="group" aria-label="Raids of this night">
            {runs.map(({ id, label }) => <button key={id} type="button" className={id === open.id ? 'raid-attendance-run selected' : 'raid-attendance-run'} aria-pressed={id === open.id} onClick={() => onPick(id, label)}>
              <strong>{label}</strong>
              <span>{records.some((record) => record.id === id) ? 'Recorded' : 'Not recorded'}</span>
            </button>)}
          </div>}
          <RunAttendance key={open.id} raid={raid} run={open.run} runs={runs.map(({ run }) => run)} record={records.find((record) => record.id === open.id) ?? null} clash={clashingRun(open.run, records)} ctx={ctx} onUnsaved={onUnsaved} />
        </>}
  </section>
}

type View = { kind: 'record' } | { kind: 'first' } | { kind: 'edit'; base: AttendanceRecord; session: number }
type RunProps = {
  raid: RaidRecord
  run: AttendanceRun | null
  runs: readonly (AttendanceRun | null)[]
  /** A recorded raid that this one would count again (clashingRun). */
  clash: AttendanceRun | null
  ctx: TabContext
  onUnsaved: (unsaved: boolean) => void
}

/**
 * One raid of the night. What is shown follows the record until the leader acts and then stays where they put it, so a save by someone else never takes an
 * editor away from under them: the editor sees the newer record and refuses to save over it.
 */
function RunAttendance({ raid, run, runs, record, clash, ctx, onUnsaved }: RunProps & { record: AttendanceRecord | null }) {
  const [view, setView] = useState<View>(() => record ? { kind: 'record' } : { kind: 'first' })
  const [sessions, setSessions] = useState(0)
  const showRecord = () => setView({ kind: 'record' })
  if (view.kind === 'record') {
    return record
      ? <AttendanceRecordView raid={raid} record={record} ctx={ctx} onEdit={() => { setSessions((count) => count + 1); setView({ kind: 'edit', base: record, session: sessions + 1 }) }} />
      : <p role="status">Loading the record...</p>
  }
  if (view.kind === 'edit') {
    return <AttendanceEditor key={`edit-${view.session}`} raid={raid} run={run} runs={runs} ctx={ctx} base={view.base} current={record} initialRows={rowsFromRecord(view.base)} onSaved={showRecord} onCancel={showRecord} onUnsaved={onUnsaved} />
  }
  return run && <FirstRecord raid={raid} run={run} runs={runs} clash={clash} ctx={ctx} current={record} onSaved={showRecord} onUnsaved={onUnsaved} />
}

/** The first record of a raid: the editor, prefilled from the starting snapshot when it is complete, else empty and saying why. */
function FirstRecord({ raid, run, runs, clash, ctx, current, onSaved, onUnsaved }: RunProps & { run: AttendanceRun; current: AttendanceRecord | null; onSaved: () => void }) {
  const { prefill, version, reload } = usePrefillSnapshot(raid.id)
  if (prefill.status === 'loading') return <p role="status">Reading the starting snapshot...</p>
  const displayNames = new Map(ctx.data.members.map((member) => [member.id, member.displayName]))
  // Somebody with no place in any of the night's raids is listed once, in the first of them.
  const main = runs[0]
  const first = main === null || (main.size === run.size && main.teamKey === run.teamKey)
  const rows = prefill.status === 'complete' ? prefillAttendance(prefill, ctx.data.roster, { ...run, first }, displayNames) : []
  const unplaced = prefill.status === 'complete' ? unplacedCount(rows, prefill.characters) : 0
  const again = <button type="button" className="button button-secondary" onClick={reload}>Read the snapshot again</button>
  const note = prefill.status === 'complete'
    ? <>
      <p className="raid-attendance-note">{runs.length === 1
        ? 'Prefilled from the starting snapshot: everyone who was placed, benched, signed up or invited.'
        : first
          ? 'Prefilled from the starting snapshot: this team, its bench and anyone without a place that night.'
          : `Prefilled from the starting snapshot: this team and its bench. Anyone without a place that night is listed under ${runLabel(main)}.`} These are suggestions; change anything before saving.</p>
      {unplaced > 0 && <p className="raid-attendance-caution">{unplaced === 1 ? '1 person' : `${unplaced} people`} had no confirmed place in the lineup when the raid started: check whether they came.</p>}
    </>
    : prefill.status === 'capturing'
      ? <p className="raid-attendance-note">The starting snapshot is still being taken, so the list starts empty. Read it again in a few minutes, or add people from the roster. {again}</p>
      : prefill.status === 'failed'
        ? <p className="raid-attendance-note">The starting snapshot failed, so the list starts empty: add people from the roster. {snapshotFailureMessage(prefill.failureCode)}</p>
        : prefill.status === 'none'
          ? <p className="raid-attendance-note">This raid has no starting snapshot yet, so the list starts empty. A raid's snapshot is usually taken a few minutes after it starts, and a failed try is retried later. Read it again in a few minutes, or add people from the roster. {again}</p>
          : <p className="raid-history-inline-error" role="alert">{prefill.message} {again}</p>
  // A new read starts the list over, so the editor is made again for each one.
  return <AttendanceEditor key={`first-${version}`} raid={raid} run={run} runs={runs} clash={clash} ctx={ctx} base={null} current={current} initialRows={rows} note={note} onSaved={onSaved} onCancel={current ? onSaved : undefined} onUnsaved={onUnsaved} />
}
