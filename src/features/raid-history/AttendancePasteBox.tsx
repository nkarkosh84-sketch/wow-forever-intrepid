import { useState } from 'react'
import { ClipboardPaste } from 'lucide-react'
import type { AttendanceRun } from '../../shared/raids/attendance'
import { addRolls, rollLine, rollName, rollsOfRun, someNames, type RollNotes } from './attendanceFill'
import { raidDateLabel } from './attendanceRows'
import { readAttendancePaste, type ReadRoll } from './attendanceString'

/**
 * The box for the addon's attendance strings (RAID-005; docs/spec/exchange-v0.md section 16). The rolls of this raid (`run`, one of the night's `runs`) fill
 * its list; the other raids' are left out and named. "Fill in the list" changes the editor's draft (`onFill` answers with how many rows changed) and saves nothing. After it, the rolls used and whoever they could
 * not settle stay in view, so the leader sets those by hand.
 */
export function AttendancePasteBox({ raidId, run, runs, rolls, notes, clock, disabled, onFill }: {
  raidId: string
  run: AttendanceRun | null
  runs: readonly (AttendanceRun | null)[]
  rolls: ReadRoll[]
  notes: RollNotes
  clock: (seconds: number) => string
  disabled: boolean
  onFill: (rolls: ReadRoll[]) => number
}) {
  const [text, setText] = useState('')
  const [filled, setFilled] = useState<{ changed: number; others: string[] } | null>(null)
  const paste = text.trim() ? readAttendancePaste(text) : null
  const { mine, others } = rollsOfRun(raidId, run, runs, paste?.ok ? paste.rolls : [])
  const otherRaids = others.map(({ roll }) => `${rollName(roll)}, ${raidDateLabel(roll.raid.date)}`)
  const problem = !paste ? '' : !paste.ok ? paste.message : mine.length ? '' : `This is the attendance of another raid: ${otherRaids.join('; ')}.`
  const { noSurname, notOnRoster, twoOfThem } = notes.unplaced
  const unread = rolls.reduce((sum, one) => sum + one.unread, 0)

  return <section className="raid-attendance-paste" aria-label="Attendance from the addon">
    <form onSubmit={(event) => {
      event.preventDefault()
      if (disabled || !mine.length) return
      setFilled({ changed: onFill(addRolls(rolls, mine)), others: otherRaids })
      setText('')
    }}>
      <label>Attendance from the addon
        <textarea value={text} rows={2} placeholder="IM1:attendance:j:..." autoComplete="off" spellCheck={false} disabled={disabled} onChange={(event) => setText(event.target.value)} />
      </label>
      <button type="submit" className="button button-secondary" disabled={disabled || !mine.length}><ClipboardPaste size={15} /> Fill in the list</button>
    </form>
    {problem && <p className="raid-attendance-warning" role="alert">{problem}</p>}
    {filled && <p className="raid-attendance-note" role="status">{filled.changed === 0 ? 'No row changed.' : `${filled.changed} ${filled.changed === 1 ? 'row' : 'rows'} changed. Nothing is saved yet.`}{filled.others.length > 0 && ` Left out, from another raid: ${filled.others.join('; ')}.`}</p>}
    {rolls.length > 0 && <ul className="raid-attendance-rolls" aria-label="Rolls used">{rolls.map(({ roll }) => <li key={roll.id}>{rollLine(roll, clock)}</li>)}</ul>}
    {rolls.some(({ roll }) => roll.blind) && <p className="raid-attendance-caution">The game did not say who was inside the raid, so everybody online counted as there.</p>}
    {unread > 0 && <p className="raid-attendance-caution">{unread === 1 ? '1 player' : `${unread} players`} in the string could not be read.</p>}
    {noSurname.length > 0 && <p className="raid-attendance-caution">No surname on the roster, so set by hand: {someNames(noSurname)}.</p>}
    {twoOfThem.length > 0 && <p className="raid-attendance-caution">Two roster characters have this name, so set by hand: {someNames(twoOfThem)}.</p>}
    {notes.neverSeen.length > 0 && <p className="raid-attendance-caution">Marked In or Late, but never seen: {someNames(notes.neverSeen)}.</p>}
    {notes.notInRolls.length > 0 && <p className="raid-attendance-caution">Marked In or Late, but not in the addon's attendance: {someNames(notes.notInRolls)}.</p>}
    {notOnRoster.length > 0 && <p className="raid-attendance-note">Not on the roster, so not listed: {someNames(notOnRoster)}.</p>}
  </section>
}
