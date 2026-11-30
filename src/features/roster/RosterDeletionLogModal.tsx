import { useEffect, useState } from 'react'
import type { TabContext } from '../../shared/tabs/types'
import { Modal } from '../../shared/ui/Modal'
import type { RosterDeletionEntry } from './deletion'
import { recoverRosterDeletionFreeze, subscribeRosterDeletionLog } from './deletionApi'

function DeletionLog({ uid }: { uid: string }) {
  const [state, setState] = useState<{ uid: string; entries: RosterDeletionEntry[]; error: string } | null>(null)
  useEffect(() => {
    let active = true
    let unsubscribe: (() => void) | undefined
    try {
      unsubscribe = subscribeRosterDeletionLog(
        (entries) => { if (active) setState({ uid, entries, error: '' }) },
        (error) => { if (active) setState({ uid, entries: [], error: error.message }) },
      )
    } catch (problem) {
      const error = problem instanceof Error ? problem.message : 'Could not start the deletion history subscription.'
      queueMicrotask(() => { if (active) setState({ uid, entries: [], error }) })
    }
    return () => { active = false; unsubscribe?.() }
  }, [uid])
  const current = state?.uid === uid ? state : null
  if (!current) return <p>Loading deletion history...</p>
  if (current.error) return <p role="alert">Could not load deletion history: {current.error}</p>
  if (!current.entries.length) return <p>No roster characters have been deleted.</p>
  return <ul>{current.entries.map((entry) => <li key={entry.id}>
    <strong>{[entry.name, entry.surname].filter(Boolean).join(' ')}</strong> · {entry.className}, {entry.specialization}, {entry.role}
    <p>{entry.deletedAt.toLocaleString()} · Deleted by account {entry.deletedBy}</p>
    {entry.linkedUid && <p>Unlinked account: {entry.linkedUid}</p>}
    {entry.mainId && <p>Former main ID: {entry.mainId}</p>}
    {entry.detachedAltIds.length > 0 && <p>Detached alt IDs: {entry.detachedAltIds.join(', ')}</p>}
    <p>Character ID: {entry.characterId}</p>
  </li>)}</ul>
}

export function RosterDeletionLogModal({ close, live }: { close: () => void; live: TabContext }) {
  const [recovering, setRecovering] = useState(false)
  const [recoveryResult, setRecoveryResult] = useState('')
  const allowed = live.identity.canEditRoster && !live.identity.isPreviewing && !!live.identity.uid
  async function recover() {
    if (!allowed || recovering) return
    setRecovering(true)
    setRecoveryResult('')
    try {
      await recoverRosterDeletionFreeze()
      setRecoveryResult('The stalled deletion freeze was released. Review the roster before trying again.')
    } catch (problem) {
      setRecoveryResult(problem instanceof Error ? problem.message : 'Could not recover the stalled deletion.')
    } finally {
      setRecovering(false)
    }
  }
  return <Modal title="Roster deletion history" onClose={close}><div className="modal-form">
    {allowed ? <DeletionLog uid={live.identity.uid} /> : <p role="alert">Deletion history is available only to Guild Leaders outside role preview.</p>}
    {allowed && <><p>If a deletion was interrupted and changes remain paused, recover its freeze after ten minutes. This does not delete a character.</p>
      <button type="button" className="button button-secondary" disabled={recovering} onClick={() => void recover()}>{recovering ? 'Recovering...' : 'Recover stalled deletion'}</button>
      {recoveryResult && <p role="status">{recoveryResult}</p>}</>}
    <div className="modal-actions"><button type="button" className="button button-secondary" onClick={close}>Close</button></div>
  </div></Modal>
}
