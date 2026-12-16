// These checks inspect raw Firestore documents, not the UI's tolerant normalizers:
// dropped or ambiguous data must never be treated as evidence that deletion is safe.
const validId = (id) => typeof id === 'string' && id.length > 0 && id.length <= 1500
  && id !== '!' && id !== '.' && id !== '..' && !id.includes('/')
const stringList = (value) => Array.isArray(value) && value.every((item) => typeof item === 'string')
const object = (value) => value !== null && typeof value === 'object' && !Array.isArray(value)

function candidateReferences(names, ids, characterId) {
  if (!stringList(names)) return 'unreadable'
  if (names.length === 0 && ids === undefined) return null
  if (!stringList(ids) || ids.length !== names.length) return 'ambiguous'
  if (ids.some((id) => id !== '' && id !== '!' && !validId(id))) return 'unreadable'
  return ids.includes(characterId) ? 'referenced' : null
}

export function priorityDeletionBlock(priority, characterId) {
  if (!priority || typeof priority !== 'object' || Array.isArray(priority) || !validId(characterId)) return 'unreadable'
  return candidateReferences(priority.rankedPlayers, priority.rankedIds, characterId)
}

export function awardDeletionBlock(award, characterId) {
  if (!award || typeof award !== 'object' || Array.isArray(award) || !validId(characterId)) return 'unreadable'
  if (!validId(award.recipientId)) return award.recipientId == null || award.recipientId === '' ? 'ambiguous' : 'unreadable'
  if (award.recipientId === characterId) return 'referenced'
  const hasSnapshot = Object.hasOwn(award, 'prioritySnapshot')
  const hasSnapshotIds = Object.hasOwn(award, 'prioritySnapshotIds')
  if (!hasSnapshot && !hasSnapshotIds && !Object.hasOwn(award, 'priorityId')) return null
  if (!hasSnapshot) return 'unreadable'
  return candidateReferences(award.prioritySnapshot, award.prioritySnapshotIds, characterId)
}

// Historical records remain immutable. A malformed record is not proof that it is unrelated.
export function raidDeletionBlock(raid) {
  const fields = ['date', 'name', 'size', 'createdBy', 'createdAt', 'rev', 'updatedBy', 'updatedAt', 'status', 'cancelReason', 'description', 'time', 'zones', 'startsAt']
  if (!object(raid) || Object.keys(raid).some((key) => !fields.includes(key))) return 'unreadable'
  return null
}

export function planningDeletionBlock(plan, characterId) {
  if (!object(plan) || !validId(characterId) || plan.schemaVersion !== 1
    || !Array.isArray(plan.lineups) || !Array.isArray(plan.invitations)) return 'unreadable'
  for (const invitation of plan.invitations) {
    if (!object(invitation) || !validId(invitation.mainId) || !validId(invitation.uid)) return 'unreadable'
    if (invitation.mainId === characterId) return 'referenced'
  }
  for (const lineup of plan.lineups) {
    const block = snapshotLineupDeletionBlock(lineup, characterId)
    if (block) return block
  }
  return null
}

export function signupDeletionBlock(signup, characterId) {
  if (!object(signup) || !validId(characterId) || !validId(signup.characterId)) return 'unreadable'
  return signup.characterId === characterId ? 'referenced' : null
}

export function requestDeletionBlock(request, characterId) {
  if (!object(request) || !validId(characterId) || !['pending', 'approved', 'rejected', 'withdrawn'].includes(request.status)) return 'unreadable'
  if (request.status !== 'pending') return null
  if (!['create-main', 'create-alt', 'link-alt', 'rename', 'change-spec', 'promote-main'].includes(request.kind)
    || !validId(request.characterId) || !validId(request.mainId)) return 'unreadable'
  return request.characterId === characterId || request.mainId === characterId ? 'referenced' : null
}

export function snapshotAccountDeletionBlock(account, characterId) {
  if (!object(account) || !validId(characterId) || !Object.hasOwn(account, 'invitationMainId')
    || !Object.hasOwn(account, 'signup') || (account.invitationMainId !== null && !validId(account.invitationMainId))) return 'unreadable'
  if (account.invitationMainId === characterId) return 'referenced'
  if (account.signup !== null) return signupDeletionBlock(account.signup, characterId)
  return null
}

export function snapshotLineupDeletionBlock(lineup, characterId) {
  if (!object(lineup) || !validId(characterId) || !Array.isArray(lineup.teams) || !stringList(lineup.bench)
    || lineup.bench.some((id) => !validId(id))) return 'unreadable'
  if (lineup.bench.includes(characterId)) return 'referenced'
  for (const team of lineup.teams) {
    if (!object(team) || !stringList(team.characterIds) || team.characterIds.some((id) => !validId(id))
      || (team.overflowCharacterIds !== undefined && (!stringList(team.overflowCharacterIds) || team.overflowCharacterIds.some((id) => !validId(id))))) return 'unreadable'
    if (team.characterIds.includes(characterId) || (team.overflowCharacterIds ?? []).includes(characterId)) return 'referenced'
  }
  return null
}

export function snapshotCharacterDeletionBlock(character, documentId, characterId) {
  if (!object(character) || !validId(documentId) || !validId(characterId)
    || character.id !== documentId || !Object.hasOwn(character, 'mainId')
    || (character.mainId !== null && !validId(character.mainId))) return 'unreadable'
  return documentId === characterId || character.mainId === characterId ? 'referenced' : null
}

export function snapshotManifestDeletionBlock(manifest) {
  if (manifest === undefined) return null
  if (!object(manifest) || manifest.schemaVersion !== 1) return 'unreadable'
  if (manifest.status === 'capturing' || manifest.status === 'failed') return 'capture-unresolved'
  if (manifest.status !== 'complete') return 'unreadable'
  const counts = manifest.counts
  if (!object(counts) || !['characters', 'accounts', 'lineups'].every((key) => Number.isSafeInteger(counts[key]) && counts[key] >= 0)) return 'unreadable'
  return null
}

export function snapshotDeletionBlock(manifest, records, characterId) {
  if (!validId(characterId) || !object(records)
    || !['characters', 'accounts', 'lineups'].every((key) => Array.isArray(records[key]))) return 'unreadable'
  const manifestBlock = snapshotManifestDeletionBlock(manifest)
  if (manifestBlock) return manifestBlock
  for (const key of ['characters', 'accounts', 'lineups']) {
    const entries = records[key]
    if (entries.length !== (manifest === undefined ? 0 : manifest.counts[key])
      || entries.some((entry) => !object(entry) || !validId(entry.id))
      || new Set(entries.map((entry) => entry.id)).size !== entries.length) return 'unreadable'
    for (const entry of entries) {
      const block = key === 'characters' ? snapshotCharacterDeletionBlock(entry.data, entry.id, characterId)
        : key === 'accounts' ? snapshotAccountDeletionBlock(entry.data, characterId)
          : snapshotLineupDeletionBlock(entry.data, characterId)
      if (block) return block
    }
  }
  return null
}
