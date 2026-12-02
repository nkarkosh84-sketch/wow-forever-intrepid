import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { provenanceLine, saverName, sourceWords } from '../../src/features/loot/provenance.ts'

// Where an imported award came from (LOOT-005, docs/design/award-import.md section 4). Invented names.
describe('provenanceLine', () => {
  it('says where, by whom, when it was decided and who wrote the row', () => {
    assert.equal(provenanceLine({ sourceKind: 'sheet', awardedAt: '2026-12-09', recordedBy: 'Mirelle Dunmore' }, 'Jorren Ashvale'), 'Imported from the spreadsheet by Jorren Ashvale · decided 2026-12-09 · recorded by Mirelle Dunmore')
  })
  it('leaves out what it does not know', () => {
    assert.equal(provenanceLine({ sourceKind: 'sheet', awardedAt: '2026-12-09' }), 'Imported from the spreadsheet · decided 2026-12-09')
    assert.equal(provenanceLine({ sourceKind: 'addon', awardedAt: '2026-12-09', recordedBy: '  ' }, ' '), 'Imported from the addon · decided 2026-12-09')
  })
  it('says nothing for an award recorded in the app, or an odd source', () => {
    assert.equal(provenanceLine({ awardedAt: '2026-12-09' }, 'Jorren Ashvale'), undefined)
    assert.equal(provenanceLine({ sourceKind: 'paper', awardedAt: '2026-12-09' }, 'Jorren Ashvale'), undefined)
    assert.equal(sourceWords(undefined), undefined)
  })
})

describe('saverName', () => {
  const viewer = { uid: 'uid-a', displayName: 'Garrick Vole' }
  const members = [{ id: 'uid-b', displayName: 'Mirelle Dunmore' }]
  it('names the viewer, or a member the list has', () => {
    assert.equal(saverName('uid-a', viewer, []), 'Garrick Vole')
    assert.equal(saverName('uid-b', viewer, members), 'Mirelle Dunmore')
  })
  it('leaves the name out when it cannot tell', () => {
    assert.equal(saverName('uid-c', viewer, members), undefined)
    assert.equal(saverName(undefined, viewer, members), undefined)
    assert.equal(saverName('', viewer, members), undefined)
  })
})
