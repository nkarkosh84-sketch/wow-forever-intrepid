import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { Timestamp } from 'firebase/firestore'
import { confirmationMatches, deletionConfirmation, readRosterDeletionEntry } from '../../src/features/roster/deletion.ts'
import type { PlayerRecord } from '../../src/shared/game/players.ts'

const main: PlayerRecord = { id: 'main', name: 'Invented', surname: 'Example', className: 'Mage', specialization: 'Frost', role: 'Ranged', linkedUid: 'account' }
const alt: PlayerRecord = { id: 'alt', name: 'Invented Alt', className: 'Mage', specialization: 'Frost', role: 'Ranged', mainId: 'main' }

describe('roster deletion confirmation', () => {
  test('captures the linked account and all direct alts in stable ID order', () => {
    const second = { ...alt, id: 'alt-two' }
    const expected = deletionConfirmation(main, [second, main, alt])
    assert.deepEqual(expected, { characterId: 'main', expectedName: 'Invented', expectedSurname: 'Example', expectedClassName: 'Mage', expectedSpecialization: 'Frost', expectedRole: 'Ranged', expectedMainId: null, expectedLinkedUid: 'account', expectedAltIds: ['alt', 'alt-two'] })
    assert.equal(confirmationMatches(expected, [main, alt, second]), true)
  })

  test('requires a new confirmation when the character, account or alt set changes', () => {
    const expected = deletionConfirmation(main, [main, alt])
    for (const roster of [
      [alt], [{ ...main, name: 'Different' }, alt], [{ ...main, surname: 'Different' }, alt],
      [{ ...main, linkedUid: 'other' }, alt], [{ ...main, mainId: 'other' }, alt],
      [{ ...main, className: 'Warrior' }, alt], [{ ...main, specialization: 'Fire' }, alt],
      [{ ...main, role: 'Healer' }, alt], [main], [main, alt, { ...alt, id: 'another' }],
    ]) assert.equal(confirmationMatches(expected, roster), false)
  })
})

describe('roster deletion log validation', () => {
  const entry = {
    characterId: 'main', name: 'Invented', surname: 'Example', className: 'Mage', specialization: 'Frost',
    role: 'Ranged', mainId: null, linkedUid: 'account', detachedAltIds: ['alt'], deletedBy: 'leader',
    deletedAt: Timestamp.fromMillis(123456),
  }
  test('accepts a complete server event and preserves its recorded details', () => {
    assert.deepEqual(readRosterDeletionEntry('event', entry), { id: 'event', ...entry, deletedAt: new Date(123456) })
  })
  test('refuses incomplete or malformed events instead of presenting a partial history', () => {
    for (const value of [
      { ...entry, deletedAt: null }, { ...entry, deletedBy: '' }, { ...entry, detachedAltIds: ['alt', 'alt'] },
      { ...entry, detachedAltIds: [null] }, { ...entry, linkedUid: undefined }, { ...entry, mainId: 7 },
    ]) assert.equal(readRosterDeletionEntry('event', value), null)
  })
})
