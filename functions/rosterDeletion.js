import { FieldValue } from 'firebase-admin/firestore'
import { HttpsError } from 'firebase-functions/v2/https'
import { logger } from 'firebase-functions'
import { id, input, membership } from './access.js'
import { acquireDeletionFreeze, assertDeletionFreeze, releaseDeletionFreeze } from './rosterDeletionFreeze.js'
import { scanRosterDeletionReferences } from './rosterDeletionScan.js'

const maxDeletedIds = 500
const maxGuardBytes = 400_000
const maxAlts = 400
const fail = (message) => { throw new HttpsError('failed-precondition', message) }

export async function deleteRosterCharacter(db, request) {
  const data = input(request, ['guildId', 'characterId', 'expectedName', 'expectedSurname', 'expectedClassName', 'expectedSpecialization', 'expectedRole', 'expectedMainId', 'expectedLinkedUid', 'expectedAltIds'])
  id(data.characterId)
  if (data.characterId === '!' || typeof data.expectedName !== 'string' || !data.expectedName || typeof data.expectedSurname !== 'string'
    || !['expectedClassName', 'expectedSpecialization', 'expectedRole'].every((key) => typeof data[key] === 'string' && data[key])
    || (data.expectedMainId !== null && typeof data.expectedMainId !== 'string')
    || (data.expectedLinkedUid !== null && typeof data.expectedLinkedUid !== 'string')
    || !Array.isArray(data.expectedAltIds) || data.expectedAltIds.length > maxAlts) {
    throw new HttpsError('invalid-argument', 'Review the character and its links before confirming deletion.')
  }
  if (data.expectedLinkedUid !== null) id(data.expectedLinkedUid)
  if (data.expectedMainId !== null) id(data.expectedMainId)
  for (const altId of data.expectedAltIds) id(altId)
  if (new Set(data.expectedAltIds).size !== data.expectedAltIds.length) {
    throw new HttpsError('invalid-argument', 'The confirmed list of alts contains duplicates.')
  }
  const guild = db.collection('guilds').doc(data.guildId)
  const targetRef = guild.collection('roster').doc(data.characterId)
  const guardRef = guild.collection('settings').doc('rosterDeletionGuard')
  const auditRef = guild.collection('rosterDeletionLog').doc()
  const token = await acquireDeletionFreeze(db, guild, data.uid)
  try {
    await db.runTransaction(async (tx) => {
    const actor = await membership(tx, guild, data.uid)
    if (actor.role !== 'Guild Leader') throw new HttpsError('permission-denied', 'Only a Guild Leader can delete a roster character.')
    const [targetDoc, guardDoc, altDocs, memberDocs] = await Promise.all([
      tx.get(targetRef),
      tx.get(guardRef),
      tx.get(guild.collection('roster').where('mainId', '==', data.characterId).limit(maxAlts + 1)),
      tx.get(guild.collection('members').where('playerId', '==', data.characterId).limit(2)),
    ])
    if (!targetDoc.exists) throw new HttpsError('not-found', 'This character is no longer on the roster.')
    const target = targetDoc.data()
    if (!['name', 'className', 'specialization', 'role'].every((key) => typeof target[key] === 'string' && target[key])
      || (target.surname != null && typeof target.surname !== 'string')
      || (target.mainId != null && (typeof target.mainId !== 'string' || !target.mainId))
      || (target.linkedUid != null && (typeof target.linkedUid !== 'string' || !target.linkedUid))) {
      fail('This character has unreadable roster details or links. Resolve them before deletion.')
    }
    if (altDocs.size > maxAlts) throw new HttpsError('resource-exhausted', 'This character has too many alts to detach safely.')
    const altIds = altDocs.docs.map((alt) => alt.id).sort()
    const expectedAltIds = [...data.expectedAltIds].sort()
    if (target.name !== data.expectedName || (target.surname ?? '') !== data.expectedSurname
      || target.className !== data.expectedClassName || target.specialization !== data.expectedSpecialization || target.role !== data.expectedRole
      || (target.mainId ?? null) !== data.expectedMainId || (target.linkedUid ?? null) !== data.expectedLinkedUid
      || altIds.length !== expectedAltIds.length || altIds.some((altId, index) => altId !== expectedAltIds[index])) {
      throw new HttpsError('aborted', 'The character or its links changed. Review them and confirm deletion again.')
    }
    if (altIds.includes(data.characterId)) fail('This character has an invalid main link.')
    if (memberDocs.size > 1 || (target.linkedUid == null && !memberDocs.empty)
      || (target.linkedUid != null && (memberDocs.size !== 1 || memberDocs.docs[0].id !== target.linkedUid))) {
      fail('The character and account links are inconsistent. Resolve them before deletion.')
    }
    const guard = guardDoc.data()
    assertDeletionFreeze(guard, token)
    const deletedIds = guard.deletedIds
    if (!Array.isArray(deletedIds) || deletedIds.some((value) => {
      if (typeof value !== 'string' || !value || value === '!' || value === '.' || value === '..' || value.length > 1500 || value.includes('/')) return true
      return false
    }) || new Set(deletedIds).size !== deletedIds.length || deletedIds.includes(data.characterId)) {
      fail('The roster deletion guard is inconsistent. Deletion is blocked until it is repaired.')
    }
    const nextIds = [...deletedIds, data.characterId]
    if (nextIds.length > maxDeletedIds || Buffer.byteLength(JSON.stringify({ deletedIds: nextIds }), 'utf8') > maxGuardBytes) {
      throw new HttpsError('resource-exhausted', 'The roster deletion guard is full. Deletion is blocked until it is safely expanded.')
    }
    await scanRosterDeletionReferences(tx, guild, data.characterId, altIds)
    if (target.linkedUid != null) tx.update(memberDocs.docs[0].ref, { playerId: null })
    for (const alt of altDocs.docs) tx.update(alt.ref, { mainId: FieldValue.delete() })
    tx.set(guardRef, { deletedIds: nextIds })
    tx.create(auditRef, {
      characterId: data.characterId,
      name: target.name,
      surname: target.surname ?? '',
      className: target.className,
      specialization: target.specialization,
      role: target.role,
      mainId: target.mainId ?? null,
      linkedUid: target.linkedUid ?? null,
      detachedAltIds: altIds,
      deletedBy: data.uid,
      deletedAt: FieldValue.serverTimestamp(),
    })
    tx.delete(targetRef)
    })
  } catch (deletionError) {
    try {
      await releaseDeletionFreeze(db, guild, token)
    } catch (cleanupError) {
      logger.error('Roster deletion failed and its freeze could not be released.', { guildId: data.guildId, deletionError, cleanupError })
      throw new AggregateError([deletionError, cleanupError], 'Roster deletion failed and its freeze could not be released; both errors require investigation.')
    }
    throw deletionError
  }
  return { deleted: true }
}
