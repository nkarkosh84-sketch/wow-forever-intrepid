import { Pencil } from 'lucide-react'
import type { RaidRecord } from '../../guildApi'
import { ATTENDANCE_CATEGORIES, attendanceCategoryLabel, attendanceCellText, attendanceCounts, isBenchCategory, type AttendanceRecord } from '../../shared/raids/attendance'
import type { TabContext } from '../../shared/tabs/types'
import { entryLines, entryTime, entryTitle } from './attendanceHistory'
import { editorRowCredit, groupByRole, raidDateLabel, rowsFromRecord } from './attendanceRows'
import { useAttendanceLog } from './useAttendance'

/** A raid's saved attendance, grouped by role, with Edit attendance and the raid's history: who saved, when, why, and per person what changed. */
export function AttendanceRecordView({ raid, record, ctx, onEdit }: { raid: RaidRecord; record: AttendanceRecord; ctx: TabContext; onEdit: () => void }) {
  const history = useAttendanceLog(raid.id, record.id)
  const rows = rowsFromRecord(record)
  const groups = groupByRole(rows)
  const counts = attendanceCounts(rows)
  const moved = record.raidDate !== raid.date || record.raidName !== raid.name
  const first = history.entries.at(-1)
  const last = history.entries[0]

  return <div className="raid-attendance-record">
    <div className="raid-attendance-record-heading">
      <span className="raid-attendance-mark raid-attendance-mark-recorded">Recorded</span>
      <p>{first ? `${entryTitle(first)}, ${entryTime(first)}.` : 'Recorded.'}{last && last.rev > 1 ? ` Last corrected by ${last.byName || 'a leader'}, ${entryTime(last)}.` : ''}</p>
      {ctx.identity.canEditRaidData && <button type="button" className="button button-secondary" disabled={ctx.feedback.busy} onClick={onEdit}><Pencil size={15} /> Edit attendance</button>}
    </div>
    {moved && <p className="raid-attendance-caution">This was recorded as {record.raidName} on {raidDateLabel(record.raidDate)}; the raid has changed since. Edit attendance to bring the record up to date.</p>}
    {record.unreadable > 0 && <p className="raid-attendance-warning">{record.unreadable === 1 ? '1 stored row' : `${record.unreadable} stored rows`} could not be read and {record.unreadable === 1 ? 'is' : 'are'} not shown.</p>}
    <ul className="raid-attendance-counts" aria-label="People in each category">
      {ATTENDANCE_CATEGORIES.map((category) => <li key={category} className={`raid-attendance-count raid-attendance-chip-${category}`}>{attendanceCategoryLabel[category]} <strong>{counts[category]}</strong></li>)}
    </ul>
    {!rows.length && <p className="raid-attendance-note">Nobody is listed.</p>}
    {groups.map((group) => <section key={group.label} className="raid-attendance-group" aria-label={`${group.label}, ${group.rows.length}`}>
      <h4>{group.label} <span>({group.rows.length})</span></h4>
      <ul className="raid-attendance-rows">
        {group.rows.map((row) => {
          const detail = [row.characterName !== row.name ? row.characterName : '', [row.className, row.specialization].filter(Boolean).join(', ')].filter(Boolean).join(' · ')
          const unconfirmed = isBenchCategory(row.category) && !row.ready
          return <li key={row.key} className={`raid-attendance-row raid-attendance-row-${row.category}`}>
            <div className="raid-attendance-who"><strong>{row.name}</strong>{detail && <small>{detail}</small>}{row.seen && <small className="raid-attendance-seen">{row.seen}</small>}</div>
            <span className={`raid-attendance-chip raid-attendance-chip-${row.category}${unconfirmed ? ' raid-attendance-chip-unconfirmed' : ''}`}>{attendanceCellText({ ...row, credit: editorRowCredit(row) })}</span>
          </li>
        })}
      </ul>
    </section>)}
    <section className="raid-attendance-history" aria-label="History">
      <h3>History</h3>
      {history.error
        ? <p className="raid-history-inline-error" role="alert">{history.error}</p>
        : !history.loaded
          ? <p role="status">Loading the history...</p>
          : !history.entries.length
            ? <p className="raid-attendance-note">No history entries could be read.</p>
            : <ol className="raid-attendance-entries">
              {history.entries.map((entry) => <li key={entry.id} className="raid-attendance-entry">
                <p><strong>{entryTitle(entry)}</strong> <span>{entryTime(entry)}</span></p>
                {entry.reason && <p className="raid-attendance-entry-reason">Reason: {entry.reason}</p>}
                <ul>{entryLines(entry).map((line, index) => <li key={`${index}:${line}`}>{line}</li>)}</ul>
              </li>)}
            </ol>}
    </section>
  </div>
}
