import { useEffect, useState, type ReactNode } from 'react'
import { Save, UserPlus, X } from 'lucide-react'
import { saveRaidAttendance, type RaidRecord } from '../../guildApi'
import {
  ATTENDANCE_CATEGORIES,
  ATTENDANCE_REASON_MAX,
  attendanceCategoryLabel,
  attendanceChange,
  attendanceCounts,
  attendancePeopleProblems,
  creditText,
  isAttendanceCategory,
  isBenchCategory,
  isLateStep,
  LATE_CREDIT,
  LATE_STEPS,
  lateStepLabel,
  runLabel,
  MAX_ATTENDANCE_PEOPLE,
  type AttendanceRecord,
  type AttendanceRun,
} from '../../shared/raids/attendance'
import type { TabContext } from '../../shared/tabs/types'
import { AttendancePasteBox } from './AttendancePasteBox'
import { fillFromRolls, rollNotes, rowsWithSeen, type RollWords } from './attendanceFill'
import { editorRowCredit, editorWarnings, groupByRole, rosterChoiceLabel, rosterChoices, rowFromRoster, rowsToPeople, type EditorRow } from './attendanceRows'
import { raidSizes } from './attendanceRuns'
import type { ReadRoll } from './attendanceString'

const plural = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`
/** A time of the addon's roll, in Eastern time like the raid's own: it is saved with the row, so it has to read the same for everybody. */
const clock = (seconds: number) => `${new Date(seconds * 1000).toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit', timeZone: 'America/New_York' })} ET`

function saveErrorMessage(error: unknown) {
  const code = error && typeof error === 'object' && 'code' in error ? error.code : undefined
  if (code === 'permission-denied') {
    return 'The save was refused. The raid may have been cancelled or changed, or someone else saved its attendance first: reload, look at the record and try again.'
  }
  return error instanceof Error && error.message ? error.message : 'Could not save the attendance.'
}

/**
 * Records a raid's attendance, or corrects it (`run` is which of the night's `runs` it is, null for a whole night's record; `base` is the record the correction starts from; `current` is the record as it stands now, live). Rows
 * are grouped by role, each with one control for its category, a "how late" choice when Late, a "ready" tick on either bench and a button that takes it off
 * the list. Before saving it says
 * how many bench rows are not ticked (they will count as missed) and it refuses to save while a Late row has no step. Saving writes the record and its
 * history entry in one batch, with the busy, notice and error feedback of Mark complete. `onUnsaved` hears whether the list holds changes a click elsewhere
 * would lose; an untouched prefilled list holds none. The addon's rolls (AttendancePasteBox) fill the same draft, and what they say stands beside each row
 * and is saved with it.
 */
export function AttendanceEditor({ raid, run, runs, clash = null, ctx, base, current, initialRows, note, onSaved, onCancel, onUnsaved }: {
  raid: RaidRecord
  run: AttendanceRun | null
  runs: readonly (AttendanceRun | null)[]
  /** A recorded raid that this list would count a second time: it cannot be saved beside it. */
  clash?: AttendanceRun | null
  ctx: TabContext
  base: AttendanceRecord | null
  current: AttendanceRecord | null
  initialRows: EditorRow[]
  note?: ReactNode
  onSaved: () => void
  onCancel?: () => void
  onUnsaved: (unsaved: boolean) => void
}) {
  const { busy, setBusy, setMutationError, setNotice } = ctx.feedback
  const [rows, setRows] = useState(initialRows)
  const [opened] = useState(() => JSON.stringify(initialRows))
  const [reason, setReason] = useState('')
  const [addId, setAddId] = useState('')
  const [rolls, setRolls] = useState<ReadRoll[]>([])
  // The record the save writes shows up in `current` before the save finishes (Firestore shows a write at once): that is this save, not someone else's.
  const [saving, setSaving] = useState(false)
  const roster = ctx.data.roster
  const choices = rosterChoices(roster, rows)
  const groups = groupByRole(rows)
  const counts = attendanceCounts(rows)
  const warnings = editorWarnings(rows)
  // (a whole night's record covers every size, so a roll of one of them cannot say who is missing)
  const sizes = run ? [run.size] : raidSizes(raid)
  const notes = rollNotes(rows, rolls.map(({ roll }) => roll), roster, clock, sizes)
  const saved = rowsWithSeen(rows, notes.words)
  const { people } = rowsToPeople(saved)
  // Someone else saved since this list was started from what was stored: saving now would write over a record nobody here has seen, so it is refused.
  const stale = !saving && (current?.rev ?? 0) !== (base?.rev ?? 0)
  const changed = attendanceChange(base, { raidDate: raid.date, raidName: raid.name, people }) !== null
  const tooMany = rows.length > MAX_ATTENDANCE_PEOPLE
  // (a Late row with no step is not in `people`, and the size has its own line)
  const problems = tooMany ? [] : attendancePeopleProblems(people, base?.people)
  const ready = !busy && ctx.identity.canEditRaidData && !stale && !clash && rows.length > 0 && !tooMany && !problems.length && warnings.missingStep === 0 && changed && reason.length <= ATTENDANCE_REASON_MAX

  const unsaved = JSON.stringify(saved) !== opened || reason.trim() !== ''
  useEffect(() => {
    onUnsaved(unsaved)
    return () => onUnsaved(false)
  }, [unsaved, onUnsaved])

  const update = (key: string, change: Partial<EditorRow>) => setRows((list) => list.map((row) => row.key === key ? { ...row, ...change } : row))
  const remove = (key: string) => setRows((list) => list.filter((row) => row.key !== key))
  const displayNames = () => new Map(ctx.data.members.map((member) => [member.id, member.displayName]))
  const add = () => {
    const character = roster.find((entry) => entry.id === addId)
    if (!character) return
    setRows((list) => [...list, rowFromRoster(character, roster, displayNames())])
    setAddId('')
  }
  const fill = (next: ReadRoll[]) => {
    const filled = fillFromRolls(rows, rolls.map(({ roll }) => roll), next.map(({ roll }) => roll), { roster, displayNames: displayNames(), neverLower: base !== null && sizes.length > 1 })
    setRows(filled.rows)
    setRolls(next)
    return filled.changed
  }

  async function save() {
    if (!ready) return
    setBusy(true)
    setSaving(true)
    try {
      await saveRaidAttendance(raid, run, base, people, { uid: ctx.identity.uid, displayName: ctx.identity.displayName }, base ? reason : undefined)
      setMutationError('')
      setNotice(base ? `The attendance of ${raid.name} is corrected; its history shows what changed.` : `The attendance of ${raid.name} is recorded.`)
      onSaved()
    } catch (error) {
      setMutationError(saveErrorMessage(error))
    } finally {
      setBusy(false)
      setSaving(false)
    }
  }

  return <div className="raid-attendance-editor">
    <h3>{base ? 'Edit attendance' : 'Record attendance'}</h3>
    {note}
    {base && base.unreadable > 0 && <p className="raid-attendance-warning" role="status">{plural(base.unreadable, 'stored row', 'stored rows')} could not be read and will be left out when you save.</p>}
    <AttendancePasteBox raidId={raid.id} run={run} runs={runs} rolls={rolls} notes={notes} clock={clock} disabled={busy} onFill={fill} />
    <ul className="raid-attendance-counts" aria-label="People in each category">
      {ATTENDANCE_CATEGORIES.map((category) => <li key={category} className={`raid-attendance-count raid-attendance-chip-${category}`}>{attendanceCategoryLabel[category]} <strong>{counts[category]}</strong></li>)}
    </ul>
    {!rows.length && <p className="raid-attendance-note">Nobody is listed yet. Add people from the roster below.</p>}
    {groups.map((group) => <section key={group.label} className="raid-attendance-group" aria-label={`${group.label}, ${group.rows.length}`}>
      <h4>{group.label} <span>({group.rows.length})</span></h4>
      <ul className="raid-attendance-rows">
        {group.rows.map((row) => <EditorLine key={row.key} row={row} seen={notes.words.get(row.key)} disabled={busy} onChange={(change) => update(row.key, change)} onRemove={() => remove(row.key)} />)}
      </ul>
    </section>)}
    <div className="raid-attendance-add">
      <label>Add from the roster
        <select value={addId} disabled={busy || !choices.length} onChange={(event) => setAddId(event.target.value)}>
          <option value="">{choices.length ? 'Choose a character' : 'Everyone is listed'}</option>
          {choices.map((character) => <option key={character.id} value={character.id}>{rosterChoiceLabel(character, roster)}</option>)}
        </select>
      </label>
      <button type="button" className="button button-secondary" disabled={busy || !addId} onClick={add}><UserPlus size={15} /> Add as In</button>
    </div>
    {base && <label className="raid-attendance-reason">Reason for the correction (optional)
      <input value={reason} maxLength={ATTENDANCE_REASON_MAX} autoComplete="off" placeholder="For example: came 20 minutes late" disabled={busy} onChange={(event) => setReason(event.target.value)} />
    </label>}
    <div className="raid-attendance-checks" role="status">
      {stale && <p className="raid-attendance-warning">Someone else saved this raid's attendance while you were working on this list, so it is out of date and cannot be saved. {base ? 'Cancel to see their record, then edit it.' : 'Show their record, then edit it.'}</p>}
      {clash && <p className="raid-attendance-warning">This raid is already recorded as {runLabel(clash)}. Saving this list too would count everyone twice, so correct that record instead.</p>}
      {warnings.missingStep > 0 && <p className="raid-attendance-warning">{plural(warnings.missingStep, 'Late row has', 'Late rows have')} no step yet: pick how late before saving.</p>}
      {warnings.unconfirmedBench > 0 && <p className="raid-attendance-caution">{plural(warnings.unconfirmedBench, 'bench row is', 'bench rows are')} not ticked ready: {warnings.unconfirmedBench === 1 ? 'it' : 'they'} will count as a missed raid.</p>}
      {tooMany && <p className="raid-attendance-warning">A raid can list at most {MAX_ATTENDANCE_PEOPLE} people.</p>}
      {problems.map((problem) => <p key={problem} className="raid-attendance-warning">{problem}</p>)}
      {base && !changed && !stale && <p className="raid-attendance-note">Nothing has changed yet.</p>}
    </div>
    <div className="raid-attendance-actions">
      {onCancel && <button type="button" className="button button-secondary" disabled={busy} onClick={onCancel}>{base ? 'Cancel' : 'Show the saved record'}</button>}
      <button type="button" className="button button-primary" disabled={!ready} onClick={() => void save()}><Save size={15} /> {base ? 'Save correction' : 'Save attendance'}</button>
    </div>
  </div>
}

function EditorLine({ row, seen, disabled, onChange, onRemove }: { row: EditorRow; seen?: RollWords; disabled: boolean; onChange: (change: Partial<EditorRow>) => void; onRemove: () => void }) {
  const detail = [row.characterName !== row.name ? row.characterName : '', [row.className, row.specialization].filter(Boolean).join(', ')].filter(Boolean).join(' · ')
  return <li className={`raid-attendance-row raid-attendance-row-${row.category}`}>
    <div className="raid-attendance-who">
      <strong>{row.name}</strong>
      {detail && <small>{detail}</small>}
      {seen ? <small className={`raid-attendance-seen raid-attendance-seen-${seen.tone}`}>{seen.text}</small> : row.seen && <small className="raid-attendance-seen">{row.seen}</small>}
    </div>
    <div className="raid-attendance-controls">
      <select aria-label={`Attendance of ${row.name}`} value={row.category} disabled={disabled}
        onChange={(event) => { if (isAttendanceCategory(event.target.value)) onChange({ category: event.target.value }) }}>
        {ATTENDANCE_CATEGORIES.map((category) => <option key={category} value={category}>{attendanceCategoryLabel[category]}</option>)}
      </select>
      {row.category === 'late' && <select aria-label={`How late ${row.name} was`} className={row.lateStep ? undefined : 'raid-attendance-missing'} value={row.lateStep ?? ''} disabled={disabled}
        onChange={(event) => { if (isLateStep(event.target.value)) onChange({ lateStep: event.target.value }) }}>
        <option value="" disabled>How late?</option>
        {LATE_STEPS.map((step) => <option key={step} value={step}>{lateStepLabel[step]} ({creditText(editorRowCredit({ ...row, lateStep: step }) ?? LATE_CREDIT[step])} of a raid)</option>)}
      </select>}
      {isBenchCategory(row.category) && <label className="raid-attendance-ready">
        <input type="checkbox" checked={row.ready} disabled={disabled} onChange={(event) => onChange({ ready: event.target.checked })} /> Ready and around
      </label>}
      <button type="button" className="raid-attendance-remove" aria-label={`Take ${row.name} off the list`} title="Take off the list" disabled={disabled} onClick={onRemove}><X size={15} /></button>
    </div>
  </li>
}
