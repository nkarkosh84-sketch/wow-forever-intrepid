import assert from 'node:assert/strict'
import { after, beforeEach, describe, test } from 'node:test'
import { deleteApp, initializeApp } from 'firebase-admin/app'
import { getFirestore, Timestamp } from 'firebase-admin/firestore'
import { changePlacement, createScheduledRaid, eligibleInvitations, initializePlanning, planningRef, startInstant, synchronizeOpenPlanning, synchronizePlanning, synchronizePlanningGuild } from './raidPlanning.js'
import { addAbsence, removeAbsence, updateAbsence, saveResponse, synchronizeRaid } from './raids.js'
import { changeStandingTeam } from './standingTeams.js'
import { createExtraTeam, editExtraTeam } from './teamDefinitions.js'
import { acquireDeletionFreeze, releaseDeletionFreeze } from './rosterDeletionFreeze.js'
import { readinessChecks } from '../src/shared/members/readiness.ts'

const readyRecord = () => ({ schemaVersion: 1, ready: true, checklist: Object.fromEntries(readinessChecks.map(({ key }) => [key, true])), updatedBy: 'member', updatedAt: Timestamp.fromMillis(10) })

const host = process.env.FIRESTORE_EMULATOR_HOST
if (!host || !/^(127\.0\.0\.1|localhost):\d+$/.test(host)) throw new Error('Planning tests require a local Firestore emulator.')
const app = initializeApp({ projectId: 'demo-intrepid' }, 'raid-planning-tests')
const db = getFirestore(app)
const guild = db.collection('guilds').doc('planning-guild')
const raid = guild.collection('raids').doc('raid-1')
const plan = () => planningRef(raid).get().then((snapshot) => snapshot.data())
const request = (data, uid = 'leader') => ({ auth: uid ? { uid } : undefined, data: { guildId: guild.id, ...data } })
const initialize = (uid) => initializePlanning(db, request({ raidId: raid.id }, uid))
const respond = (status = 'accept', characterId = 'main') => saveResponse(db, request({ raidId: raid.id, characterId, status }, 'member'))
const move = async (characterId, destination, extra = {}, uid = 'leader') => changePlacement(db, request({
  raidId: raid.id, size: 10, characterId, destination, revision: (await plan()).revision, acknowledgeAbsence: false, ...extra,
}, uid))
const ids = (state, size, team) => state.lineups.find((entry) => entry.size === size).teams.find((entry) => entry.key === team).characterIds
const denied = (promise, code) => assert.rejects(promise, (error) => error.code === code)
const removeMainStanding = async () => {
  for (const collection of ['teamAssignments', 'teamAssignments20', 'teamAssignments40']) await guild.collection(collection).doc('main').delete()
}

beforeEach(async () => {
  const cleared = await fetch(`http://${host}/emulator/v1/projects/demo-intrepid/databases/(default)/documents`, { method: 'DELETE' })
  assert.equal(cleared.ok, true)
  const batch = db.batch()
  for (const [uid, role, playerId] of [['leader', 'Guild Leader', null], ['raid-leader', 'Raid Leader', null], ['member', 'Member', 'main'], ['other-member', 'Member', 'other']]) {
    batch.set(guild.collection('members').doc(uid), { role, playerId, displayName: 'Invented Raider' })
  }
  for (const [characterId, fields] of [
    ['main', { name: 'Aldric', linkedUid: 'member' }],
    ['alt', { name: 'Elowen', mainId: 'main' }],
    ['other', { name: 'Briar', linkedUid: 'other-member' }],
    ['unlinked', { name: 'Thistle' }],
  ]) {
    batch.set(guild.collection('roster').doc(characterId), fields)
    batch.set(guild.collection('characterReadiness').doc(characterId), readyRecord())
  }
  batch.set(guild.collection('teamAssignments').doc('main'), { team: 'blue' })
  batch.set(guild.collection('teamAssignments').doc('other'), { team: 'yellow' })
  batch.set(guild.collection('teamAssignments20').doc('main'), { team: 'green' })
  batch.set(guild.collection('teamAssignments20').doc('other'), { team: 'green' })
  batch.set(guild.collection('teamAssignments40').doc('main'), { team: 'brown' })
  batch.set(guild.collection('teamAssignments40').doc('other'), { team: 'brown' })
  batch.set(raid, { date: '2090-06-11', time: '21:00', name: 'Invented Raid', size: 40, zones: [10, 20, 40].map((size) => ({ id: `z${size}`, name: `Invented ${size}`, size })), startsAt: startInstant('2090-06-11', '21:00') })
  await batch.commit()
})
after(() => deleteApp(app))

describe('extra standing teams', () => {
  const create = (size = 10, uid = 'leader') => createExtraTeam(db, request({ size, name: 'New Team', color: '#123abc' }, uid))

  test('only a Guild Leader can create a valid team, and the per-size limit is serialized', async () => {
    await denied(create(10, 'member'), 'permission-denied')
    await denied(create(10, 'raid-leader'), 'permission-denied')
    await denied(create(30), 'invalid-argument')
    const results = await Promise.allSettled(Array.from({ length: 7 }, () => create()))
    assert.equal(results.filter((result) => result.status === 'fulfilled').length, 6)
    assert.equal(results.filter((result) => result.status === 'rejected' && result.reason.code === 'failed-precondition').length, 1)
    assert.equal((await guild.collection('settings').doc('extraTeams').get()).data().teams.length, 6)
  })

  test('new teams propagate to an upcoming lineup and accept standing and scheduled placements', async () => {
    await initialize()
    const old = await plan()
    const { team } = await create()
    await changeStandingTeam(db, request({ size: 10, characterId: 'other', team: team.key }))
    const updated = await plan()
    assert.equal(updated.revision, old.revision + 1)
    assert.deepEqual(ids(updated, 10, team.key), [])
    assert.deepEqual(ids(updated, 10, 'blue'), ids(old, 10, 'blue'))
    await move('other', team.key)
    assert.deepEqual(ids(await plan(), 10, team.key), ['other'])
  })

  test('creation updates all upcoming working rosters atomically but not started or cancelled raids', async () => {
    await initialize()
    const original = await plan()
    const second = guild.collection('raids').doc('second')
    const started = guild.collection('raids').doc('started')
    const cancelled = guild.collection('raids').doc('cancelled')
    for (const [ref, fields] of [
      [second, { startsAt: Timestamp.fromMillis(Date.now() + 100_000) }],
      [started, { startsAt: Timestamp.fromMillis(Date.now() - 100_000) }],
      [cancelled, { startsAt: Timestamp.fromMillis(Date.now() + 100_000), status: 'cancelled' }],
    ]) {
      await ref.set(fields)
      await planningRef(ref).set(original)
    }
    const { team } = await create(20)
    for (const ref of [raid, second]) {
      const saved = (await planningRef(ref).get()).data()
      assert.equal(saved.revision, original.revision + 1)
      assert.deepEqual(ids(saved, 20, team.key), [])
      assert.deepEqual(ids(saved, 20, 'green'), ids(original, 20, 'green'))
      assert.deepEqual(saved.invitations, original.invitations)
    }
    assert.deepEqual((await planningRef(started).get()).data(), original)
    assert.deepEqual((await planningRef(cancelled).get()).data(), original)
  })

  test('a malformed upcoming roster prevents both creation and all roster updates', async () => {
    await initialize()
    const original = await plan()
    const other = guild.collection('raids').doc('unreadable')
    await other.set({ startsAt: Timestamp.fromMillis(Date.now() + 100_000) })
    await planningRef(other).set({ schemaVersion: 1, revision: 1, invitations: [], lineups: [] })
    await denied(create(), 'failed-precondition')
    assert.equal((await guild.collection('settings').doc('extraTeams').get()).exists, false)
    assert.deepEqual(await plan(), original)
  })

  test('concurrent initialization and creation retain the new team', async () => {
    const [, { team }] = await Promise.all([initialize(), create()])
    assert.deepEqual(ids(await plan(), 10, team.key), [])
  })

  test('concurrent placement and creation do not lose a successful placement', async () => {
    await initialize()
    const revision = (await plan()).revision
    const [created, placed] = await Promise.allSettled([
      create(),
      changePlacement(db, request({ raidId: raid.id, size: 10, characterId: 'other', destination: 'blue', revision, acknowledgeAbsence: false })),
    ])
    assert.equal(created.status, 'fulfilled')
    if (placed.status === 'fulfilled') assert.deepEqual(ids(await plan(), 10, 'blue').sort(), ['main', 'other'])
    else {
      assert.equal(placed.reason.code, 'aborted')
      await move('other', 'blue')
      assert.deepEqual(ids(await plan(), 10, 'blue').sort(), ['main', 'other'])
    }
    assert.deepEqual(ids(await plan(), 10, created.value.team.key), [])
  })

  test('too many future-dated raids fail without creating the team', async () => {
    const batch = db.batch()
    for (let index = 0; index < 400; index++) {
      batch.set(guild.collection('raids').doc(`future-${index}`), { startsAt: Timestamp.fromMillis(Date.now() + 100_000), status: 'cancelled' })
    }
    await batch.commit()
    await denied(create(), 'failed-precondition')
    assert.equal((await guild.collection('settings').doc('extraTeams').get()).exists, false)
  })

  test('newly scheduled raids copy new standing teams and never rewrite already-started plans', async () => {
    await initialize()
    const { team } = await create(20)
    await changeStandingTeam(db, request({ size: 20, characterId: 'other', team: team.key }))
    const future = guild.collection('raids').doc('future')
    await createScheduledRaid(db, request({
      raidId: future.id, date: '2090-06-12', time: '21:00', name: 'Invented Raid',
      zones: [{ id: 'z20', name: 'Invented Zone', size: 20 }],
    }))
    assert.deepEqual(ids((await planningRef(future).get()).data(), 20, team.key), ['other'])
    await raid.update({ startsAt: Timestamp.fromMillis(Date.now() - 60_000) })
    const before = await plan()
    await synchronizePlanning(db, guild.id, raid.id)
    assert.deepEqual(await plan(), before)
  })

  test('extra teams enforce size, same-player restrictions and leader-only editing', async () => {
    const { team } = await create(40)
    await denied(changeStandingTeam(db, request({ size: 20, characterId: 'main', team: team.key })), 'invalid-argument')
    await changeStandingTeam(db, request({ size: 40, characterId: 'main', team: team.key }))
    await denied(changeStandingTeam(db, request({ size: 40, characterId: 'alt', team: team.key })), 'failed-precondition')
    const edit = (uid, name) => editExtraTeam(db, request({ key: team.key, name, color: '#abcdef' }, uid))
    await denied(edit('member', 'Changed'), 'permission-denied')
    await denied(edit('raid-leader', 'Changed'), 'permission-denied')
    await denied(edit('leader', ''), 'invalid-argument')
    await edit('leader', 'Changed')
    const saved = (await guild.collection('settings').doc('extraTeams').get()).data().teams[0]
    assert.deepEqual(saved, { ...team, name: 'Changed', color: '#abcdef' })
  })

  test('renaming and recoloring a team does not rewrite an existing scheduled lineup', async () => {
    const { team } = await create()
    await synchronizePlanning(db, guild.id, raid.id)
    await initialize()
    const before = await plan()
    const scheduled = before.lineups[0].teams.find((entry) => entry.key === team.key)
    assert.equal(scheduled.name, team.name)
    assert.equal(scheduled.color, team.color)
    await editExtraTeam(db, request({ key: team.key, name: 'Renamed Team', color: '#fedcba' }))
    await synchronizePlanning(db, guild.id, raid.id)
    assert.deepEqual(await plan(), before)
  })

  test('rejects invalid saved definitions instead of overwriting them', async () => {
    await guild.collection('settings').doc('extraTeams').set({ teams: 'invalid' })
    await denied(create(), 'failed-precondition')
    await denied(changeStandingTeam(db, request({ size: 10, characterId: 'main', team: 'blue' })), 'failed-precondition')
    await assert.rejects(initialize(), /Extra raid teams must be an array/)
  })
})

describe('raid references during roster deletion', () => {
  const create = () => createScheduledRaid(db, request({
    raidId: 'new', date: '2090-06-12', time: '21:00', name: 'Invented Raid',
    zones: [{ id: 'z10', name: 'Invented Zone', size: 10 }],
  }))
  const absence = () => addAbsence(db, request({ startDate: '2090-06-11', endDate: '2090-06-11' }, 'member'))
  const guard = () => guild.collection('settings').doc('rosterDeletionGuard')

  test('raid creation and initial roster copying wait for the freeze', async () => {
    const token = await acquireDeletionFreeze(db, guild, 'leader')
    await denied(create(), 'failed-precondition')
    await denied(initialize(), 'failed-precondition')
    assert.equal((await guild.collection('raids').doc('new').get()).exists, false)
    assert.equal(await plan(), undefined)
    await releaseDeletionFreeze(db, guild, token)
    await create()
    await initialize()
    assert.ok(await plan())
  })

  test('response and placements pause but unassignment remains available', async () => {
    await initialize()
    const token = await acquireDeletionFreeze(db, guild, 'leader')
    await denied(respond(), 'failed-precondition')
    await denied(move('main', 'bench'), 'failed-precondition')
    assert.equal((await raid.collection('signups').doc('member').get()).exists, false)
    await move('main', 'unassigned')
    await releaseDeletionFreeze(db, guild, token)
    await respond()
    await move('main', 'bench')
    assert.deepEqual((await plan()).lineups.find((entry) => entry.size === 10).bench, ['main'])
  })

  test('invitation synchronization retries instead of dropping a frozen update', async () => {
    await removeMainStanding()
    await guild.collection('characterReadiness').doc('main').set({ ready: false })
    await initialize()
    await guild.collection('characterReadiness').doc('main').set(readyRecord())
    const token = await acquireDeletionFreeze(db, guild, 'leader')
    await denied(synchronizePlanning(db, guild.id, raid.id), 'failed-precondition')
    assert.equal((await plan()).invitations.some((entry) => entry.uid === 'member'), false)
    await releaseDeletionFreeze(db, guild, token)
    await synchronizePlanning(db, guild.id, raid.id)
    assert.equal((await plan()).invitations.some((entry) => entry.uid === 'member'), true)
  })

  test('absence creation, edit, removal and synchronization do not introduce signups during a freeze', async () => {
    const old = guild.collection('afkEntries').doc('old')
    await old.set({ userId: 'member', displayName: 'Invented Raider', startDate: '2090-06-11', endDate: '2090-06-11' })
    const token = await acquireDeletionFreeze(db, guild, 'leader')
    await denied(absence(), 'failed-precondition')
    await denied(removeAbsence(db, request({ entryId: old.id }, 'member')), 'failed-precondition')
    await denied(updateAbsence(db, request({ entryId: old.id, startDate: '2090-06-10', endDate: '2090-06-11' }, 'member')), 'failed-precondition')
    await denied(synchronizeRaid(db, guild.id, raid.id), 'failed-precondition')
    assert.equal((await raid.collection('signups').doc('member').get()).exists, false)
    assert.equal((await old.get()).exists, true)
    await releaseDeletionFreeze(db, guild, token)
    await synchronizeRaid(db, guild.id, raid.id)
    assert.equal((await raid.collection('signups').doc('member').get()).data().status, 'absent')
  })

  test('deleted IDs and malformed guards fail closed when new references are written', async () => {
    await guard().set({ deletedIds: ['main'] })
    await denied(create(), 'failed-precondition')
    await denied(initialize(), 'failed-precondition')
    await denied(respond(), 'failed-precondition')
    await denied(absence(), 'failed-precondition')
    await guard().set({ deletedIds: ['duplicate', 'duplicate'] })
    await denied(create(), 'failed-precondition')
    await denied(respond(), 'failed-precondition')
  })
})

describe('scheduled raid creation and copying', () => {
  test('creates raid and independent working lineup atomically with zone snapshots', async () => {
    await createScheduledRaid(db, request({ raidId: 'new', date: '2090-06-12', time: '21:00', name: ' New raid ', zones: [{ id: 'z123', name: 'Invented Zone', size: 20 }], description: ' Bring supplies ' }))
    const ref = guild.collection('raids').doc('new')
    assert.equal((await ref.get()).data().description, 'Bring supplies')
    const state = (await planningRef(ref).get()).data()
    assert.equal(state.schemaVersion, 1)
    assert.deepEqual(ids(state, 20, 'green').sort(), ['main', 'other'])
    assert.equal(state.invitations.length, 2)
    await denied(createScheduledRaid(db, request({ raidId: 'new', date: '2090-06-12', time: '21:00', name: 'Again', zones: [{ id: 'z1', name: 'Zone', size: 10 }] })), 'already-exists')
  })
  test('invites a linked account when an unready character is copied from a matching team', async () => {
    await guild.collection('characterReadiness').doc('main').set({ ready: false })
    await initialize()
    const state = await plan()
    assert.deepEqual(state.invitations.map((entry) => entry.uid).sort(), ['member', 'other-member'])
    assert.deepEqual(ids(state, 10, 'blue'), ['main'])
    assert.deepEqual(state.lineups[0].bench, [])
  })
  test('initializing twice and editing standing assignments never recopy existing plans', async () => {
    await initialize()
    const before = await plan()
    await guild.collection('teamAssignments').doc('main').set({ team: 'white' })
    await initialize()
    await synchronizePlanning(db, guild.id, raid.id)
    assert.deepEqual(await plan(), before)
  })
  test('initial absence is excluded without losing invitation', async () => {
    await guild.collection('afkEntries').doc('away').set({ userId: 'member', startDate: '2090-06-11', endDate: '2090-06-11' })
    await initialize()
    const state = await plan()
    assert.deepEqual(ids(state, 10, 'blue'), [])
    assert.equal(state.invitations.length, 2)
  })
  test('initial duplicates within an independent standing team are refused, never silently dropped', async () => {
    await guild.collection('teamAssignments20').doc('alt').set({ team: 'green' })
    await denied(initialize(), 'failed-precondition')
    assert.equal(await plan(), undefined)
  })
  test('no 20/40 assignments means empty larger lineups, never derived from tens', async () => {
    for (const collection of ['teamAssignments20', 'teamAssignments40']) {
      await guild.collection(collection).doc('main').delete()
      await guild.collection(collection).doc('other').delete()
    }
    await guild.collection('teamAssignments').doc('alt').set({ team: 'red' })
    await initialize()
    const state = await plan()
    assert.deepEqual(ids(state, 10, 'blue'), ['main'])
    assert.deepEqual(ids(state, 10, 'red'), ['alt'])
    assert(state.lineups.filter((lineup) => lineup.size !== 10).every((lineup) => lineup.teams.every((team) => !team.characterIds.length)))
  })
  test('initial standing overflow becomes a raid-team pool without illegal active placements', async () => {
    const batch = db.batch()
    for (let i = 0; i < 11; i++) {
      batch.set(guild.collection('roster').doc(`extra-${i}`), { name: `Invented ${i}` })
      batch.set(guild.collection('teamAssignments').doc(`extra-${i}`), { team: 'blue' })
    }
    await batch.commit()
    await initialize()
    const blue = (await plan()).lineups.find((entry) => entry.size === 10).teams.find((team) => team.key === 'blue')
    assert.equal(blue.characterIds.length <= 10, true)
    assert.equal(blue.overflowCharacterIds.length >= 11, true)
  })
  test('existing raids reconcile standing overflow without changing active placements', async () => {
    await initialize()
    await move('main', 'red')
    const batch = db.batch()
    for (let i = 0; i < 11; i++) {
      batch.set(guild.collection('roster').doc(`extra-${i}`), { name: `Invented ${i}` })
      batch.set(guild.collection('teamAssignments').doc(`extra-${i}`), { team: 'blue' })
    }
    await batch.commit()
    await synchronizePlanning(db, guild.id, raid.id)
    const state = await plan()
    assert.deepEqual(ids(state, 10, 'red'), ['main'])
    const blue = state.lineups.find((entry) => entry.size === 10).teams.find((team) => team.key === 'blue')
    assert.equal(blue.overflowCharacterIds.length, 12)
    await guild.collection('teamAssignments').doc('extra-0').delete()
    await synchronizePlanning(db, guild.id, raid.id)
    const updated = await plan()
    const updatedBlue = updated.lineups.find((entry) => entry.size === 10).teams.find((team) => team.key === 'blue')
    assert.equal(updatedBlue.overflowCharacterIds.includes('extra-0'), false)
    assert.equal(updatedBlue.overflowCharacterIds.length, 11)
    assert.deepEqual(ids(updated, 10, 'red'), ['main'])
  })
  test('scheduled bench placement is not duplicated in standing overflow', async () => {
    await initialize()
    await move('main', 'bench')
    const batch = db.batch()
    for (let i = 0; i < 11; i++) {
      batch.set(guild.collection('roster').doc(`bench-extra-${i}`), { name: `Bench Invented ${i}` })
      batch.set(guild.collection('teamAssignments').doc(`bench-extra-${i}`), { team: 'blue' })
    }
    await batch.commit()
    await synchronizePlanning(db, guild.id, raid.id)
    const state = await plan()
    const blue = state.lineups.find((entry) => entry.size === 10).teams.find((team) => team.key === 'blue')
    assert(state.lineups[0].bench.includes('main'))
    assert.equal((blue.overflowCharacterIds ?? []).includes('main'), false)
  })

  describe('independent standing teams', () => {
    const assign = (size, characterId, team, uid = 'leader') => changeStandingTeam(db, request({ size, characterId, team }, uid))
    test('each size moves independently and scheduled copies remain unchanged', async () => {
      await initialize()
      await assign(20, 'main', 'pink')
      await assign(40, 'main', null)
      assert.equal((await guild.collection('teamAssignments').doc('main').get()).data().team, 'blue')
      assert.equal((await guild.collection('teamAssignments20').doc('main').get()).data().team, 'pink')
      assert.equal((await guild.collection('teamAssignments40').doc('main').get()).exists, false)
      assert.deepEqual(ids(await plan(), 20, 'green').sort(), ['main', 'other'])
    })
    test('standing teams allow any ready alt without requiring sign-up, but reject a same-player teammate', async () => {
      await assign(20, 'alt', 'pink')
      await denied(assign(20, 'alt', 'green'), 'failed-precondition')
      await denied(assign(40, 'alt', 'brown'), 'failed-precondition')
      await assign(40, 'main', null)
      await assign(40, 'alt', 'brown')
      assert.equal((await guild.collection('teamAssignments40').doc('alt').get()).data().team, 'brown')
    })
    test('unready additions fail but removal is allowed', async () => {
      await guild.collection('characterReadiness').doc('main').set({ ready: false })
      await denied(assign(20, 'main', 'pink'), 'failed-precondition')
      await assign(20, 'main', null)
    })
    test('all sizes allow standing overflow, reject duplicates and allowed keys on server', async () => {
      for (const [size, collection, team] of [[10, 'teamAssignments', 'red'], [20, 'teamAssignments20', 'pink'], [40, 'teamAssignments40', 'brown']]) {
        const batch = db.batch()
        for (let i = 0; i < size + 1; i++) {
          const characterId = `extra-${size}-${i}`
          batch.set(guild.collection('roster').doc(characterId), { name: characterId })
          batch.set(guild.collection(collection).doc(characterId), { team })
        }
        await batch.commit()
        await assign(size, 'main', team)
      }
      await denied(assign(10, 'main', 'green'), 'invalid-argument')
      await denied(assign(20, 'main', 'brown'), 'invalid-argument')
      await denied(assign(40, 'main', 'blue'), 'invalid-argument')
    })
    for (const [size, collection, team] of [[10, 'teamAssignments', 'red'], [20, 'teamAssignments20', 'pink'], [40, 'teamAssignments40', 'brown']]) {
      test(`concurrent standing additions cannot overfill a ${size}-player team`, async () => {
        const batch = db.batch()
        const previous = await guild.collection(collection).where('team', '==', team).get()
        for (const entry of previous.docs) batch.delete(entry.ref)
        for (let i = 0; i < size - 1; i++) {
          const characterId = `seat-${i}`
          batch.set(guild.collection('roster').doc(characterId), { name: `Invented ${i}` })
          batch.set(guild.collection(collection).doc(characterId), { team })
        }
        await batch.commit()
        const results = await Promise.allSettled([assign(size, 'main', team), assign(size, 'other', team)])
        assert.equal(results.filter((result) => result.status === 'fulfilled').length, 2)
        assert.equal((await guild.collection(collection).where('team', '==', team).get()).size, size + 1)
      })
    }
    for (const uid of [null, 'stranger', 'member']) {
      test(`${uid} cannot edit any standing size`, async () => {
        for (const [size, team] of [[10, 'red'], [20, 'pink'], [40, 'brown']]) {
          await denied(assign(size, 'main', team, uid), uid ? 'permission-denied' : 'unauthenticated')
        }
      })
    }
    test('Raid Leaders can edit independent standing groups', async () => {
      await assign(20, 'main', 'pink', 'raid-leader')
    })
  })
  for (const patch of [
    { name: '' }, { name: 'x'.repeat(81) }, { zones: [] }, { zones: [{ id: 'a', name: '', size: 10 }] },
    { zones: [{ id: 'a', name: 'Zone', size: 5 }] }, { zones: [{ id: 'a', name: 'Zone', size: 10, hidden: true }] },
    { zones: [null] }, { date: '2090-02-30' }, { time: '25:00' }, { description: 'x'.repeat(501) },
    { zones: [{ id: 'a', name: 'Zone', size: 10 }, { id: 'a', name: 'Zone', size: 10 }] }, { createdBy: 'leader' },
  ]) {
    test(`creation rejects malformed ${JSON.stringify(patch).slice(0, 60)}`, async () => {
      await denied(createScheduledRaid(db, request({ raidId: 'new', name: 'Raid', date: '2090-06-11', time: '21:00', zones: [{ id: 'a', name: 'Zone', size: 10 }], ...patch })), 'invalid-argument')
      assert.equal((await guild.collection('raids').doc('new').get()).exists, false)
    })
  }
  test('Eastern conversion matches winter, summer, repeated hour and rejects DST gap', () => {
    assert.equal(startInstant('2026-12-09', '21:00').toDate().toISOString(), '2026-12-10T02:00:00.000Z')
    assert.equal(startInstant('2026-06-09', '21:00').toDate().toISOString(), '2026-06-10T01:00:00.000Z')
    assert.equal(startInstant('2026-11-01', '01:30').toDate().toISOString(), '2026-11-01T05:30:00.000Z')
    assert.throws(() => startInstant('2026-03-08', '02:30'), /daylight saving/)
  })
})

describe('invitation synchronization', () => {
  test('readiness gains append once, readiness loss retains invite and position', async () => {
    await removeMainStanding()
    await guild.collection('characterReadiness').doc('main').set({ ready: false })
    await initialize()
    await guild.collection('characterReadiness').doc('main').set(readyRecord())
    await synchronizePlanningGuild(db, guild.id)
    await synchronizePlanningGuild(db, guild.id)
    assert.equal((await plan()).invitations.length, 2)
    await respond()
    await guild.collection('characterReadiness').doc('main').set({ ready: false })
    await synchronizePlanning(db, guild.id, raid.id)
    assert.equal((await plan()).invitations.length, 2)
    assert.deepEqual(ids(await plan(), 10, 'blue'), [])
    assert.equal((await raid.collection('signups').doc('member').get()).data().status, 'accept')
  })
  test('unlinked, removed and foreign main pointers never qualify', () => {
    const raidData = { size: 10 }
    const assignments = { 10: [{ id: 'main', team: 'blue' }], 20: [], 40: [] }
    assert.deepEqual(eligibleInvitations([{ id: 'main', linkedUid: 'elsewhere' }], [{ id: 'member', playerId: 'main', role: 'Member' }], [{ id: 'main', ...readyRecord() }], raidData, assignments), [])
    assert.deepEqual(eligibleInvitations([{ id: 'main', linkedUid: 'member' }], [{ id: 'member', playerId: 'main', role: 'Removed' }], [{ id: 'main', ...readyRecord() }], raidData, assignments), [])
  })
  test('each raid size qualifies only its own valid team assignments and reciprocal character links', () => {
    const members = [{ id: 'member', playerId: 'main', role: 'Member' }]
    const roster = [{ id: 'main', linkedUid: 'member' }, { id: 'alt', mainId: 'main' }]
    for (const [size, team] of [[10, 'blue'], [20, 'green'], [40, 'brown']]) {
      const assignments = { 10: [], 20: [], 40: [], [size]: [{ id: 'alt', team }] }
      assert.deepEqual(eligibleInvitations(roster, members, [], { size }, assignments), [{ uid: 'member', mainId: 'main' }])
      assert.deepEqual(eligibleInvitations(roster, members, [], { size: size === 10 ? 20 : 10 }, assignments), [])
      assert.deepEqual(eligibleInvitations([roster[0], { ...roster[1], linkedUid: 'other' }], members, [], { size }, assignments), [])
      assignments[size][0].team = 'invalid'
      assert.deepEqual(eligibleInvitations(roster, members, [], { size }, assignments), [])
    }
  })
  test('legacy and incomplete ready flags do not create invitations; completing the checklist does', async () => {
    await removeMainStanding()
    const ref = guild.collection('characterReadiness').doc('main')
    await ref.set({ ...readyRecord(), ready: false, checklist: { ...readyRecord().checklist, enchants: false } })
    await initialize()
    assert.deepEqual((await plan()).invitations.map((entry) => entry.uid), ['other-member'])
    await ref.set({ ready: true })
    await synchronizePlanning(db, guild.id, raid.id)
    assert.equal((await plan()).invitations.length, 1)
    await ref.set({ ...readyRecord(), checklist: { ...readyRecord().checklist, level60: false } })
    await synchronizePlanning(db, guild.id, raid.id)
    assert.equal((await plan()).invitations.length, 1)
    await ref.set(readyRecord())
    await synchronizePlanning(db, guild.id, raid.id)
    assert.equal((await plan()).invitations.length, 2)
    await respond()
    await ref.set({ ...readyRecord(), ready: false, checklist: { ...readyRecord().checklist, enchants: false } })
    await synchronizePlanning(db, guild.id, raid.id)
    assert.equal((await plan()).invitations.length, 2)
    assert.deepEqual(ids(await plan(), 10, 'blue'), [])
    assert.equal((await raid.collection('signups').doc('member').get()).data().status, 'accept')
  })
  test('cancelled and started plans never receive late additions', async () => {
    await removeMainStanding()
    await guild.collection('characterReadiness').doc('main').set({ ready: false })
    await initialize()
    await guild.collection('characterReadiness').doc('main').set(readyRecord())
    for (const fields of [{ status: 'cancelled' }, { status: 'scheduled', startsAt: Timestamp.fromMillis(0) }]) {
      await raid.update(fields)
      await synchronizePlanning(db, guild.id, raid.id)
      assert.equal((await plan()).invitations.length, 1)
    }
  })
  test('matching-size standing assignments invite the linked account, including an alt; unrelated sizes do not', async () => {
    await removeMainStanding()
    await guild.collection('characterReadiness').doc('main').set({ ready: false })
    await raid.update({ zones: [{ id: 'ten', name: 'Ten', size: 10 }] })
    await initialize()
    await guild.collection('teamAssignments20').doc('alt').set({ team: 'green' })
    await synchronizePlanning(db, guild.id, raid.id)
    assert.equal((await plan()).invitations.some((entry) => entry.uid === 'member'), false)
    await guild.collection('teamAssignments').doc('alt').set({ team: 'red' })
    await synchronizePlanningGuild(db, guild.id)
    assert.deepEqual((await plan()).invitations.find((entry) => entry.uid === 'member'), { uid: 'member', mainId: 'main' })
    await guild.collection('teamAssignments').doc('alt').delete()
    await synchronizePlanning(db, guild.id, raid.id)
    assert.equal((await plan()).invitations.filter((entry) => entry.uid === 'member').length, 1)
  })
  test('periodic reconciliation backfills existing open raid plans using current teams and sizes', async () => {
    await removeMainStanding()
    await guild.collection('characterReadiness').doc('main').set({ ready: false })
    await raid.update({ zones: [{ id: 'ten', name: 'Ten', size: 10 }] })
    await initialize()
    await guild.collection('teamAssignments20').doc('alt').set({ team: 'pink' })
    await synchronizeOpenPlanning(db)
    assert.equal((await plan()).invitations.some((entry) => entry.uid === 'member'), false)
    await raid.update({ zones: [{ id: 'twenty', name: 'Twenty', size: 20 }] })
    await synchronizeOpenPlanning(db)
    assert.equal((await plan()).invitations.some((entry) => entry.uid === 'member'), true)
  })
  test('scheduled team placement adds an invitation atomically; bench alone does not', async () => {
    await removeMainStanding()
    const ref = guild.collection('characterReadiness').doc('main')
    await ref.set({ ...readyRecord(), ready: false, checklist: { ...readyRecord().checklist, enchants: false } })
    await initialize()
    await move('main', 'bench')
    assert.equal((await plan()).invitations.some((entry) => entry.uid === 'member'), false)
    await move('main', 'red')
    assert.deepEqual((await plan()).invitations.find((entry) => entry.uid === 'member'), { uid: 'member', mainId: 'main' })
    await move('main', 'unassigned')
    assert.equal((await plan()).invitations.some((entry) => entry.uid === 'member'), true)
  })
})

describe('leader placements and safety', () => {
  beforeEach(() => initialize())
  for (const uid of ['leader', 'raid-leader']) {
    test(`${uid} can move before response without changing standing assignments`, async () => {
      await move('main', 'red', {}, uid)
      assert.deepEqual(ids(await plan(), 10, 'red'), ['main'])
      assert.equal((await guild.collection('teamAssignments').doc('main').get()).data().team, 'blue')
      assert.equal((await raid.collection('signups').doc('member').get()).exists, false)
    })
  }
  for (const uid of [null, 'stranger', 'member']) {
    test(`${uid} cannot initialize or edit (no role-preview override)`, async () => {
      await denied(initialize(uid), uid ? 'permission-denied' : 'unauthenticated')
      await denied(move('main', 'red', {}, uid), uid ? 'permission-denied' : 'unauthenticated')
    })
  }
  test('removed leaders are refused', async () => {
    await guild.collection('members').doc('leader').update({ role: 'Removed' })
    await denied(move('main', 'red'), 'permission-denied')
  })
  test('standing overflow may be promoted despite a different or missing sign-up character', async () => {
    const state = await plan()
    const blue = state.lineups[0].teams.find((team) => team.key === 'blue')
    blue.characterIds = blue.characterIds.filter((characterId) => characterId !== 'main')
    blue.overflowCharacterIds = [...(blue.overflowCharacterIds ?? []), 'main']
    await planningRef(raid).set(state)
    await respond('accept', 'alt')
    await move('main', 'red')
    assert.deepEqual(ids(await plan(), 10, 'red'), ['main'])
  })
  test('Absent overflow characters can be removed to unassigned without placement acknowledgment', async () => {
    const state = await plan()
    const blue = state.lineups[0].teams.find((team) => team.key === 'blue')
    blue.characterIds = blue.characterIds.filter((characterId) => characterId !== 'main')
    blue.overflowCharacterIds = [...(blue.overflowCharacterIds ?? []), 'main']
    await planningRef(raid).set(state)
    await respond('absent')
    await move('main', 'unassigned')
    const updated = await plan()
    assert(updated.lineups.every((lineup) => lineup.teams.every((team) =>
      !team.characterIds.includes('main') && !(team.overflowCharacterIds ?? []).includes('main'))))
    await synchronizePlanning(db, guild.id, raid.id)
    const reconciled = await plan()
    assert(reconciled.lineups.every((lineup) => lineup.teams.every((team) =>
      !team.characterIds.includes('main') && !(team.overflowCharacterIds ?? []).includes('main'))))
  })
  test('alt response leaves main in place; leader must remove it and select the alt', async () => {
    await respond('accept', 'alt')
    assert.deepEqual(ids(await plan(), 10, 'blue'), ['main'])
    await denied(move('main', 'red'), 'failed-precondition')
    await move('main', 'unassigned')
    await move('alt', 'blue')
    assert.deepEqual(ids(await plan(), 10, 'blue'), ['alt'])
  })
  test('unassigning an active character removes it from both active and overflow pools', async () => {
    await move('main', 'red')
    await move('main', 'unassigned')
    const state = await plan()
    const ten = state.lineups.find((lineup) => lineup.size === 10)
    assert(ten.teams.every((team) =>
      !team.characterIds.includes('main') && !(team.overflowCharacterIds ?? []).includes('main')))
  })
  test('ready alts cannot be placed before the member selects them', async () => {
    await denied(move('alt', 'red'), 'failed-precondition')
    await move('main', 'bench')
    assert.deepEqual((await plan()).lineups[0].bench, ['main'])
  })
  test('unready, foreign-linked or unlinked characters cannot be newly placed; existing can be removed', async () => {
    await guild.collection('characterReadiness').doc('main').set({ ready: false })
    await denied(move('main', 'red'), 'failed-precondition')
    await denied(move('unlinked', 'red'), 'failed-precondition')
    await move('main', 'unassigned')
    assert.deepEqual(ids(await plan(), 10, 'blue'), [])
  })
  test('legacy and incomplete checklist flags cannot bypass standing or scheduled placement', async () => {
    const ref = guild.collection('characterReadiness').doc('main')
    for (const record of [{ ready: true }, { ...readyRecord(), checklist: { ...readyRecord().checklist, raidKnowledge: false } }]) {
      await ref.set(record)
      await denied(move('main', 'red'), 'failed-precondition')
      for (const [size, team] of [[10, 'red'], [20, 'pink'], [40, 'brown']]) {
        await denied(changeStandingTeam(db, request({ size, characterId: 'main', team })), 'failed-precondition')
      }
    }
    await move('main', 'unassigned')
    await changeStandingTeam(db, request({ size: 20, characterId: 'main', team: null }))
    await ref.set(readyRecord())
    await move('main', 'red')
    await changeStandingTeam(db, request({ size: 20, characterId: 'main', team: 'pink' }))
  })
  test('saved level-60 characters can be placed in all sizes without weakening other safeguards', async () => {
    const ref = guild.collection('characterReadiness').doc('main')
    const partial = { ...readyRecord(), ready: false, checklist: { ...readyRecord().checklist, raidKnowledge: false } }
    await ref.set(partial)
    await denied(move('main', 'red', {}, 'member'), 'permission-denied')
    for (const [size, team] of [[10, 'red'], [20, 'pink'], [40, 'brown']]) {
      await changeStandingTeam(db, request({ size, characterId: 'main', team }))
      await move('main', team, { size })
      assert.deepEqual(ids(await plan(), size, team), size === 40 ? ['other', 'main'] : ['main'])
    }
    await ref.set({ ...partial, checklist: { ...partial.checklist, level60: false } })
    await denied(move('main', 'bench'), 'failed-precondition')
    await move('main', 'unassigned')
  })
  test('an invited member can select and place a level-60 alt with an incomplete checklist', async () => {
    const ref = guild.collection('characterReadiness').doc('alt')
    await ref.set({ ...readyRecord(), ready: false, checklist: { ...readyRecord().checklist, enchants: false } })
    await denied(move('alt', 'red'), 'failed-precondition')
    await respond('accept', 'alt')
    await move('alt', 'red')
    assert.deepEqual(ids(await plan(), 10, 'red'), ['alt'])
  })
  test('lineups are independent, and same player can appear on separate individual teams', async () => {
    await respond('accept', 'alt')
    await move('alt', 'red')
    assert.deepEqual(ids(await plan(), 10, 'blue'), ['main'])
    assert.deepEqual(ids(await plan(), 10, 'red'), ['alt'])
    assert.deepEqual(ids(await plan(), 20, 'green').sort(), ['main', 'other'])
    await denied(move('alt', 'blue'), 'failed-precondition')
    await denied(move('alt', 'brown', { size: 40 }), 'failed-precondition')
  })
  test('hard team capacity is checked on the server', async () => {
    const state = await plan()
    const batch = db.batch()
    const extras = Array.from({ length: 10 }, (_, index) => `extra-${index}`)
    for (const characterId of extras) batch.set(guild.collection('roster').doc(characterId), { name: characterId })
    state.lineups[0].teams.find((team) => team.key === 'red').characterIds = extras
    batch.set(planningRef(raid), state)
    await batch.commit()
    await denied(move('main', 'red'), 'failed-precondition')
  })
  test('only sizes present on the raid can be edited', async () => {
    await raid.update({ zones: [{ id: 'ten', name: 'Ten', size: 10 }] })
    await denied(move('main', 'green', { size: 20 }), 'failed-precondition')
  })
  test('stale revisions and concurrent leaders cannot overwrite one another', async () => {
    const revision = (await plan()).revision
    const results = await Promise.allSettled([move('main', 'red', { revision }), move('other', 'white', { revision })])
    assert.equal(results.filter((entry) => entry.status === 'fulfilled').length, 1)
    assert.equal(results.find((entry) => entry.status === 'rejected').reason.code, 'aborted')
  })
  for (const fields of [{ status: 'cancelled' }, { startsAt: Timestamp.fromMillis(0) }]) {
    test(`closed raid rejects editing ${Object.keys(fields)}`, async () => {
      await raid.update(fields)
      await denied(move('main', 'red'), 'failed-precondition')
    })
  }
  test('unsupported identity, bench credit and snapshot fields are rejected', async () => {
    for (const extra of [{ uid: 'member' }, { attendance: true }, { snapshot: {} }, { acknowledgeAbsence: 'true' }]) {
      await denied(move('main', 'red', extra), 'invalid-argument')
    }
  })
})

describe('responses, unavailable dates and placement serialization', () => {
  beforeEach(() => initialize())
  test('Absent clears every lineup and bench; subsequent explicit leader placement persists', async () => {
    await move('main', 'bench')
    await respond('absent')
    let state = await plan()
    assert(state.lineups.every((lineup) => !lineup.bench.includes('main') && lineup.teams.every((team) => !team.characterIds.includes('main'))))
    await denied(move('main', 'blue'), 'failed-precondition')
    await move('main', 'blue', { acknowledgeAbsence: true })
    await synchronizePlanning(db, guild.id, raid.id)
    state = await plan()
    assert.deepEqual(ids(state, 10, 'blue'), ['main'])
    assert.equal((await raid.collection('signups').doc('member').get()).data().status, 'absent')
  })
  test('new absence clears even an earlier explicit Absent override; removal never restores positions', async () => {
    await respond('absent')
    await move('main', 'blue', { acknowledgeAbsence: true })
    const entry = await addAbsence(db, request({ startDate: '2090-06-11', endDate: '2090-06-11' }, 'member'))
    assert.deepEqual(ids(await plan(), 10, 'blue'), [])
    await denied(respond(), 'failed-precondition')
    await move('main', 'red', { acknowledgeAbsence: true })
    await synchronizeRaid(db, guild.id, raid.id)
    assert.deepEqual(ids(await plan(), 10, 'red'), ['main'])
    await removeAbsence(db, request({ entryId: entry.id }, 'member'))
    assert.deepEqual(ids(await plan(), 10, 'red'), ['main'])
    assert.equal((await raid.collection('signups').doc('member').get()).data().status, 'absent')
  })
  test('all other response states preserve existing positions', async () => {
    for (const status of ['accept', 'tentative', 'late', 'bench']) {
      await respond(status)
      assert.deepEqual(ids(await plan(), 10, 'blue'), ['main'])
    }
  })
  test('rescheduling into an absence clears existing positions', async () => {
    await guild.collection('afkEntries').doc('later').set({ userId: 'member', startDate: '2090-06-12', endDate: '2090-06-12' })
    await raid.update({ date: '2090-06-12', startsAt: startInstant('2090-06-12', '21:00') })
    await synchronizeRaid(db, guild.id, raid.id)
    assert.deepEqual(ids(await plan(), 10, 'blue'), [])
  })
  test('concurrent absence and leader placement cannot silently resurrect an unacknowledged position', async () => {
    await Promise.allSettled([respond('absent'), move('main', 'red')])
    const state = await plan()
    assert(state.lineups.every((lineup) => lineup.teams.every((team) => !team.characterIds.includes('main'))))
  })
})
