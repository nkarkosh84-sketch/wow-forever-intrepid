import { useState } from 'react'
import type { PlayerRecord } from '../../shared/game/players'
import type { TabContext } from '../../shared/tabs/types'
import { Modal } from '../../shared/ui/Modal'
import { confirmationMatches, deletionConfirmation } from './deletion'
import { deleteRosterCharacter } from './deletionApi'
import { rosterCharacterName } from './filter'

export function DeleteCharacterModal({ player, roster, close, live }: { player: PlayerRecord; roster: PlayerRecord[]; close: () => void; live: TabContext }) {
  const [confirmation] = useState(() => deletionConfirmation(player, roster))
  const [acknowledged, setAcknowledged] = useState(false)
  const [error, setError] = useState('')
  const { busy, setBusy, setMutationError, setNotice } = live.feedback
  const valid = live.identity.canEditRoster && !live.identity.isPreviewing
    && live.data.leadershipLoaded && confirmationMatches(confirmation, live.data.roster) && live.data.unreadable === 0
  const altNames = roster.filter((entry) => confirmation.expectedAltIds.includes(entry.id)).map(rosterCharacterName)

  async function remove() {
    if (!valid || busy || !acknowledged) return
    setBusy(true)
    setError('')
    try {
      await deleteRosterCharacter(confirmation)
      setMutationError('')
      setNotice(`${rosterCharacterName(player)} was deleted from the roster.`)
      close()
    } catch (problem) {
      setError(problem instanceof Error ? problem.message : 'Could not delete this character.')
    } finally {
      setBusy(false)
    }
  }

  return <Modal title="Delete roster character" onClose={close}>
    <div className="modal-form roster-delete-dialog">
      <p>Permanently delete <strong>{rosterCharacterName(player)}</strong> ({player.className}, {player.specialization}) from the roster?</p>
      {confirmation.expectedLinkedUid ? <p>The linked account will be unlinked. Its guild role and app access will not change.</p> : <p>No account is directly linked to this character.</p>}
      {altNames.length > 0 && <p>These alts will become standalone characters: {altNames.join(', ')}.</p>}
      <p>Deletion is blocked when protected loot, raid, team or request records refer to this character. Historical records are not changed.</p>
      {!valid && <p className="roster-delete-alert" role="alert">The roster, links, or your access changed, or some records could not be read. Close this dialog and review the current roster before trying again.</p>}
      {error && <p className="roster-delete-alert" role="alert">{error}</p>}
      <label className="roster-delete-acknowledgement"><input type="checkbox" checked={acknowledged} onChange={(event) => setAcknowledged(event.target.checked)} disabled={busy || !valid} /> I understand this permanently deletes the character.</label>
      <div className="modal-actions"><button type="button" className="button button-secondary" disabled={busy} onClick={close}>Cancel</button><button type="button" className="button roster-delete-confirm" disabled={busy || !valid || !acknowledged} onClick={() => void remove()}>Delete character</button></div>
    </div>
  </Modal>
}
