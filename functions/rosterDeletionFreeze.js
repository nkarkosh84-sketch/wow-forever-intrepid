import { randomUUID } from 'node:crypto'
import { FieldValue, Timestamp } from 'firebase-admin/firestore'
import { HttpsError } from 'firebase-functions/v2/https'
import { input, membership } from './access.js'

export const recoveryDelayMillis = 10 * 60 * 1000
const guardRef = (guild) => guild.collection('settings').doc('rosterDeletionGuard')
const fail = (message) => { throw new HttpsError('failed-precondition', message) }

function validIds(ids) {
  return Array.isArray(ids) && ids.length <= 500 && new Set(ids).size === ids.length
    && ids.every((id) => typeof id === 'string' && id.length > 0 && id.length <= 1500
      && id !== '!' && id !== '.' && id !== '..' && !id.includes('/'))
}

function checkGuard(guard) {
  if (!guard || !validIds(guard.deletedIds)) fail('The roster deletion guard is invalid. Ask the maintainer to repair it.')
}

function checkActiveGuard(guard) {
  checkGuard(guard)
  if (guard.state !== undefined && guard.state !== 'active') fail('This change is paused while roster deletion is in progress or the guard needs repair.')
  if (Object.keys(guard).some((key) => key !== 'deletedIds' && key !== 'state')) fail('The roster deletion guard has unrecognized fields. Ask the maintainer to repair it.')
}

export async function assertRosterDependencyWriteAllowed(tx, guild, ...characterIds) {
  const snapshot = await tx.get(guardRef(guild))
  if (!snapshot.exists) return
  const guard = snapshot.data()
  checkActiveGuard(guard)
  if (characterIds.some((characterId) => guard.deletedIds.includes(characterId))) {
    fail('A referenced character was deleted and cannot be used for this change.')
  }
}

function restore(tx, ref, guard) {
  if (guard.priorExists) {
    tx.set(ref, guard.priorActive ? { deletedIds: guard.deletedIds, state: 'active' } : { deletedIds: guard.deletedIds })
  }
  else tx.delete(ref)
}

function checkFrozen(guard) {
  checkGuard(guard)
  if (guard.state !== 'frozen' || typeof guard.token !== 'string' || !guard.token
    || typeof guard.priorExists !== 'boolean' || typeof guard.priorActive !== 'boolean'
    || !(guard.frozenAt instanceof Timestamp)
    || (!guard.priorExists && (guard.priorActive || guard.deletedIds.length !== 0))
    || Object.keys(guard).some((key) => !['deletedIds', 'state', 'token', 'priorExists', 'priorActive', 'frozenAt'].includes(key))) {
    fail('The roster deletion freeze is invalid. Ask the maintainer to repair it.')
  }
}

export async function acquireDeletionFreeze(db, guild, uid) {
  const token = randomUUID()
  await db.runTransaction(async (tx) => {
    const actor = await membership(tx, guild, uid)
    if (actor.role !== 'Guild Leader') throw new HttpsError('permission-denied', 'Only a Guild Leader can delete a roster character.')
    const ref = guardRef(guild)
    const snapshot = await tx.get(ref)
    const guard = snapshot.data()
    if (snapshot.exists) checkActiveGuard(guard)
    tx.set(ref, { deletedIds: snapshot.exists ? guard.deletedIds : [], state: 'frozen', token, priorExists: snapshot.exists, priorActive: guard?.state === 'active', frozenAt: FieldValue.serverTimestamp() })
  })
  return token
}

export function assertDeletionFreeze(guard, token) {
  checkFrozen(guard)
  if (guard.token !== token) throw new HttpsError('aborted', 'The deletion freeze changed. Review the character and try again.')
}

export async function releaseDeletionFreeze(db, guild, token) {
  await db.runTransaction(async (tx) => {
    const ref = guardRef(guild)
    const snapshot = await tx.get(ref)
    const guard = snapshot.data()
    if (!snapshot.exists || guard?.state !== 'frozen' || guard.token !== token) {
      throw new HttpsError('aborted', 'The deletion freeze is no longer owned by this operation; it was not released.')
    }
    checkFrozen(guard)
    restore(tx, ref, guard)
  })
}

// Recovery invalidates the old token in a transaction. A deletion transaction
// must re-read and write the same guard, so it cannot commit after recovery.
export async function recoverDeletionFreeze(db, request) {
  const data = input(request, ['guildId'])
  const guild = db.collection('guilds').doc(data.guildId)
  await db.runTransaction(async (tx) => {
    const actor = await membership(tx, guild, data.uid)
    if (actor.role !== 'Guild Leader') throw new HttpsError('permission-denied', 'Only a Guild Leader can recover a roster deletion freeze.')
    const ref = guardRef(guild)
    const snapshot = await tx.get(ref)
    if (!snapshot.exists) fail('There is no roster deletion freeze to recover.')
    const guard = snapshot.data()
    if (guard.state === undefined || guard.state === 'active') {
      checkActiveGuard(guard)
      fail('There is no roster deletion freeze to recover.')
    }
    checkFrozen(guard)
    if (Timestamp.now().toMillis() - guard.frozenAt.toMillis() < recoveryDelayMillis) {
      fail('The roster deletion freeze is still recent. Wait before recovering it.')
    }
    restore(tx, ref, guard)
  })
  return { recovered: true }
}
