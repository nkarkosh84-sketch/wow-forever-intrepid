import { HttpsError } from 'firebase-functions/v2/https'
import { id } from './access.js'
import {
  awardDeletionBlock, planningDeletionBlock, priorityDeletionBlock, raidDeletionBlock, requestDeletionBlock,
  signupDeletionBlock, snapshotDeletionBlock,
} from './rosterDeletionReferences.js'
import { standingDefinitions } from './standingTeams.js'

const maxCollectionDocuments = 500
const maxScannedDocuments = 3000
const maxRaids = 100

function blocked(category, reason) {
  const detail = reason === 'referenced' ? 'references this character'
    : reason === 'ambiguous' ? 'contains ambiguous legacy references'
      : reason === 'capture-unresolved' ? 'has an unresolved snapshot capture'
        : 'contains unreadable or incomplete data'
  throw new HttpsError('failed-precondition', `Deletion blocked: ${category} ${detail}.`)
}

// Reads must run in the same transaction as the eventual deletion. This scan alone
// does not protect against writers that do not coordinate with the deletion guard.
export async function scanRosterDeletionReferences(tx, guild, characterId, detachedAltIds = []) {
  id(characterId)
  for (const altId of detachedAltIds) id(altId)
  const raidCharacterIds = [characterId, ...detachedAltIds]
  let scanned = 0
  async function collection(ref, limit = maxCollectionDocuments) {
    const snapshot = await tx.get(ref.limit(limit + 1))
    if (snapshot.size > limit) {
      throw new HttpsError('resource-exhausted', 'Deletion cannot safely scan all dependencies: a collection exceeds the scan limit.')
    }
    scanned += snapshot.size
    if (scanned > maxScannedDocuments) {
      throw new HttpsError('resource-exhausted', 'Deletion cannot safely scan all dependencies: the total scan limit was exceeded.')
    }
    return snapshot.docs
  }
  function check(category, documents, classify) {
    for (const document of documents) {
      const reason = classify(document.data(), characterId)
      if (reason) blocked(category, reason)
    }
  }

  const priorities = await collection(guild.collection('lootPriorities'))
  check('Loot priorities', priorities, priorityDeletionBlock)
  const awards = await collection(guild.collection('awards'))
  check('Loot awards', awards, awardDeletionBlock)
  const requests = await collection(guild.collection('characterRequests'))
  check('Character requests', requests, requestDeletionBlock)
  for (const definition of standingDefinitions) {
    const assignment = await tx.get(guild.collection(definition.collection).doc(characterId))
    if (assignment.exists) blocked('Standing team assignment', 'referenced')
  }

  const raids = await collection(guild.collection('raids'), maxRaids)
  for (const raid of raids) {
    const raidReason = raidDeletionBlock(raid.data())
    if (raidReason) blocked('A raid record', raidReason)
    const plan = await tx.get(raid.ref.collection('planning').doc('working'))
    if (plan.exists) {
      for (const candidateId of raidCharacterIds) {
        const reason = planningDeletionBlock(plan.data(), candidateId)
        if (reason) blocked('A scheduled raid roster', reason)
      }
    }
    const signups = await collection(raid.ref.collection('signups'))
    for (const candidateId of raidCharacterIds) {
      for (const signup of signups) {
        const reason = signupDeletionBlock(signup.data(), candidateId)
        if (reason) blocked('Raid signups', reason)
      }
    }
    const root = raid.ref.collection('snapshots').doc('start')
    const manifest = await tx.get(root)
    const records = {}
    for (const key of ['characters', 'accounts', 'lineups']) {
      records[key] = (await collection(root.collection(key))).map((entry) => ({ id: entry.id, data: entry.data() }))
    }
    for (const candidateId of raidCharacterIds) {
      const reason = snapshotDeletionBlock(manifest.data(), records, candidateId)
      if (reason) blocked('A raid-start snapshot', reason)
    }
  }
}
