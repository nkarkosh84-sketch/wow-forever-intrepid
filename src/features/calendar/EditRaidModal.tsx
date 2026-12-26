import { useEffect, useState, type FormEvent } from 'react'
import { Ban, RotateCcw, Save } from 'lucide-react'
import { RAID_DESCRIPTION_MAX_LENGTH, RAID_REASON_MAX_LENGTH, cancelRaidEvent, isRaidCancelled, raidTimeOf, restoreRaidEvent, updateRaidEvent, type RaidRecord } from '../../guildApi'
import { raidStartIsFixed, STARTED_RAID_FIXED_MESSAGE } from '../../shared/raids/raidCategory'
import type { TabContext } from '../../shared/tabs/types'
import { Modal } from '../../shared/ui/Modal'
import { RaidZonePicker } from './RaidZonePicker'
import { TimePicker } from './TimePicker'

export function EditRaidModal({ raidId, close, live }: { raidId: string; close: () => void; live: TabContext }) {
  const { busy, setBusy, setMutationError, setNotice } = live.feedback
  const raid = live.data.raids.find((candidate) => candidate.id === raidId)
  const [reason, setReason] = useState('')
  const [selectedZoneIds, setSelectedZoneIds] = useState<string[]>(() => raid?.zones?.map((zone) => zone.id) ?? [])
  // RAID-021: the clock that fixes a started raid's date and time, moved on at the start so a dialog left open across it shows the lock (at most a minute per wait).
  const [now, setNow] = useState(Date.now)
  const startMillis = raid?.startsAt?.toMillis()
  useEffect(() => {
    if (startMillis === undefined || now >= startMillis) return
    const timer = window.setTimeout(() => setNow(Date.now()), Math.min(startMillis - now + 250, 60_000))
    return () => window.clearTimeout(timer)
  }, [startMillis, now])

  if (!raid) return <Modal title="Edit Raid" onClose={close}><p className="raid-modal-note">This raid is no longer on the calendar.</p><div className="modal-actions"><button type="button" className="button button-secondary" onClick={close}>Close</button></div></Modal>

  const who = { uid: live.identity.uid, displayName: live.identity.displayName }
  const cancelled = isRaidCancelled(raid)
  // RAID-021: once the raid has started, its date and time are shown but cannot change (updateRaidEvent refuses it too).
  const startFixed = raidStartIsFixed(raid, now)

  async function run(work: () => Promise<void>, done: string, fallback: string) {
    setBusy(true)
    try {
      await work()
      setMutationError('')
      setNotice(done)
      close()
    } catch (error) {
      setMutationError(error instanceof Error ? error.message : fallback)
    } finally {
      setBusy(false)
    }
  }

  function saveRaid(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const data = new FormData(event.currentTarget)
    const date = String(data.get('date') ?? '')
    const name = String(data.get('name') ?? '').trim()
    const description = String(data.get('description') ?? '')
    const time = String(data.get('time') ?? '')
    const zones = selectedZoneIds.map((id) => live.data.raidZones.find((zone) => zone.id === id) ?? raid?.zones?.find((zone) => zone.id === id)).filter((zone) => zone !== undefined)
    if (!who.uid || !date || !time || !name || zones.length !== selectedZoneIds.length) {
      setMutationError('Enter a raid name and date, and select only configured zones.')
      return
    }
    const edit = { date, time, name, description, ...(zones.length ? { zones, size: Math.max(...zones.map((zone) => zone.size)) as RaidRecord['size'] } : {}) }
    void run(() => updateRaidEvent(raid as RaidRecord, edit, who), 'Raid updated.', 'Could not update raid.')
  }

  return <Modal title="Edit Raid" onClose={close}>
    <form className="modal-form" onSubmit={saveRaid}>
      {!raid.startsAt && <p className="raid-modal-note">Save this raid once to enable sign-ups with a server-enforced start-time cutoff.</p>}
      {cancelled && <p className="raid-modal-note"><strong>Cancelled:</strong> {raid.cancelReason}</p>}
      {startFixed && <p className="raid-modal-note" id="raid-start-fixed">{STARTED_RAID_FIXED_MESSAGE}</p>}
      <label>Raid night name<input name="name" defaultValue={raid.name} maxLength={80} required autoFocus /></label>
      {/* The keys remount both when the lock starts, so an unsaved change to the date or time goes back to the saved one. */}
      <div className="form-grid"><label>Date<input key={startFixed ? 'fixed' : 'open'} name="date" type="date" defaultValue={raid.date} required readOnly={startFixed} aria-describedby={startFixed ? 'raid-start-fixed' : undefined} /></label></div>
      <div className="time-picker-field"><span>Start time (ET)</span><TimePicker key={startFixed ? 'fixed' : 'open'} name="time" defaultValue={raidTimeOf(raid)} disabled={startFixed} describedBy={startFixed ? 'raid-start-fixed' : undefined} /></div>
      <RaidZonePicker zones={live.data.raidZones} selectedIds={selectedZoneIds} onChange={setSelectedZoneIds} zoneArt={live.data.zoneArt} zoneColors={live.data.zoneColors} savedZones={raid.zones} />
      <label>Description (optional)<textarea name="description" rows={3} defaultValue={raid.description ?? ''} maxLength={RAID_DESCRIPTION_MAX_LENGTH} /></label>
      <div className="modal-actions"><button type="button" className="button button-secondary" onClick={close}>Close</button><button className="button button-primary" disabled={busy}><Save size={15} /> Save changes</button></div>
    </form>
    <div className="modal-form raid-cancel-section">
      {cancelled
        ? <div className="modal-actions"><button type="button" className="button button-secondary" disabled={busy} onClick={() => void run(() => restoreRaidEvent(raid, who), 'Raid restored.', 'Could not restore raid.')}><RotateCcw size={15} /> Restore raid</button></div>
        : <>
          <label>Reason for cancelling<input value={reason} onChange={(event) => setReason(event.target.value)} maxLength={RAID_REASON_MAX_LENGTH} placeholder="e.g. Not enough tanks" /></label>
          <div className="modal-actions"><button type="button" className="button button-secondary raid-cancel-button" disabled={busy || !reason.trim()} onClick={() => void run(() => cancelRaidEvent(raid, reason, who), 'Raid cancelled.', 'Could not cancel raid.')}><Ban size={15} /> Cancel raid</button></div>
        </>}
    </div>
  </Modal>
}
