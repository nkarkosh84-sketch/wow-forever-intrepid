import assert from 'node:assert/strict'
import { after, beforeEach, describe, test } from 'node:test'
import { randomUUID } from 'node:crypto'
import { deleteApp, initializeApp } from 'firebase-admin/app'
import { getFirestore, Timestamp } from 'firebase-admin/firestore'
import { deleteRosterCharacter } from './rosterDeletion.js'
import { acquireDeletionFreeze, recoverDeletionFreeze, recoveryDelayMillis, releaseDeletionFreeze } from './rosterDeletionFreeze.js'
import { changeStandingTeam } from './standingTeams.js'
import { readinessChecks } from '../src/shared/members/readiness.ts'
import { submitCharacterRequest } from './characters.js'
import { saveResponse } from './raids.js'
import { startInstant } from './raidPlanning.js'

const host = process.env.FIRESTORE_EMULATOR_HOST
if (!host || !/^(127\.0\.0\.1|localhost):\d+$/.test(host)) throw new Error('Server tests require a local Firestore emulator.')
const app = initializeApp({ projectId: 'demo-intrepid' }, 'roster-deletion-server-tests')
const db = getFirestore(app)
let guild
const ref = (path) => db.doc(`${guild.path}/${path}`)
const request = (changes = {}, uid = 'leader') => ({
  auth: uid ? { uid } : undefined,
  data: { guildId: guild.id, characterId: 'main', expectedName: 'Invented Main', expectedSurname: 'Example', expectedClassName: 'Mage', expectedSpecialization: 'Frost', expectedRole: 'Ranged', expectedMainId: null, expectedLinkedUid: 'member', expectedAltIds: ['alt'], ...changes },
})
const remove = (changes, uid) => deleteRosterCharacter(db, request(changes, uid))
const rejected = (operation, code) => assert.rejects(operation, (error) => error.code === code)
const ready = { schemaVersion: 1, ready: true, checklist: Object.fromEntries(readinessChecks.map(({ key }) => [key, true])), updatedBy: 'member', updatedAt: Timestamp.fromMillis(10) }
const assign = (size, team, characterId = 'main') => changeStandingTeam(db, {
  auth: { uid: 'leader' }, data: { guildId: guild.id, size, team, characterId },
})

function deferred() {
  let resolve
  const promise = new Promise((done) => { resolve = done })
  return { promise, resolve }
}

function interceptGuardRead(transactionNumber, hook) {
  let count = 0
  return {
    collection: db.collection.bind(db),
    runTransaction: (callback, ...options) => {
      count += 1
      if (count !== transactionNumber) return db.runTransaction(callback, ...options)
      return db.runTransaction((tx) => callback(new Proxy(tx, {
        get(target, property) {
          if (property === 'get') return async (query) => {
            if (query.path === ref('settings/rosterDeletionGuard').path) return hook(() => target.get(query))
            return target.get(query)
          }
          const value = Reflect.get(target, property, target)
          return typeof value === 'function' ? value.bind(target) : value
        },
      })), ...options)
    },
  }
}

beforeEach(async () => {
  guild = db.collection('guilds').doc(`roster-deletion-${randomUUID()}`)
  const batch = db.batch()
  batch.set(ref('members/leader'), { role: 'Guild Leader' })
  batch.set(ref('members/raid-leader'), { role: 'Raid Leader' })
  batch.set(ref('members/member'), { role: 'Member', playerId: 'main', displayName: 'Invented Member' })
  batch.set(ref('roster/main'), { name: 'Invented Main', surname: 'Example', className: 'Mage', specialization: 'Frost', role: 'Ranged', linkedUid: 'member' })
  batch.set(ref('roster/alt'), { name: 'Invented Alt', mainId: 'main' })
  await batch.commit()
})
after(() => deleteApp(app))

describe('roster deletion operation', () => {
  for (const [uid, code] of [[null, 'unauthenticated'], ['member', 'permission-denied'], ['raid-leader', 'permission-denied'], ['outsider', 'permission-denied']]) {
    test(`rejects ${uid ?? 'anonymous'} deletion`, async () => {
      await rejected(remove({}, uid), code)
      assert.equal((await ref('roster/main').get()).exists, true)
      assert.equal((await guild.collection('rosterDeletionLog').get()).size, 0)
    })
  }

  test('atomically unlinks the account, detaches alts, guards the ID and records the deletion', async () => {
    await ref('characterReadiness/main').set({ ready: false })
    assert.deepEqual(await remove(), { deleted: true })
    assert.equal((await ref('roster/main').get()).exists, false)
    assert.deepEqual((await ref('roster/alt').get()).data(), { name: 'Invented Alt' })
    assert.deepEqual((await ref('members/member').get()).data(), { role: 'Member', playerId: null, displayName: 'Invented Member' })
    assert.deepEqual((await ref('settings/rosterDeletionGuard').get()).data(), { deletedIds: ['main'] })
    assert.deepEqual((await ref('characterReadiness/main').get()).data(), { ready: false })
    const log = await guild.collection('rosterDeletionLog').get()
    assert.equal(log.size, 1)
    const entry = log.docs[0].data()
    assert.ok(entry.deletedAt instanceof Timestamp)
    assert.deepEqual({ ...entry, deletedAt: null }, {
      characterId: 'main', name: 'Invented Main', surname: 'Example', className: 'Mage',
      specialization: 'Frost', role: 'Ranged', mainId: null, linkedUid: 'member', detachedAltIds: ['alt'], deletedBy: 'leader', deletedAt: null,
    })
  })

  test('deletes an unlinked alt without changing its main or account', async () => {
    await ref('roster/alt').set({ name: 'Invented Alt', className: 'Mage', specialization: 'Frost', role: 'Ranged', mainId: 'main' })
    await remove({ characterId: 'alt', expectedName: 'Invented Alt', expectedSurname: '', expectedMainId: 'main', expectedLinkedUid: null, expectedAltIds: [] })
    assert.equal((await ref('roster/alt').get()).exists, false)
    assert.equal((await ref('roster/main').get()).data().linkedUid, 'member')
    assert.equal((await ref('members/member').get()).data().playerId, 'main')
    const log = await guild.collection('rosterDeletionLog').get()
    assert.equal(log.docs[0].data().mainId, 'main')
  })

  test('refuses stale confirmation without changing any documents', async () => {
    await ref('roster/alt-two').set({ name: 'Invented Other Alt', mainId: 'main' })
    await rejected(remove(), 'aborted')
    assert.equal((await ref('roster/main').get()).exists, true)
    assert.equal((await ref('settings/rosterDeletionGuard').get()).exists, false)
    assert.equal((await guild.collection('rosterDeletionLog').get()).size, 0)
    assert.equal((await ref('members/member').get()).data().playerId, 'main')
  })

  test('refuses a changed surname after confirmation', async () => {
    await ref('roster/main').update({ surname: 'New Example' })
    await rejected(remove(), 'aborted')
    assert.equal((await ref('roster/main').get()).exists, true)
    assert.equal((await guild.collection('rosterDeletionLog').get()).size, 0)
  })

  for (const [field, value] of [['className', 'Warrior'], ['specialization', 'Fire'], ['role', 'Healer'], ['mainId', 'different']]) {
    test(`refuses a changed ${field} after confirmation`, async () => {
      await ref('roster/main').update({ [field]: value })
      await rejected(remove(), 'aborted')
      assert.equal((await ref('roster/main').get()).exists, true)
      assert.equal((await guild.collection('rosterDeletionLog').get()).size, 0)
    })
  }

  test('refuses inconsistent reciprocal links and malformed deletion guards', async () => {
    await ref('members/member').update({ playerId: null })
    await rejected(remove(), 'failed-precondition')
    await ref('members/member').update({ playerId: 'main' })
    await ref('settings/rosterDeletionGuard').set({ deletedIds: ['duplicate', 'duplicate'] })
    await rejected(remove(), 'failed-precondition')
    assert.equal((await ref('roster/main').get()).exists, true)
    assert.equal((await guild.collection('rosterDeletionLog').get()).size, 0)
  })

  test('never clears a frozen or malformed deletion guard', async () => {
    for (const state of ['frozen', 'unexpected', null]) {
      await ref('settings/rosterDeletionGuard').set({ deletedIds: [], state })
      await rejected(remove(), 'failed-precondition')
      assert.equal((await ref('settings/rosterDeletionGuard').get()).data().state, state)
      assert.equal((await ref('roster/main').get()).exists, true)
      assert.equal((await guild.collection('rosterDeletionLog').get()).size, 0)
    }
  })

  test('refuses references and leaves links, audit and guard unchanged', async () => {
    await ref('lootPriorities/priority').set({ rankedPlayers: ['Invented'], rankedIds: ['main'] })
    await rejected(remove(), 'failed-precondition')
    assert.equal((await ref('roster/main').get()).exists, true)
    assert.equal((await ref('roster/alt').get()).data().mainId, 'main')
    assert.equal((await ref('members/member').get()).data().playerId, 'main')
    assert.equal((await ref('settings/rosterDeletionGuard').get()).exists, false)
    assert.equal((await guild.collection('rosterDeletionLog').get()).size, 0)
  })

  test('a blocked deletion preserves an existing deleted-ID guard', async () => {
    await ref('settings/rosterDeletionGuard').set({ deletedIds: ['previous'] })
    await ref('lootPriorities/priority').set({ rankedPlayers: ['Invented'], rankedIds: ['main'] })
    await rejected(remove(), 'failed-precondition')
    assert.deepEqual((await ref('settings/rosterDeletionGuard').get()).data(), { deletedIds: ['previous'] })
    assert.equal((await ref('roster/main').get()).exists, true)
  })

  for (const [size, team, collection] of [[10, 'blue', 'teamAssignments'], [20, 'green', 'teamAssignments20'], [40, 'brown', 'teamAssignments40']]) {
    test(`standing ${size}-player assignments pause during deletion and cannot resurrect deleted characters`, async () => {
      await ref('characterReadiness/main').set(ready)
      const token = await acquireDeletionFreeze(db, guild, 'leader')
      await rejected(assign(size, team), 'failed-precondition')
      assert.equal((await ref(`${collection}/main`).get()).exists, false)
      await releaseDeletionFreeze(db, guild, token)
      await assign(size, team)
      await rejected(remove(), 'failed-precondition')
      await assign(size, null)
      await remove()
      await rejected(assign(size, team), 'failed-precondition')
      assert.equal((await ref(`${collection}/main`).get()).exists, false)
    })
  }

  test('a concurrent standing assignment and deletion never leave a dangling assignment', async () => {
    await ref('characterReadiness/main').set(ready)
    const results = await Promise.allSettled([remove(), assign(20, 'green')])
    assert.equal(results.filter((result) => result.status === 'fulfilled').length, 1)
    const character = await ref('roster/main').get()
    const assignment = await ref('teamAssignments20/main').get()
    assert.ok(character.exists || !assignment.exists)
    if (!character.exists) assert.equal((await guild.collection('rosterDeletionLog').get()).size, 1)
  })

  test('a concurrent character request and deletion never leave a pending request for a deleted character', async () => {
    const submission = submitCharacterRequest(db, {
      auth: { uid: 'member' },
      data: { guildId: guild.id, requestId: 'change', kind: 'rename', characterId: 'main', proposed: { name: 'Invented Rename', surname: '' }, note: '' },
    })
    const results = await Promise.allSettled([remove(), submission])
    assert.equal(results.filter((result) => result.status === 'fulfilled').length, 1)
    const character = await ref('roster/main').get()
    const change = await ref('characterRequests/change').get()
    assert.ok(character.exists || !change.exists)
    if (change.exists) assert.equal(change.data().status, 'pending')
    if (!character.exists) assert.equal((await guild.collection('rosterDeletionLog').get()).size, 1)
  })

  test('a raid response that reads the guard first commits before deletion scans it', async () => {
    await ref('raids/future').set({ name: 'Invented Raid', date: '2090-06-11', startsAt: startInstant('2090-06-11', '21:00') })
    const responseRead = deferred()
    const resumeResponse = deferred()
    const deletionRead = deferred()
    const responseDb = interceptGuardRead(1, async (read) => {
      const snapshot = await read()
      responseRead.resolve()
      await resumeResponse.promise
      return snapshot
    })
    const deletionDb = interceptGuardRead(1, async (read) => {
      deletionRead.resolve()
      return read()
    })
    const response = saveResponse(responseDb, {
      auth: { uid: 'member' }, data: { guildId: guild.id, raidId: 'future', characterId: 'main', status: 'accept' },
    })
    let deletion
    try {
      await responseRead.promise
      deletion = deleteRosterCharacter(deletionDb, request())
      await deletionRead.promise
    } finally {
      resumeResponse.resolve()
    }
    const results = await Promise.allSettled([response, deletion])
    assert.equal(results[0].status, 'fulfilled')
    assert.equal(results[1].status, 'rejected')
    assert.equal(results[1].reason.code, 'failed-precondition')
    assert.equal((await ref('raids/future/signups/member').get()).data().characterId, 'main')
    assert.equal((await ref('roster/main').get()).exists, true)
    assert.equal((await guild.collection('rosterDeletionLog').get()).size, 0)
  })

  test('a request that reads the guard first commits before the deletion scans it', async () => {
    const requestRead = deferred()
    const resumeRequest = deferred()
    const deletionRead = deferred()
    const requestDb = interceptGuardRead(1, async (read) => {
      const snapshot = await read()
      requestRead.resolve()
      await resumeRequest.promise
      return snapshot
    })
    const deletionDb = interceptGuardRead(1, async (read) => {
      deletionRead.resolve()
      return read()
    })
    const submission = submitCharacterRequest(requestDb, {
      auth: { uid: 'member' },
      data: { guildId: guild.id, requestId: 'change', kind: 'rename', characterId: 'main', proposed: { name: 'Invented Rename', surname: '' }, note: '' },
    })
    let deletion
    try {
      await requestRead.promise
      deletion = deleteRosterCharacter(deletionDb, request())
      await deletionRead.promise
    } finally {
      resumeRequest.resolve()
    }
    const results = await Promise.allSettled([submission, deletion])
    assert.equal(results[0].status, 'fulfilled')
    assert.equal(results[1].status, 'rejected')
    assert.equal(results[1].reason.code, 'failed-precondition')
    assert.equal((await ref('characterRequests/change').get()).data().status, 'pending')
    assert.equal((await ref('roster/main').get()).exists, true)
    assert.equal((await guild.collection('rosterDeletionLog').get()).size, 0)
    assert.equal((await ref('settings/rosterDeletionGuard').get()).exists, false)
  })

  test('standing assignment fails closed on a malformed deletion guard', async () => {
    await ref('characterReadiness/main').set(ready)
    await ref('settings/rosterDeletionGuard').set({ deletedIds: ['duplicate', 'duplicate'] })
    await rejected(assign(20, 'green'), 'failed-precondition')
    assert.equal((await ref('teamAssignments20/main').get()).exists, false)
  })

  test('reports both deletion and freeze cleanup failures', async () => {
    await ref('lootPriorities/priority').set({ rankedPlayers: ['Invented'], rankedIds: ['main'] })
    let transactions = 0
    const cleanupFailure = new Error('injected cleanup failure')
    const failingDb = {
      collection: db.collection.bind(db),
      runTransaction: (...args) => {
        transactions += 1
        if (transactions === 3) throw cleanupFailure
        return db.runTransaction(...args)
      },
    }
    await assert.rejects(deleteRosterCharacter(failingDb, request()), (error) => {
      assert.ok(error instanceof AggregateError)
      assert.equal(error.errors[0].code, 'failed-precondition')
      assert.equal(error.errors[1], cleanupFailure)
      return true
    })
    const frozen = (await ref('settings/rosterDeletionGuard').get()).data()
    assert.equal(frozen.state, 'frozen')
    await releaseDeletionFreeze(db, guild, frozen.token)
    assert.equal((await ref('settings/rosterDeletionGuard').get()).exists, false)
  })

  test('recovery before an in-flight deletion reads the guard invalidates the old operation', async () => {
    const paused = deferred()
    const resume = deferred()
    const deletionDb = interceptGuardRead(2, async (read) => {
      paused.resolve()
      await resume.promise
      return read()
    })
    const deletion = deleteRosterCharacter(deletionDb, request())
    let replacement
    try {
      await paused.promise
      await ref('settings/rosterDeletionGuard').update({ frozenAt: Timestamp.fromMillis(Date.now() - recoveryDelayMillis - 1000) })
      assert.deepEqual(await recoverDeletionFreeze(db, { auth: { uid: 'leader' }, data: { guildId: guild.id } }), { recovered: true })
      replacement = await acquireDeletionFreeze(db, guild, 'leader')
    } finally {
      resume.resolve()
    }
    await assert.rejects(deletion, (error) => {
      assert.ok(error instanceof AggregateError)
      assert.equal(error.errors[0].code, 'aborted')
      assert.equal(error.errors[1].code, 'aborted')
      return true
    })
    assert.equal((await ref('roster/main').get()).exists, true)
    assert.equal((await guild.collection('rosterDeletionLog').get()).size, 0)
    assert.equal((await ref('settings/rosterDeletionGuard').get()).data().token, replacement)
    await releaseDeletionFreeze(db, guild, replacement)
  })

  test('recovery racing a guard already read cannot undo a committed deletion', async () => {
    const paused = deferred()
    const resume = deferred()
    const recoveryRead = deferred()
    const deletionDb = interceptGuardRead(2, async (read) => {
      await ref('settings/rosterDeletionGuard').update({ frozenAt: Timestamp.fromMillis(Date.now() - recoveryDelayMillis - 1000) })
      const snapshot = await read()
      paused.resolve()
      await resume.promise
      return snapshot
    })
    const recoveryDb = interceptGuardRead(1, async (read) => {
      recoveryRead.resolve()
      return read()
    })
    const deletion = deleteRosterCharacter(deletionDb, request())
    let recovery
    try {
      await paused.promise
      recovery = recoverDeletionFreeze(recoveryDb, { auth: { uid: 'leader' }, data: { guildId: guild.id } })
      await recoveryRead.promise
    } finally {
      resume.resolve()
    }
    assert.deepEqual(await deletion, { deleted: true })
    await rejected(recovery, 'failed-precondition')
    assert.equal((await ref('roster/main').get()).exists, false)
    assert.deepEqual((await ref('settings/rosterDeletionGuard').get()).data(), { deletedIds: ['main'] })
    assert.equal((await guild.collection('rosterDeletionLog').get()).size, 1)
  })

  test('two simultaneous deletions produce only one audit event', async () => {
    const results = await Promise.allSettled([remove(), remove()])
    assert.equal(results.filter((result) => result.status === 'fulfilled').length, 1)
    assert.equal(results.filter((result) => result.status === 'rejected').length, 1)
    assert.equal((await guild.collection('rosterDeletionLog').get()).size, 1)
    assert.deepEqual((await ref('settings/rosterDeletionGuard').get()).data().deletedIds, ['main'])
  })
})
