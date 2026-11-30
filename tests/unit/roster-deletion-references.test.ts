import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { awardDeletionBlock, planningDeletionBlock, priorityDeletionBlock, requestDeletionBlock, signupDeletionBlock, snapshotAccountDeletionBlock, snapshotCharacterDeletionBlock, snapshotDeletionBlock, snapshotLineupDeletionBlock, snapshotManifestDeletionBlock } from '../../functions/rosterDeletionReferences.js'

describe('roster deletion references', () => {
  const target = 'character-one'
  test('blocks candidates by stable id, including hidden priorities and repeated ids', () => {
    assert.equal(priorityDeletionBlock({ hidden: true, rankedPlayers: ['A', 'A'], rankedIds: [target, target] }, target), 'referenced')
  })

  test('allows empty priorities and unrelated stable ids or explicit notes', () => {
    assert.equal(priorityDeletionBlock({ rankedPlayers: [] }, target), null)
    assert.equal(priorityDeletionBlock({ rankedPlayers: ['B', 'Note', 'Done'], rankedIds: ['other', '', '!'] }, target), null)
  })

  describe('roster deletion raid and request references', () => {
    const target = 'character-one'
    const lineup = { teams: [{ characterIds: ['other'] }], bench: [] }
    const plan = { schemaVersion: 1, lineups: [lineup], invitations: [{ uid: 'account', mainId: 'other' }] }

    test('finds working placements, bench entries and invitations', () => {
      assert.equal(planningDeletionBlock(plan, target), null)
      assert.equal(planningDeletionBlock({ ...plan, invitations: [{ uid: 'account', mainId: target }] }, target), 'referenced')
      assert.equal(planningDeletionBlock({ ...plan, lineups: [{ ...lineup, bench: [target] }] }, target), 'referenced')
      assert.equal(planningDeletionBlock({ ...plan, lineups: [{ ...lineup, teams: [{ characterIds: [target] }] }] }, target), 'referenced')
      assert.equal(planningDeletionBlock({ ...plan, lineups: [{ teams: [], bench: [null] }] }, target), 'unreadable')
      assert.equal(planningDeletionBlock(plan, ''), 'unreadable')
    })

    test('checks signups and pending request character and main IDs', () => {
      assert.equal(signupDeletionBlock({ characterId: target }, target), 'referenced')
      assert.equal(signupDeletionBlock({}, target), 'unreadable')
      assert.equal(requestDeletionBlock({ status: 'pending', kind: 'create-alt', characterId: 'alt', mainId: target }, target), 'referenced')
      assert.equal(requestDeletionBlock({ status: 'pending', kind: 'rename', characterId: target, mainId: 'main' }, target), 'referenced')
      assert.equal(requestDeletionBlock({ status: 'pending', kind: 'rename', characterId: 'other' }, target), 'unreadable')
      assert.equal(requestDeletionBlock({ status: 'pending', kind: 'unknown', characterId: 'other', mainId: 'main' }, target), 'unreadable')
      assert.equal(requestDeletionBlock({ status: 'approved', characterId: target }, target), null)
      assert.equal(requestDeletionBlock({ status: 'unexpected' }, target), 'unreadable')
    })

    test('protects immutable snapshot lineups and account records', () => {
      assert.equal(snapshotLineupDeletionBlock(lineup, target), null)
      assert.equal(snapshotLineupDeletionBlock({ ...lineup, bench: [target] }, target), 'referenced')
      assert.equal(snapshotLineupDeletionBlock({ teams: [{ characterIds: [target] }], bench: [] }, target), 'referenced')
      assert.equal(snapshotLineupDeletionBlock({ teams: [], bench: [''] }, target), 'unreadable')
      assert.equal(snapshotAccountDeletionBlock({ invitationMainId: target, signup: null }, target), 'referenced')
      assert.equal(snapshotAccountDeletionBlock({ invitationMainId: null, signup: { characterId: target } }, target), 'referenced')
      assert.equal(snapshotAccountDeletionBlock({ invitationMainId: null, signup: { characterId: 'other' } }, target), null)
      assert.equal(snapshotAccountDeletionBlock({ invitationMainId: 4, signup: null }, target), 'unreadable')
      assert.equal(snapshotAccountDeletionBlock({}, target), 'unreadable')
    })

    test('protects snapshot characters and their recorded main links', () => {
      assert.equal(snapshotCharacterDeletionBlock({ id: target, mainId: null }, target, target), 'referenced')
      assert.equal(snapshotCharacterDeletionBlock({ id: 'alt', mainId: target }, 'alt', target), 'referenced')
      assert.equal(snapshotCharacterDeletionBlock({ id: 'other', mainId: null }, 'other', target), null)
      assert.equal(snapshotCharacterDeletionBlock({ id: 'other' }, 'other', target), 'unreadable')
      assert.equal(snapshotCharacterDeletionBlock({ id: target, mainId: null }, 'other', target), 'unreadable')
    })

    test('refuses unresolved captures and malformed snapshot manifests', () => {
      assert.equal(snapshotManifestDeletionBlock(undefined), null)
      assert.equal(snapshotManifestDeletionBlock({ schemaVersion: 1, status: 'capturing' }), 'capture-unresolved')
      assert.equal(snapshotManifestDeletionBlock({ schemaVersion: 1, status: 'failed' }), 'capture-unresolved')
      assert.equal(snapshotManifestDeletionBlock({ schemaVersion: 1, status: 'complete', counts: { characters: 2, accounts: 1, lineups: 1 } }), null)
      for (const manifest of [null, {}, { schemaVersion: 1, status: 'other' }, { schemaVersion: 1, status: 'complete' }, { schemaVersion: 1, status: 'complete', counts: { characters: -1, accounts: 1, lineups: 1 } }]) {
        assert.equal(snapshotManifestDeletionBlock(manifest), 'unreadable')
      }
    })

    test('checks the complete snapshot and refuses missing or orphaned records', () => {
      const records = {
        characters: [{ id: 'other', data: { id: 'other', mainId: null } }],
        accounts: [{ id: 'account', data: { invitationMainId: null, signup: null } }],
        lineups: [{ id: '10', data: lineup }],
      }
      const manifest = { schemaVersion: 1, status: 'complete', counts: { characters: 1, accounts: 1, lineups: 1 } }
      assert.equal(snapshotDeletionBlock(manifest, records, target), null)
      assert.equal(snapshotDeletionBlock(manifest, { ...records, characters: [{ id: 'other', data: { id: 'other', mainId: target } }] }, target), 'referenced')
      assert.equal(snapshotDeletionBlock(manifest, { ...records, accounts: [] }, target), 'unreadable')
      assert.equal(snapshotDeletionBlock(undefined, records, target), 'unreadable')
      assert.equal(snapshotDeletionBlock(undefined, { characters: [], accounts: [], lineups: [] }, target), null)
      assert.equal(snapshotDeletionBlock({ ...manifest, counts: { ...manifest.counts, characters: 2 } }, { ...records, characters: [...records.characters, ...records.characters] }, target), 'unreadable')
      assert.equal(snapshotDeletionBlock({ schemaVersion: 1, status: 'capturing' }, records, target), 'capture-unresolved')
    })
  })
  test('blocks every deletion for legacy or mismatched name-only lists', () => {
    for (const priority of [
      { rankedPlayers: ['A'] },
      { rankedPlayers: ['A'], rankedIds: [] },
      { rankedPlayers: ['A', 'B'], rankedIds: [target] },
    ]) assert.equal(priorityDeletionBlock(priority, target), 'ambiguous')
  })
  test('fails closed on unreadable priority records', () => {
    for (const priority of [null, {}, { rankedPlayers: [42] }, { rankedPlayers: ['A'], rankedIds: ['bad/id'] }]) {
      assert.equal(priorityDeletionBlock(priority, target), 'unreadable')
    }
  })
  test('blocks both active and removed awards for the recipient and immutable candidate snapshots', () => {
    assert.equal(awardDeletionBlock({ recipientId: target, status: 'removed' }, target), 'referenced')
    assert.equal(awardDeletionBlock({ recipientId: 'other', prioritySnapshot: ['A'], prioritySnapshotIds: [target] }, target), 'referenced')
  })
  test('allows unrelated manual awards and stable snapshots', () => {
    assert.equal(awardDeletionBlock({ recipientId: 'other', decision: 'roll' }, target), null)
    assert.equal(awardDeletionBlock({ recipientId: 'other', priorityId: 'priority', prioritySnapshot: ['A', 'Note'], prioritySnapshotIds: ['other', ''] }, target), null)
    assert.equal(awardDeletionBlock({ recipientId: 'other', priorityId: 'priority', prioritySnapshot: [] }, target), null)
  })
  test('blocks all deletion for legacy recipients and legacy snapshots', () => {
    assert.equal(awardDeletionBlock({ recipient: 'A' }, target), 'ambiguous')
    assert.equal(awardDeletionBlock({ recipientId: 'other', priorityId: 'priority', prioritySnapshot: ['A'] }, target), 'ambiguous')
    assert.equal(awardDeletionBlock({ recipientId: 'other', prioritySnapshot: ['A', 'B'], prioritySnapshotIds: ['other'] }, target), 'ambiguous')
  })
  test('fails closed on malformed award references', () => {
    for (const award of [null, { recipientId: 7 }, { recipientId: 'bad/id' }, { recipientId: 'other', priorityId: 'priority' }, { recipientId: 'other', prioritySnapshot: [3] }]) {
      assert.equal(awardDeletionBlock(award, target), 'unreadable')
    }
  })
})
