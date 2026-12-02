import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { makeWho } from '../../src/shared/game/candidates.ts'
import { listingProgress } from '../../src/shared/game/completion.ts'
import { receivedBy, receivedEntry, receivedText } from '../../src/features/loot/alsoReceived.ts'
import { nightOf } from '../../src/features/loot/recentAwards.ts'

// Every name here is invented: this repository is public.
const roster = [
  { id: 'p-1', name: 'Jorren', surname: 'Ashvale', className: 'Warrior' },
  { id: 'p-2', name: 'Mirelle', className: 'Priest' },
  { id: 'p-3', name: 'Bram', surname: '  ', className: 'Rogue' },
]
const who = makeWho(roster)
const today = new Date('2026-12-01T12:00:00')
const night = (day: string) => nightOf(day, today)
const award = (recipient: string, overrides: Record<string, unknown> = {}) => ({ id: recipient, priorityId: 'pr1', item: 'Signet of the Deep Earth', recipient, awardedAt: '2026-11-28', ...overrides })

describe('who received an award outside the list', () => {
  it('is the roster\'s current full name for a character by id', () => {
    assert.equal(receivedBy(award('Jorr', { recipientId: 'p-1' }), who), 'Jorren Ashvale')
    assert.equal(receivedBy(award('Mirelle', { recipientId: 'p-2' }), who), 'Mirelle')
    assert.equal(receivedBy(award('Bram', { recipientId: 'p-3' }), who), 'Bram')
  })
  it('is the name the award was recorded with when it has no id, or an id the roster does not know', () => {
    assert.equal(receivedBy(award('Jorren'), who), 'Jorren')
    assert.equal(receivedBy(award('Tolvar Reed', { recipientId: 'p-gone' }), who), 'Tolvar Reed')
  })
})

describe('what the line says', () => {
  it('gives each award its decision and its raid night', () => {
    assert.equal(receivedEntry(award('Jorren', { recipientId: 'p-1', decision: 'roll' }), who, today), `Jorren Ashvale (Roll, ${night('2026-11-28')})`)
    assert.equal(receivedEntry(award('Mirelle', { recipientId: 'p-2', decision: 'council', awardedAt: '2026-11-30' }), who, today), `Mirelle (Council, ${night('2026-11-30')})`)
    assert.equal(receivedEntry(award('Mirelle', { decision: 'other' }), who, today), `Mirelle (Other, ${night('2026-11-28')})`)
  })
  it('leaves the decision out when the award has none', () => {
    assert.equal(receivedEntry(award('Mirelle'), who, today), `Mirelle (${night('2026-11-28')})`)
    assert.equal(receivedEntry(award('Mirelle', { decision: 'coin flip' }), who, today), `Mirelle (${night('2026-11-28')})`)
  })
  it('adds the year only for a night of another year', () => {
    assert.ok(!receivedEntry(award('Mirelle'), who, today).includes('2026'))
    assert.ok(receivedEntry(award('Mirelle', { awardedAt: '2025-12-30' }), who, today).includes('2025'))
  })
  it('lists the awards in the order given, which listingProgress makes the oldest first', () => {
    const list = { id: 'pr1', item: 'Signet of the Deep Earth', rankedPlayers: ['Mirelle'], rankedIds: ['p-2'] }
    const awards = [
      award('Bram', { recipientId: 'p-3', decision: 'council', awardedAt: '2026-11-30' }),
      award('Mirelle', { id: 'm2', recipientId: 'p-2', awardedAt: '2026-11-29' }),
      award('Jorren', { recipientId: 'p-1', decision: 'roll', awardedAt: '2026-11-28' }),
      award('Mirelle', { id: 'm1', recipientId: 'p-2', awardedAt: '2026-11-21' }),
      award('Tolvar', { status: 'removed', awardedAt: '2026-11-22' }),
    ]
    const { outside } = listingProgress(list, awards, undefined, who)
    assert.equal(receivedText(outside, who, today), `Jorren Ashvale (Roll, ${night('2026-11-28')}), Mirelle (${night('2026-11-29')}), Bram (Council, ${night('2026-11-30')})`)
    assert.equal(receivedText([], who, today), '')
  })
})
