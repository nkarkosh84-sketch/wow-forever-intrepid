import { collection, onSnapshot } from 'firebase/firestore'
import { httpsCallable } from 'firebase/functions'
import { auth, db, functions, guildId } from '../../firebase'
import { readRosterDeletionEntry, type DeletionConfirmation, type RosterDeletionEntry } from './deletion'

export async function deleteRosterCharacter(confirmation: DeletionConfirmation) {
  if (!functions || !auth?.currentUser || !guildId) throw new Error('Sign in to delete a roster character.')
  await httpsCallable(functions, 'deleteRosterCharacter')({ guildId, ...confirmation })
}

export async function recoverRosterDeletionFreeze() {
  if (!functions || !auth?.currentUser || !guildId) throw new Error('Sign in to recover a stalled roster deletion.')
  await httpsCallable(functions, 'recoverRosterDeletionFreeze')({ guildId })
}

export function subscribeRosterDeletionLog(onData: (entries: RosterDeletionEntry[]) => void, onError: (error: Error) => void) {
  if (!db || !guildId || !auth?.currentUser) throw new Error('Sign in to view the deletion log.')
  return onSnapshot(collection(db, 'guilds', guildId, 'rosterDeletionLog'), { includeMetadataChanges: true }, (snapshot) => {
    if (snapshot.metadata.hasPendingWrites) return
    if (snapshot.metadata.fromCache) {
      onError(new Error('Waiting for a server connection; cached deletion history is not shown.'))
      return
    }
    const entries = snapshot.docs.map((entry) => readRosterDeletionEntry(entry.id, entry.data()))
    if (entries.some((entry) => entry === null)) {
      onError(new Error('The deletion log contains an unreadable entry. Ask a Guild Leader to investigate.'))
      return
    }
    onData(entries.filter((entry): entry is RosterDeletionEntry => entry !== null)
      .sort((a, b) => b.deletedAt.getTime() - a.deletedAt.getTime() || a.id.localeCompare(b.id)))
  }, onError)
}
