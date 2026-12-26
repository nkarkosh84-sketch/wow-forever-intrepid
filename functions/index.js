import { initializeApp } from 'firebase-admin/app'
import { getFirestore } from 'firebase-admin/firestore'
import { HttpsError, onCall } from 'firebase-functions/v2/https'
import { onDocumentWritten } from 'firebase-functions/v2/firestore'
import { onSchedule } from 'firebase-functions/v2/scheduler'
import { addAbsence, removeAbsence, updateAbsence, saveResponse, synchronizeGuild, synchronizeMember, synchronizeRaid } from './raids.js'
import { submitCharacterRequest as submitCharacterChange, resolveCharacterRequest as resolveCharacterChange } from './characters.js'
import { changePlacement, createScheduledRaid as createRaid, initializePlanning, synchronizeOpenPlanning, synchronizePlanning, synchronizePlanningGuild } from './raidPlanning.js'
import { runRaidStartSnapshotSweep, sweepRunAt } from './raidStartSnapshot.js'
import { changeStandingTeam } from './standingTeams.js'
import { deleteRosterCharacter as deleteCharacter } from './rosterDeletion.js'
import { recoverDeletionFreeze } from './rosterDeletionFreeze.js'
import { createExtraTeam, editExtraTeam } from './teamDefinitions.js'

initializeApp()
const db = getFirestore()
const options = { region: 'us-central1', maxInstances: 5 }

export const createScheduledRaid = onCall(options, (request) => createRaid(db, request))
export const changeStandingTeamAssignment = onCall(options, (request) => changeStandingTeam(db, request))
export const addRaidTeam = onCall(options, (request) => createExtraTeam(db, request))
export const editRaidTeam = onCall(options, (request) => editExtraTeam(db, request))
export const initializeScheduledRoster = onCall(options, (request) => initializePlanning(db, request))
export const changeScheduledPlacement = onCall(options, (request) => changePlacement(db, request))
export const submitCharacterRequest = onCall(options, (request) => submitCharacterChange(db, request))
export const resolveCharacterRequest = onCall(options, (request) => resolveCharacterChange(db, request))
export const deleteRosterCharacter = onCall({ ...options, timeoutSeconds: 360 }, async (request) => {
  try {
    return await deleteCharacter(db, request)
  } catch (error) {
    if (error instanceof AggregateError) throw new HttpsError('internal', 'Deletion failed and its freeze could not be released. A Guild Leader can recover a stalled freeze after ten minutes in deletion history.')
    throw error
  }
})
export const recoverRosterDeletionFreeze = onCall(options, (request) => recoverDeletionFreeze(db, request))
export const saveRaidResponse = onCall(options, (request) => saveResponse(db, request))
export const addUnavailableDates = onCall(options, (request) => addAbsence(db, request))
export const removeUnavailableDates = onCall(options, (request) => removeAbsence(db, request))
export const updateUnavailableDates = onCall(options, (request) => updateAbsence(db, request))
export const synchronizeRaidAbsences = onCall({ ...options, timeoutSeconds: 540 }, (request) => synchronizeGuild(db, request))
// RAID-014: every five minutes, so each raid is captured a few minutes after its own start. The timeout is shorter than the interval, a failed run waits for the next
// one instead of retrying, and the time zone is UTC so daylight-saving changes cannot skip or repeat runs. Each run works from its scheduled time (sweepRunAt).
// Overlapping runs are still safe: every write is idempotent.
export const captureRaidStartSnapshots = onSchedule({
  ...options, schedule: '*/5 * * * *', timeZone: 'Etc/UTC', timeoutSeconds: 240, retryCount: 0,
}, (event) => runRaidStartSnapshotSweep(db, sweepRunAt(event.scheduleTime)))
export const synchronizeScheduledRaid = onDocumentWritten({
  ...options, document: 'guilds/{guildId}/raids/{raidId}', retry: true,
}, async (event) => {
  const before = event.data?.before.data()
  const after = event.data?.after.data()
  if (!after || (before && before.date === after.date && before.status === after.status && before.size === after.size
    && JSON.stringify(before.zones) === JSON.stringify(after.zones) && before.startsAt?.isEqual(after.startsAt))) return
  await synchronizeRaid(db, event.params.guildId, event.params.raidId)
  await synchronizePlanning(db, event.params.guildId, event.params.raidId)
})

export const synchronizeLinkedMember = onDocumentWritten({
  ...options, document: 'guilds/{guildId}/members/{uid}', retry: true,
}, async (event) => {
  const before = event.data?.before.data()
  const after = event.data?.after.data()
  if (!after?.playerId || before?.playerId === after.playerId) return
  await synchronizeMember(db, event.params.guildId, event.params.uid)
})

export const synchronizeRaidInvitationsFromReadiness = onDocumentWritten({
  ...options, document: 'guilds/{guildId}/characterReadiness/{characterId}', retry: true,
}, (event) => synchronizePlanningGuild(db, event.params.guildId))

export const synchronizeRaidInvitationsFromRoster = onDocumentWritten({
  ...options, document: 'guilds/{guildId}/roster/{characterId}', retry: true,
}, (event) => synchronizePlanningGuild(db, event.params.guildId))

export const synchronizeRaidInvitationsFromMembership = onDocumentWritten({
  ...options, document: 'guilds/{guildId}/members/{uid}', retry: true,
}, (event) => synchronizePlanningGuild(db, event.params.guildId))

export const synchronizeRaidInvitationsFromStanding10 = onDocumentWritten({
  ...options, document: 'guilds/{guildId}/teamAssignments/{characterId}', retry: true,
}, (event) => synchronizePlanningGuild(db, event.params.guildId))

export const synchronizeRaidInvitationsFromStanding20 = onDocumentWritten({
  ...options, document: 'guilds/{guildId}/teamAssignments20/{characterId}', retry: true,
}, (event) => synchronizePlanningGuild(db, event.params.guildId))

export const synchronizeRaidInvitationsFromStanding40 = onDocumentWritten({
  ...options, document: 'guilds/{guildId}/teamAssignments40/{characterId}', retry: true,
}, (event) => synchronizePlanningGuild(db, event.params.guildId))

export const synchronizeRaidTeams = onDocumentWritten({
  ...options, document: 'guilds/{guildId}/settings/extraTeams', retry: true,
}, (event) => synchronizePlanningGuild(db, event.params.guildId))

export const reconcileOpenRaidInvitations = onSchedule({
  ...options, schedule: '*/5 * * * *', timeZone: 'Etc/UTC', timeoutSeconds: 240, retryCount: 0,
}, () => synchronizeOpenPlanning(db))
