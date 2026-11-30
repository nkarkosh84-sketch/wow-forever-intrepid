import assert from 'node:assert/strict'
import { after, beforeEach, describe, test } from 'node:test'
import { randomUUID } from 'node:crypto'
import { deleteApp, initializeApp } from 'firebase-admin/app'
import { getFirestore, Timestamp } from 'firebase-admin/firestore'
import { acquireDeletionFreeze, assertDeletionFreeze, recoverDeletionFreeze, recoveryDelayMillis, releaseDeletionFreeze } from './rosterDeletionFreeze.js'

const host = process.env.FIRESTORE_EMULATOR_HOST
if (!host || !/^(127\.0\.0\.1|localhost):\d+$/.test(host)) throw new Error('Server tests require a local Firestore emulator.')
const app = initializeApp({ projectId: 'demo-intrepid' }, 'roster-deletion-freeze-tests')
const db = getFirestore(app)
let guild
const guard = () => guild.collection('settings').doc('rosterDeletionGuard')
const recover = (uid = 'leader') => recoverDeletionFreeze(db, { auth: uid ? { uid } : undefined, data: { guildId: guild.id } })
const rejected = (operation, code) => assert.rejects(operation, (error) => error.code === code)

beforeEach(async () => {
  guild = db.collection('guilds').doc(`freeze-${randomUUID()}`)
  await Promise.all([
    guild.collection('members').doc('leader').set({ role: 'Guild Leader' }),
    guild.collection('members').doc('member').set({ role: 'Member' }),
  ])
})
after(() => deleteApp(app))

describe('roster deletion freeze lifecycle', () => {
  test('restores an absent guard after a failed first deletion', async () => {
    const token = await acquireDeletionFreeze(db, guild, 'leader')
    const frozen = (await guard().get()).data()
    assert.equal(frozen.state, 'frozen')
    assert.equal(frozen.priorExists, false)
    assertDeletionFreeze(frozen, token)
    await releaseDeletionFreeze(db, guild, token)
    assert.equal((await guard().get()).exists, false)
  })

  test('preserves existing deleted IDs after release', async () => {
    await guard().set({ deletedIds: ['previous'] })
    const token = await acquireDeletionFreeze(db, guild, 'leader')
    await releaseDeletionFreeze(db, guild, token)
    assert.deepEqual((await guard().get()).data(), { deletedIds: ['previous'] })
  })

  test('preserves the explicit active state after release and recovery', async () => {
    await guard().set({ deletedIds: ['previous'], state: 'active' })
    const token = await acquireDeletionFreeze(db, guild, 'leader')
    await releaseDeletionFreeze(db, guild, token)
    assert.deepEqual((await guard().get()).data(), { deletedIds: ['previous'], state: 'active' })
    await acquireDeletionFreeze(db, guild, 'leader')
    await guard().update({ frozenAt: Timestamp.fromMillis(Date.now() - recoveryDelayMillis - 1000) })
    await recover()
    assert.deepEqual((await guard().get()).data(), { deletedIds: ['previous'], state: 'active' })
  })

  test('only one concurrent freeze can be acquired', async () => {
    const results = await Promise.allSettled([acquireDeletionFreeze(db, guild, 'leader'), acquireDeletionFreeze(db, guild, 'leader')])
    assert.equal(results.filter((result) => result.status === 'fulfilled').length, 1)
    assert.equal(results.filter((result) => result.status === 'rejected').length, 1)
  })

  test('rejects unauthorized acquisition and recovery', async () => {
    await rejected(acquireDeletionFreeze(db, guild, 'member'), 'permission-denied')
    await rejected(recover('member'), 'permission-denied')
    await rejected(recover(null), 'unauthenticated')
    assert.equal((await guard().get()).exists, false)
  })

  test('only an old freeze can be recovered, preserving deleted IDs', async () => {
    await guard().set({ deletedIds: ['previous'] })
    const token = await acquireDeletionFreeze(db, guild, 'leader')
    await rejected(recover(), 'failed-precondition')
    await guard().update({ frozenAt: Timestamp.fromMillis(Date.now() - recoveryDelayMillis - 1000) })
    assert.deepEqual(await recover(), { recovered: true })
    assert.deepEqual((await guard().get()).data(), { deletedIds: ['previous'] })
    assert.throws(() => assertDeletionFreeze({ state: 'frozen', token: 'new', deletedIds: [], priorExists: false, priorActive: false, frozenAt: Timestamp.now() }, token), (error) => error.code === 'aborted')
  })

  test('reports no freeze for a valid active guard without modifying it', async () => {
    for (const value of [{ deletedIds: ['previous'] }, { deletedIds: ['previous'], state: 'active' }]) {
      await guard().set(value)
      await assert.rejects(recover(), (error) => error.code === 'failed-precondition'
        && error.message === 'There is no roster deletion freeze to recover.')
      assert.deepEqual((await guard().get()).data(), value)
    }
  })

  test('old cleanup cannot release a newer freeze after recovery', async () => {
    const oldToken = await acquireDeletionFreeze(db, guild, 'leader')
    await guard().update({ frozenAt: Timestamp.fromMillis(Date.now() - recoveryDelayMillis - 1000) })
    await recover()
    const newToken = await acquireDeletionFreeze(db, guild, 'leader')
    await rejected(releaseDeletionFreeze(db, guild, oldToken), 'aborted')
    assert.equal((await guard().get()).data().token, newToken)
    await releaseDeletionFreeze(db, guild, newToken)
    assert.equal((await guard().get()).exists, false)
  })

  test('recovery of a first freeze restores an absent guard and invalidates its token', async () => {
    const token = await acquireDeletionFreeze(db, guild, 'leader')
    await guard().update({ frozenAt: Timestamp.fromMillis(Date.now() - recoveryDelayMillis - 1000) })
    await recover()
    assert.equal((await guard().get()).exists, false)
    const replacement = await acquireDeletionFreeze(db, guild, 'leader')
    await rejected(db.runTransaction(async (tx) => {
      const current = (await tx.get(guard())).data()
      assertDeletionFreeze(current, token)
      tx.set(guard(), { deletedIds: ['stale'] })
    }), 'aborted')
    assert.equal((await guard().get()).data().token, replacement)
    await releaseDeletionFreeze(db, guild, replacement)
  })

  test('malformed freezes cannot be recovered or silently reset', async () => {
    await guard().set({ state: 'frozen', deletedIds: [], priorExists: false, token: 'test' })
    await rejected(recover(), 'failed-precondition')
    await rejected(acquireDeletionFreeze(db, guild, 'leader'), 'failed-precondition')
    assert.equal((await guard().get()).data().state, 'frozen')
  })

  test('unknown guard fields cannot be silently discarded', async () => {
    await guard().set({ deletedIds: ['previous'], extra: 'preserve' })
    await rejected(acquireDeletionFreeze(db, guild, 'leader'), 'failed-precondition')
    assert.deepEqual((await guard().get()).data(), { deletedIds: ['previous'], extra: 'preserve' })
  })
})
