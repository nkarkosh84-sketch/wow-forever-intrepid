import { FieldValue } from 'firebase-admin/firestore'
import { HttpsError } from 'firebase-functions/v2/https'
import { id, input, membership } from './access.js'
import { isTeamEligible } from './readiness.js'
import { assertRosterDependencyWriteAllowed } from './rosterDeletionFreeze.js'
import { extraTeamsFromDocument, standingDefinitions } from './teamDefinitions.js'

export { standingDefinitions } from './teamDefinitions.js'

export async function changeStandingTeam(db, request) {
  const data = input(request, ['guildId', 'size', 'characterId', 'team'])
  id(data.characterId)
  const definition = standingDefinitions.find((entry) => entry.size === data.size)
  if (!definition || (data.team !== null && typeof data.team !== 'string')) throw new HttpsError('invalid-argument', 'Choose a standing team of the selected size.')
  const guild = db.collection('guilds').doc(data.guildId)
  const ref = guild.collection(definition.collection).doc(data.characterId)
  await db.runTransaction(async (tx) => {
    const member = await membership(tx, guild, data.uid)
    if (!['Guild Leader', 'Raid Leader'].includes(member.role)) throw new HttpsError('permission-denied', 'Only Guild and Raid Leaders can edit standing teams.')
    if (data.team !== null) await assertRosterDependencyWriteAllowed(tx, guild, data.characterId)
    const [roster, assignments, readiness, extraDocument] = await Promise.all([
      tx.get(guild.collection('roster')), tx.get(guild.collection(definition.collection)), tx.get(guild.collection('characterReadiness').doc(data.characterId)), tx.get(guild.collection('settings').doc('extraTeams')),
    ])
    if (data.team === null) { tx.delete(ref); return }
    let extra
    try { extra = extraTeamsFromDocument(extraDocument.data()) } catch (error) {
      throw new HttpsError('failed-precondition', `Saved raid teams are invalid: ${error.message}`)
    }
    if (!definition.teams.includes(data.team) && !extra.some((team) => team.size === data.size && team.key === data.team)) {
      throw new HttpsError('invalid-argument', 'Choose a standing team of the selected size.')
    }
    const lock = guild.collection('standingTeamLocks').doc(`${data.size}_${data.team}`)
    await tx.get(lock)
    const characters = roster.docs.map((entry) => ({ ...entry.data(), id: entry.id }))
    const character = characters.find((entry) => entry.id === data.characterId)
    if (!character || !isTeamEligible(readiness.data())) throw new HttpsError('failed-precondition', 'Characters must have a saved, valid checklist with Reached level 60 checked to be added or moved. Existing assignments may be removed.')
    const peers = assignments.docs.filter((entry) => entry.id !== data.characterId && entry.data().team === data.team)
    const identity = (entry) => entry.mainId && characters.some((main) => main.id === entry.mainId && !main.mainId) ? entry.mainId : entry.id
    if (peers.some((entry) => {
      const peer = characters.find((candidate) => candidate.id === entry.id)
      return peer && identity(peer) === identity(character)
    })) throw new HttpsError('failed-precondition', 'Another character belonging to this player is already on that team.')
    tx.set(ref, { team: data.team })
    tx.set(lock, { updatedAt: FieldValue.serverTimestamp() })
  })
  return { saved: true }
}
