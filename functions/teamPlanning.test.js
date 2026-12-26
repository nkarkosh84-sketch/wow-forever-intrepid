import assert from 'node:assert/strict'
import { test } from 'node:test'
import { Timestamp } from 'firebase-admin/firestore'
import { prepareTeamForUpcomingRaids } from './teamPlanning.js'

test('creation refuses a raid reaching its start during transaction preparation', async () => {
  const query = {}
  const planRef = {}
  const guild = { collection: () => ({ where: () => ({ limit: () => query }) }) }
  const raid = {
    data: () => ({ startsAt: Timestamp.fromMillis(2000) }),
    ref: { collection: () => ({ doc: () => planRef }) },
  }
  const tx = { get: async (ref) => ref === query
    ? { size: 1, docs: [raid] }
    : { exists: true, ref, data: () => ({ schemaVersion: 1, revision: 1, invitations: [], lineups: [{ size: 10, teams: [] }] }) } }
  const times = [1000, 1000, 2000]
  await assert.rejects(
    prepareTeamForUpcomingRaids(tx, guild, { key: 'new', size: 10, name: 'New', color: '#123456' }, () => times.shift()),
    (error) => error.code === 'failed-precondition' && /started/.test(error.message),
  )
})
