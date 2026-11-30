import { describe, test } from 'node:test'
import { deleteDoc, getDoc, getDocs, serverTimestamp, setDoc, updateDoc, writeBatch } from 'firebase/firestore'
import { PLAYER_1, PLAYER_2, UID, rosterDoc } from './support/fixtures.ts'
import { updateMembershipAccessBatch } from './support/client.ts'
import { clean, createAward, createManualAward, createPriority, deletePriority, describeChange, editAward, editPriority, entry, entryId, newPriorityDoc } from './support/audit.ts'
import { asAdmin, dbFor, expectAllowed, expectDenied, guildCollection, guildDoc, setUpGuildEmulator } from './support/harness.ts'

setUpGuildEmulator()

const guard = (deletedIds: string[] = ['deleted-character']) => asAdmin((db) =>
  setDoc(guildDoc(db, 'settings/rosterDeletionGuard'), { deletedIds }))
const priority = (rankedPlayers: string[], rankedIds?: unknown) =>
  newPriorityDoc({ rankedPlayers, ...(rankedIds === undefined ? {} : { rankedIds }) })
const makePriority = (fields: Record<string, unknown>) =>
  createPriority(dbFor('guildLeader'), 'guildLeader', { fields })

describe('roster deletion guard', () => {
  test('clients cannot create, modify or delete the guard', async () => {
    const ref = guildDoc(dbFor('guildLeader'), 'settings/rosterDeletionGuard')
    await expectDenied(setDoc(ref, { deletedIds: [] }))
    await guard()
    await expectDenied(updateDoc(ref, { deletedIds: [] }))
    await expectDenied(deleteDoc(ref))
  })

  test('a server-owned freeze blocks all priority and award mutations until it is released', async () => {
    const ref = guildDoc(dbFor('guildLeader'), 'settings/rosterDeletionGuard')
    await asAdmin((db) => setDoc(guildDoc(db, 'settings/rosterDeletionGuard'), { deletedIds: [], state: 'frozen' }))
    const db = dbFor('guildLeader')
    await expectDenied(makePriority(priority(['Former'])))
    await expectDenied(makePriority(priority(['Current'], [PLAYER_1])))
    await expectDenied(editPriority(db, 'guildLeader', { changes: { councilNote: 'Updated note' } }))
    await expectDenied(deletePriority(db, 'guildLeader'))
    await expectDenied(createAward(db, 'guildLeader'))
    await expectDenied(createManualAward(db, 'guildLeader'))
    await expectDenied(editAward(db, 'guildLeader'))
    await expectDenied(updateDoc(ref, { state: 'active' }))
    await asAdmin((admin) => updateDoc(guildDoc(admin, 'settings/rosterDeletionGuard'), { state: 'active' }))
    await expectAllowed(makePriority(priority(['Current'], [PLAYER_1])))
    await expectAllowed(createManualAward(db, 'guildLeader'))
  })

  test('a malformed freeze state fails closed rather than permitting loot writes', async () => {
    await asAdmin((db) => setDoc(guildDoc(db, 'settings/rosterDeletionGuard'), { deletedIds: [], state: 'unknown' }))
    await expectDenied(makePriority(priority(['Current'], [PLAYER_1])))
    await expectDenied(createManualAward(dbFor('guildLeader'), 'guildLeader'))
  })

  test('a priority batch prepared before a freeze cannot commit after it begins', async () => {
    const db = dbFor('guildLeader')
    const fields = priority(['Former'], [PLAYER_1])
    const batch = writeBatch(db)
    batch.set(guildDoc(db, 'lootPriorities/prepared'), { ...fields, rev: 1, updatedBy: UID.guildLeader, updatedAt: serverTimestamp() })
    batch.set(guildDoc(db, `auditLog/${entryId('priority', 'prepared', 1)}`), clean(entry('guildLeader', 'priority', 'prepared', 1, { action: 'create', item: fields.item, ...describeChange(undefined, fields) })))
    await asAdmin((admin) => setDoc(guildDoc(admin, 'settings/rosterDeletionGuard'), { deletedIds: [], state: 'frozen' }))
    await expectDenied(batch.commit())
    await expectAllowed(getDoc(guildDoc(db, `roster/${PLAYER_1}`)))
  })

  test('a freeze blocks direct standing assignments, including a batch prepared before it', async () => {
    const db = dbFor('guildLeader')
    const assignment = guildDoc(db, `teamAssignments/${PLAYER_2}`)
    const batch = writeBatch(db)
    batch.set(assignment, { team: 'blue' })
    await asAdmin((admin) => setDoc(guildDoc(admin, 'settings/rosterDeletionGuard'), { deletedIds: [], state: 'frozen' }))
    await expectDenied(batch.commit())
    await expectDenied(setDoc(assignment, { team: 'blue' }))
    await asAdmin((admin) => updateDoc(guildDoc(admin, 'settings/rosterDeletionGuard'), { state: 'unknown' }))
    await expectDenied(setDoc(assignment, { team: 'blue' }))
    await asAdmin((admin) => updateDoc(guildDoc(admin, 'settings/rosterDeletionGuard'), { state: 'active' }))
    await expectAllowed(setDoc(assignment, { team: 'blue' }))
    await asAdmin((admin) => updateDoc(guildDoc(admin, 'settings/rosterDeletionGuard'), { state: 'frozen' }))
    await expectDenied(updateDoc(assignment, { team: 'red' }))
    await expectAllowed(deleteDoc(assignment))
  })

  test('a freeze blocks roster creates, updates and prepared link changes', async () => {
    const db = dbFor('guildLeader')
    const batch = writeBatch(db)
    batch.update(guildDoc(db, `roster/${PLAYER_2}`), { mainId: PLAYER_1 })
    await asAdmin((admin) => setDoc(guildDoc(admin, 'settings/rosterDeletionGuard'), { deletedIds: [], state: 'frozen' }))
    await expectDenied(batch.commit())
    await expectDenied(setDoc(guildDoc(db, 'roster/new-character'), rosterDoc('new')))
    await expectDenied(updateDoc(guildDoc(db, `roster/${PLAYER_2}`), { mainId: PLAYER_1 }))
    await asAdmin((admin) => updateDoc(guildDoc(admin, 'settings/rosterDeletionGuard'), { state: 'active' }))
    await expectAllowed(updateDoc(guildDoc(db, `roster/${PLAYER_2}`), { mainId: PLAYER_1 }))
  })

  test('a prepared reciprocal account link cannot commit during a freeze', async () => {
    const db = dbFor('guildLeader')
    const batch = updateMembershipAccessBatch(db, UID.member, 'Member', null, PLAYER_1)
    await asAdmin((admin) => setDoc(guildDoc(admin, 'settings/rosterDeletionGuard'), { deletedIds: [], state: 'frozen' }))
    await expectDenied(batch.commit())
    await asAdmin((admin) => updateDoc(guildDoc(admin, 'settings/rosterDeletionGuard'), { state: 'active' }))
    await expectAllowed(updateMembershipAccessBatch(db, UID.member, 'Member', null, PLAYER_1).commit())
  })

  test('only Guild Leaders can read deletion history, and no client can change it', async () => {
    await asAdmin((db) => setDoc(guildDoc(db, 'rosterDeletionLog/event'), { name: 'Invented', deletedBy: UID.guildLeader }))
    const leader = dbFor('guildLeader')
    const entryRef = guildDoc(leader, 'rosterDeletionLog/event')
    await expectAllowed(getDoc(entryRef))
    await expectAllowed(getDocs(guildCollection(leader, 'rosterDeletionLog')))
    for (const role of ['raidLeader', 'member', 'stranger', 'otherGuildLeader', 'anonymous'] as const) {
      await expectDenied(getDoc(guildDoc(dbFor(role), 'rosterDeletionLog/event')))
      await expectDenied(getDocs(guildCollection(dbFor(role), 'rosterDeletionLog')))
    }
    await expectDenied(setDoc(guildDoc(leader, 'rosterDeletionLog/new'), { name: 'Invented' }))
    await expectDenied(updateDoc(entryRef, { name: 'Changed' }))
    await expectDenied(deleteDoc(entryRef))
  })

  test('allows new stable-id candidates and notes, but refuses deleted IDs and ambiguous names', async () => {
    await guard()
    await expectDenied(makePriority(priority(['Former'], ['deleted-character'])))
    await expectDenied(makePriority(priority(['Former'])))
    await expectDenied(makePriority(priority(['Former'], [42])))
    await expectAllowed(makePriority(priority(['Current', 'Note', 'Done'], [PLAYER_1, '', '!'])))
  })

  test('allows unrelated edits to legacy priorities but not new ambiguous candidates', async () => {
    await guard()
    await expectAllowed(editPriority(dbFor('guildLeader'), 'guildLeader', { changes: { councilNote: 'Updated note' } }))
    await expectDenied(editPriority(dbFor('guildLeader'), 'guildLeader', { rev: 2, changes: { rankedPlayers: ['Unknown'] } }))
  })

  test('checks every candidate on the maximum-length list', async () => {
    await guard()
    const names = Array.from({ length: 60 }, () => 'Candidate')
    const ids = Array.from({ length: 60 }, () => PLAYER_1)
    await expectDenied(makePriority(priority(names, [...ids.slice(0, 59), 42])))
    await expectDenied(makePriority(priority(names, [...ids.slice(0, 59), 'deleted-character'])))
    await expectAllowed(makePriority(priority(names, ids)))
  })

  test('ten maximum-length priority writes fit in an audited batch', async () => {
    await guard()
    const db = dbFor('guildLeader')
    const batch = writeBatch(db)
    const fields = priority(Array(60).fill('Candidate'), Array(60).fill(PLAYER_1))
    for (let index = 0; index < 10; index++) {
      const id = `guarded-${index}`
      batch.set(guildDoc(db, `lootPriorities/${id}`), { ...fields, rev: 1, updatedBy: UID.guildLeader, updatedAt: serverTimestamp() })
      batch.set(guildDoc(db, `auditLog/${entryId('priority', id, 1)}`), clean(entry('guildLeader', 'priority', id, 1, { action: 'create', item: fields.item, ...describeChange(undefined, fields) })))
    }
    await expectAllowed(batch.commit())
  })

  test('prevents new name-only priority awards after deletion', async () => {
    await guard()
    await expectDenied(createAward(dbFor('guildLeader'), 'guildLeader'))
  })

  test('prevents recreation, orphaned alts and team placements for deleted characters', async () => {
    await guard()
    const db = dbFor('guildLeader')
    await expectDenied(setDoc(guildDoc(db, 'roster/deleted-character'), rosterDoc('deleted')))
    await expectDenied(setDoc(guildDoc(db, 'roster/alt-new'), rosterDoc('alt', { mainId: 'deleted-character' })))
    await expectDenied(setDoc(guildDoc(db, 'teamAssignments/deleted-character'), { team: 'blue' }))
    await expectAllowed(setDoc(guildDoc(db, 'teamAssignments/player-2'), { team: 'blue' }))
    await expectAllowed(updateDoc(guildDoc(db, `roster/${PLAYER_2}`), { mainId: PLAYER_1 }))
  })
})
