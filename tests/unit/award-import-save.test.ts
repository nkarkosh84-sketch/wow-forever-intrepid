import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type { AwardChanges, AwardRecord, NewImportedAward } from '../../src/guildApi.ts'
import { identifyRows, planImport, previewImport, type ImportChoices, type ImportContext, type SavedAward } from '../../src/features/loot/awardImport.ts'
import { isAlreadyImported, refusalText, resultCounts, saveImport, type ImportWriters } from '../../src/features/loot/awardImportSave.ts'
import { readSheet, SHEET_COLUMNS } from '../../src/features/loot/sheetReader.ts'

// Saving an import (LOOT-005, docs/design/award-import.md section 7). Invented names only.
const ROSTER = [
  { id: 'p-mirelle', name: 'Mirelle', surname: 'Dunmore' },
  { id: 'p-jorren', name: 'Jorren', surname: 'Ashvale' },
  { id: 'p-garrick-1', name: 'Garrick', surname: 'Vole' },
  { id: 'p-garrick-2', name: 'Garrick', surname: 'Vole' },
]
const HEADER = SHEET_COLUMNS.map((column) => column.header).join(',')
const context = (awards: SavedAward[] = []): ImportContext => ({ roster: ROSTER, awards, settings: {}, today: '2026-12-16' })

async function rowsOf(...lines: string[]) {
  const sheet = readSheet([HEADER, ...lines].join('\n'))
  assert.deepEqual(sheet.problems, [])
  return identifyRows(sheet.rows)
}

class AwardAlreadyImportedError extends Error {
  constructor() { super('This award was already imported.'); this.name = 'AwardAlreadyImportedError' }
}
const refused = () => Object.assign(new Error('Missing or insufficient permissions.'), { code: 'permission-denied' })

type Written = { kind: 'import'; award: NewImportedAward } | { kind: 'edit'; award: AwardRecord; changes: AwardChanges; reason: string }
function writers(fail: (id: string) => Error | undefined = () => undefined): ImportWriters & { written: Written[] } {
  const written: Written[] = []
  return {
    written,
    importAward: async (award) => { const error = fail(award.sourceId); if (error) throw error; written.push({ kind: 'import', award }) },
    correctAward: async (award, changes, reason) => { const error = fail(award.id); if (error) throw error; written.push({ kind: 'edit', award, changes, reason }) },
    removeAward: async (award, changes, reason) => { const error = fail(award.id); if (error) throw error; written.push({ kind: 'edit', award, changes: { ...changes, status: 'removed', removedReason: reason }, reason }) },
  }
}

describe('saveImport', () => {
  it('saves every planned row one at a time, and a refused row never stops the others', async () => {
    const rows = await rowsOf(
      '2026-12-09,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Roll,,',
      '2026-12-09,Mirelle Dunmore,Example Band,,Example Keep,First Boss,Council,,',
      '2026-12-09,Jorren Ashvale,Example Ring,,Example Keep,First Boss,Roll,,',
    )
    const plan = planImport(rows, context())
    const preview = previewImport(rows, context())
    const bad = rows[1].sourceId
    const out = writers((id) => (id === bad ? refused() : undefined))
    const progress: number[] = []
    const results = await saveImport(plan, preview, out, (done) => progress.push(done))
    assert.deepEqual(results.map((result) => [result.rowNo, result.kind]), [[2, 'saved'], [3, 'refused'], [4, 'saved']])
    assert.equal(results[1].text, "The app's rules refused it.")
    assert.deepEqual(out.written.map((write) => write.kind === 'import' && write.award.item), ['Example Helm', 'Example Ring'])
    assert.deepEqual(progress, [1, 2, 3])
  })

  it('reports a row another leader saved meanwhile as already imported (worked example 4)', async () => {
    const rows = await rowsOf('2026-12-09,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Roll,,')
    const results = await saveImport(planImport(rows, context()), previewImport(rows, context()), writers(() => new AwardAlreadyImportedError()))
    assert.deepEqual(results, [{ rowNo: 2, kind: 'already', text: 'already imported; saved meanwhile' }])
  })

  it('writes an answered conflict as an audited edit with the spreadsheet reason, and keeping writes nothing', async () => {
    const rows = await rowsOf(
      '2026-12-09,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Roll,won the roll-off,',
      '2026-12-09,Mirelle Dunmore,Example Band,,Example Keep,First Boss,Council,second pass,',
    )
    const [first, second] = previewImport(rows, context())
    assert.ok(first.award && second.award)
    const saved = [first.award, second.award].map((award): SavedAward => ({ ...award, id: award.sourceId, awardNote: '', priorityId: '', prioritySnapshot: [], councilNoteSnapshot: '', rev: 1 }))
    const choices: ImportChoices = { 2: { conflict: 'import' }, 3: { conflict: 'app' } }
    const out = writers()
    const results = await saveImport(planImport(rows, context(saved), choices), previewImport(rows, context(saved), choices), out)
    assert.deepEqual(results.map((result) => [result.rowNo, result.kind]), [[2, 'changed'], [3, 'kept']])
    assert.deepEqual(out.written, [{ kind: 'edit', award: saved[0], changes: { awardNote: 'won the roll-off' }, reason: 'Changed by an import from the spreadsheet' }])
  })

  it('says why every other row was not saved', async () => {
    const rows = await rowsOf(
      '2026-12-09,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Roll,,',
      '12/9/2026,Jorren Ashvale,Example Boots,,,,Roll,,',
      '2026-12-09,Disenchant,Example Cloak,,,,Roll,,',
      '2026-12-09,Garrick Vole,Example Gloves,,,,Roll,,',
      '2026-12-09,Mirelle Dunmore,Example Band,,,,Roll,,',
    )
    const [helm] = previewImport(rows, context())
    assert.ok(helm.award)
    const awards: SavedAward[] = [{ ...helm.award, id: helm.award.sourceId, priorityId: '', prioritySnapshot: [], councilNoteSnapshot: '', rev: 2 }]
    const choices: ImportChoices = { 6: { tick: false } }
    const results = await saveImport(planImport(rows, context(awards), choices), previewImport(rows, context(awards), choices), writers())
    assert.deepEqual(results, [
      { rowNo: 2, kind: 'already', text: 'already imported; changed in the app since' },
      { rowNo: 3, kind: 'skipped', text: 'Write the raid date as 2026-12-09.' },
      { rowNo: 4, kind: 'skipped', text: 'not recorded in the app yet' },
      { rowNo: 5, kind: 'skipped', text: 'no character picked' },
      { rowNo: 6, kind: 'skipped', text: 'not ticked' },
    ])
    assert.deepEqual(resultCounts(results), [{ kind: 'already', count: 1 }, { kind: 'skipped', count: 4 }])
  })

  it('says when and by whom an already imported award was changed in the app, once the Log entry is read', async () => {
    const rows = await rowsOf('2026-12-09,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Roll,,')
    const [helm] = previewImport(rows, context())
    assert.ok(helm.award)
    const awards: SavedAward[] = [{ ...helm.award, id: helm.award.sourceId, priorityId: '', prioritySnapshot: [], councilNoteSnapshot: '', rev: 2 }]
    const lastChanges = new Map([[helm.award.sourceId, { rev: 2, day: '2026-12-10', byName: 'Mirelle Dunmore', reason: 'Wrong night' }]])
    const read = { ...context(awards), lastChanges }
    const results = await saveImport(planImport(rows, read), previewImport(rows, read), writers())
    assert.deepEqual(results, [{ rowNo: 2, kind: 'already', text: 'already imported; changed in the app on 2026-12-10 by Mirelle Dunmore' }])
  })
})

describe('refusals', () => {
  it('tells an already imported award from any other error by its name', () => {
    assert.equal(isAlreadyImported(new AwardAlreadyImportedError()), true)
    assert.equal(isAlreadyImported(refused()), false)
    assert.equal(isAlreadyImported('AwardAlreadyImportedError'), false)
  })
  it('words a refusal plainly', () => {
    assert.equal(refusalText(refused()), "The app's rules refused it.")
    assert.equal(refusalText(Object.assign(new Error('x'), { code: 'unavailable' })), 'The app could not be reached. Try again.')
    assert.equal(refusalText(new Error('This row has no valid source id.')), 'This row has no valid source id.')
    assert.equal(refusalText(undefined), 'It could not be saved.')
  })
})
