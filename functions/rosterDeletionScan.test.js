import assert from 'node:assert/strict'
import { after, beforeEach, describe, test } from 'node:test'
import { randomUUID } from 'node:crypto'
import { deleteApp, initializeApp } from 'firebase-admin/app'
import { getFirestore } from 'firebase-admin/firestore'
import { scanRosterDeletionReferences } from './rosterDeletionScan.js'

const host = process.env.FIRESTORE_EMULATOR_HOST
if (!host || !/^(127\.0\.0\.1|localhost):\d+$/.test(host)) throw new Error('Server tests require a local Firestore emulator.')
const app = initializeApp({ projectId: 'demo-intrepid' }, 'roster-deletion-scan-tests')
const db = getFirestore(app)
let guild
const scan = (characterId = 'target') => db.runTransaction((tx) => scanRosterDeletionReferences(tx, guild, characterId))
const set = (path, data) => db.doc(`${guild.path}/${path}`).set(data)
const rejects = (operation, text, code = 'failed-precondition') => assert.rejects(operation, (error) => error.code === code && error.message.includes(text))
const emptyPlan = { schemaVersion: 1, lineups: [{ teams: [{ characterIds: [] }], bench: [] }], invitations: [] }

beforeEach(() => {
  guild = db.collection('guilds').doc(`deletion-scan-${randomUUID()}`)
})
after(() => deleteApp(app))

describe('transactional roster deletion dependency scan', () => {
  test('allows empty and unrelated readable dependencies', async () => {
    await Promise.all([
      set('lootPriorities/priority', { rankedPlayers: ['Invented'], rankedIds: ['other'] }),
      set('awards/award', { recipientId: 'other' }),
      set('characterRequests/request', { status: 'pending', kind: 'rename', characterId: 'other', mainId: 'other' }),
      set('raids/raid', { name: 'Invented raid' }),
      set('raids/raid/planning/working', emptyPlan),
      set('raids/raid/signups/account', { characterId: 'other' }),
    ])
    await scan()
  })

  test('blocks stable and ambiguous loot even when unrelated to the character', async () => {
    await set('lootPriorities/priority', { rankedPlayers: ['Invented'] })
    await rejects(scan(), 'ambiguous legacy')
    await set('lootPriorities/priority', { rankedPlayers: ['Invented'], rankedIds: ['target'] })
    await rejects(scan(), 'Loot priorities references')
    await set('lootPriorities/priority', { rankedPlayers: [] })
    await set('awards/award', { recipientId: 'other', prioritySnapshot: ['Invented'], prioritySnapshotIds: ['target'] })
    await rejects(scan(), 'Loot awards references')
    await set('awards/award', { recipient: 'Invented' })
    await rejects(scan(), 'ambiguous legacy')
  })

  for (const collection of ['teamAssignments', 'teamAssignments20', 'teamAssignments40']) {
    test(`blocks an existing ${collection} record`, async () => {
      await set(`${collection}/target`, { team: 'invented' })
      await rejects(scan(), 'Standing team assignment references')
    })
  }

  test('blocks pending requests by main and character ID, but not completed requests', async () => {
    await set('characterRequests/request', { status: 'pending', kind: 'create-alt', mainId: 'target', characterId: 'other' })
    await rejects(scan(), 'Character requests references')
    await set('characterRequests/request', { status: 'pending', kind: 'rename', mainId: 'other', characterId: 'target' })
    await rejects(scan(), 'Character requests references')
    await set('characterRequests/request', { status: 'approved', mainId: 'target', characterId: 'target' })
    await scan()
  })

  test('checks working plans and signups for every raid', async () => {
    await set('raids/raid', { name: 'Invented raid' })
    await set('raids/raid/planning/working', { ...emptyPlan, invitations: [{ uid: 'account', mainId: 'target' }] })
    await rejects(scan(), 'scheduled raid roster references')
    await set('raids/raid/planning/working', emptyPlan)
    await set('raids/raid/signups/account', { characterId: 'target' })
    await rejects(scan(), 'Raid signups references')
    await set('raids/raid/signups/account', {})
    await rejects(scan(), 'Raid signups contains unreadable')
  })

  test('refuses detaching an alt referenced by a raid lineup or signup', async () => {
    await set('raids/raid', { name: 'Invented raid' })
    await set('raids/raid/planning/working', { ...emptyPlan, lineups: [{ teams: [{ characterIds: ['alt'] }], bench: [] }] })
    await rejects(db.runTransaction((tx) => scanRosterDeletionReferences(tx, guild, 'target', ['alt'])), 'scheduled raid roster references')
    await set('raids/raid/planning/working', emptyPlan)
    await set('raids/raid/signups/account', { characterId: 'alt' })
    await rejects(db.runTransaction((tx) => scanRosterDeletionReferences(tx, guild, 'target', ['alt'])), 'Raid signups references')
  })

  test('unknown raid fields cannot hide legacy character references', async () => {
    await set('raids/raid', { name: 'Invented raid', rosterSnapshot: ['target'] })
    await rejects(scan(), 'raid record contains unreadable')
    await set('raids/raid', { name: 'Invented raid', unexpected: { characterId: 'target' } })
    await rejects(scan(), 'raid record contains unreadable')
    await set('raids/raid', { name: 'Invented raid', status: 'complete' })
    await scan()
  })

  test('checks snapshot records and refuses incomplete or unresolved captures', async () => {
    await set('raids/raid', { name: 'Invented raid' })
    const root = 'raids/raid/snapshots/start'
    await set(root, { schemaVersion: 1, status: 'capturing' })
    await rejects(scan(), 'unresolved snapshot capture')
    await set(root, { schemaVersion: 1, status: 'complete', counts: { characters: 1, lineups: 0, accounts: 0 } })
    await rejects(scan(), 'unreadable or incomplete')
    await set(`${root}/characters/other`, { id: 'other', mainId: 'target' })
    await rejects(scan(), 'raid-start snapshot references')
    await set(`${root}/characters/other`, { id: 'other', mainId: null })
    await scan()
  })

  test('fails explicitly instead of scanning a truncated dependency collection', async () => {
    const batch = db.batch()
    for (let index = 0; index < 500; index++) {
      batch.set(guild.collection('lootPriorities').doc(`priority-${index}`), { rankedPlayers: [] })
    }
    await batch.commit()
    await set('lootPriorities/priority-over-limit', { rankedPlayers: [] })
    await rejects(scan(), 'collection exceeds the scan limit', 'resource-exhausted')
  })
})
