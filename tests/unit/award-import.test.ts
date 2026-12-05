import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { describe, it } from 'node:test'
import {
  answerAllConflicts, appChangeText, BEFORE_CURRENT_PHASE, BEFORE_DATED_PHASES, conflictChanges, copyControl, copyNoOf, IMPORT_INTO_FINISHED_PHASE, IMPORT_REASONS, identifyRows, importKey, importPhase,
  importSummary, lastChangeIds, lastChangesOf, matchCharacter, newCopyChoice, nextFreeSourceId, planImport, previewImport, recordedByShown, rowFields, sheetHash, sheetKey,
  type IdentifiedRow, type ImportChoices, type ImportContext, type NewImportedAward, type PreviewRow, type SavedAward,
} from '../../src/features/loot/awardImport.ts'
import { readSheet, SHEET_COLUMNS, type SheetCells } from '../../src/features/loot/sheetReader.ts'
import { manualAwardCreateFields } from '../../src/shared/game/lootAudit.ts'
import { awardDeletionBlock } from '../../functions/rosterDeletionReferences.js'

// The award import's model (LOOT-005, docs/design/award-import.md sections 3 to 7). The roster is the worked examples' (section 6): Mirelle Dunmore
// and Jorren Ashvale, both with surnames, and two entries called Garrick Vole; plus Tamsin, who has no surname. Invented names only.
const ROSTER = [
  { id: 'p-mirelle', name: 'Mirelle', surname: 'Dunmore', className: 'Priest' },
  { id: 'p-jorren', name: 'Jorren', surname: 'Ashvale', className: 'Warrior' },
  { id: 'p-garrick-1', name: 'Garrick', surname: 'Vole', className: 'Rogue' },
  { id: 'p-garrick-2', name: 'Garrick', surname: 'Vole', className: 'Mage' },
  { id: 'p-tamsin', name: 'Tamsin', className: 'Druid' },
]
const TODAY = '2026-12-16'
const HEADER = SHEET_COLUMNS.map((column) => column.header).join(',')
// The worked examples' rows: Raid date, Character, Item, Item ID, Dungeon or raid, Boss, Decided by, Note, Recorded by.
const CASE_1 = '2026-12-09,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Roll,,'

const context = (awards: SavedAward[] = [], overrides: Partial<ImportContext> = {}): ImportContext => ({ roster: ROSTER, awards, settings: {}, today: TODAY, ...overrides })

async function rowsOf(...lines: string[]): Promise<IdentifiedRow[]> {
  const sheet = readSheet([HEADER, ...lines].join('\n'))
  assert.deepEqual(sheet.problems, [])
  return identifyRows(sheet.rows)
}

async function preview(lines: string[], awards: SavedAward[] = [], choices: ImportChoices = {}, overrides: Partial<ImportContext> = {}): Promise<PreviewRow[]> {
  return previewImport(await rowsOf(...lines), context(awards, overrides), choices)
}

/** The award as the app holds it once saved (importAward adds rev, createdBy and createdAt; the reader fills the fields a manual award lacks). */
const saved = (award: NewImportedAward, overrides: Partial<SavedAward> = {}): SavedAward => ({ priorityId: '', prioritySnapshot: [], councilNoteSnapshot: '', rev: 1, createdBy: 'uid-leader-a', ...award, id: award.sourceId, ...overrides })

/** A Record loot award (no import fields), with a random-looking id. */
const byHand = (overrides: Partial<SavedAward> = {}): SavedAward => ({
  id: 'kQ3fRecordLoot01', priorityId: '', prioritySnapshot: [], councilNoteSnapshot: '', item: 'Example Helm', encounter: 'Example Keep · First Boss',
  recipient: 'Jorren', recipientId: 'p-jorren', awardedAt: '2026-12-09', awardNote: '', decision: 'roll', phaseNo: 0, rev: 1, createdBy: 'uid-leader-a', ...overrides,
})

async function importedCase1(): Promise<NewImportedAward> {
  const [row] = await preview([CASE_1])
  assert.ok(row.award)
  return row.award
}

describe('matching a character (design section 3, exchange-v0 section 2)', () => {
  it('matches the first name and surname after trimming, collapsing spaces and lowercasing ASCII letters', () => {
    for (const typed of ['Jorren Ashvale', 'jorren ashvale', '  JORREN    Ashvale  ']) {
      const match = matchCharacter(typed, ROSTER)
      assert.equal(match.kind === 'found' ? match.player.id : match.kind, 'p-jorren', typed)
    }
  })
  it('never matches on the first name alone', () => {
    assert.deepEqual(matchCharacter('Mirelle', ROSTER), { kind: 'none' })
    assert.deepEqual(matchCharacter('Jorren', ROSTER), { kind: 'none' })
  })
  it('matches nothing to a roster entry with no surname, or a blank one', () => {
    assert.deepEqual(matchCharacter('Tamsin', ROSTER), { kind: 'none' })
    assert.deepEqual(matchCharacter('Tamsin', [{ id: 'p-t', name: 'Tamsin', surname: '   ' }]), { kind: 'none' })
  })
  it('matches nobody when two roster entries share the full name', () => {
    assert.deepEqual(matchCharacter('Garrick Vole', ROSTER), { kind: 'tie' })
  })
  it('lowercases ASCII letters only: other letters have to match exactly, case included', () => {
    const roster = [{ id: 'p-zoe', name: 'Zoë', surname: 'Ærinwald' }]
    assert.equal(matchCharacter('ZOë Ærinwald', roster).kind, 'found')
    assert.equal(matchCharacter('zoë ærinwald', roster).kind, 'none')
    assert.equal(importKey('  Zoë   ÆRINWALD '), 'zoë Ærinwald')
  })
  it('skips Disenchant and Guild bank, in any case', () => {
    for (const typed of ['Disenchant', 'DISENCHANT', 'guild bank', 'Guild  Bank']) assert.deepEqual(matchCharacter(typed, ROSTER), { kind: 'skip' }, typed)
    assert.deepEqual(matchCharacter('Disenchanted', ROSTER), { kind: 'none' })
  })
})

describe('a row as an award (design section 3)', () => {
  const cells = (overrides: Partial<SheetCells> = {}): SheetCells => ({ raidDate: '2026-12-09', character: 'Jorren Ashvale', item: 'Example Helm', itemId: '', dungeon: 'Example Keep', boss: 'First Boss', decidedBy: 'Roll', note: '', recordedBy: '', ...overrides })
  const problems = (overrides: Partial<SheetCells>) => rowFields(cells(overrides), TODAY).problems

  it('is a manual award with the import fields: the roster name, "dungeon · boss", the raid date and the stored decision', async () => {
    const [row] = await preview(['2026-12-09,Jorren Ashvale,Example Band,900002,Example Keep,Second Boss,COUNCIL,won the roll-off,Mirelle Dunmore'])
    assert.equal(row.category, 'new')
    assert.deepEqual(row.award, {
      item: 'Example Band', encounter: 'Example Keep · Second Boss', recipient: 'Jorren', recipientId: 'p-jorren', awardedAt: '2026-12-09', awardNote: 'won the roll-off',
      decision: 'council', phaseNo: 0, sourceKind: 'sheet', sourceId: row.sourceId, itemId: 900002, recordedBy: 'Mirelle Dunmore',
    })
    assert.deepEqual(row.character, { id: 'p-jorren', fullName: 'Jorren Ashvale', how: 'roster' })
  })
  it('has every field Record loot writes, and leaves out an empty Item ID and Recorded by', async () => {
    const award = await importedCase1()
    assert.deepEqual(Object.keys(award).filter((key) => !['sourceKind', 'sourceId'].includes(key)).sort(), [...manualAwardCreateFields].sort())
    assert.equal('priorityId' in award || 'prioritySnapshot' in award || 'status' in award, false)
  })
  it('takes the recipient from the roster, never the typed text', async () => {
    const [row] = await preview(['2026-12-09,  jorren   ASHVALE ,Example Helm,,,,Roll,,'])
    assert.equal(row.award?.recipient, 'Jorren')
  })
  it('reads Decided by in any case as the value the app stores', () => {
    assert.deepEqual(['Roll', 'roll', 'COUNCIL', 'oThEr'].map((decidedBy) => rowFields(cells({ decidedBy }), TODAY).fields.decision), ['roll', 'roll', 'council', 'other'])
  })
  it('joins the place as Record loot does: a dungeon with no boss keeps its separator, a boss alone stands as it is', () => {
    assert.equal(rowFields(cells({ boss: '' }), TODAY).fields.encounter, 'Example Keep ·')
    assert.equal(rowFields(cells({ dungeon: '' }), TODAY).fields.encounter, 'First Boss')
    assert.equal(rowFields(cells({ dungeon: '', boss: '' }), TODAY).fields.encounter, '')
  })
  it('keeps the raid date as written, today included, and never fills it in with today', () => {
    assert.equal(rowFields(cells({ raidDate: TODAY }), TODAY).fields.awardedAt, TODAY)
    assert.deepEqual(problems({ raidDate: '' }), ['Write the raid date as 2026-12-09.'])
  })
  it('reads the item ID as a number, leading zeros and all', () => {
    assert.equal(rowFields(cells({ itemId: '0900002' }), TODAY).fields.itemId, 900002)
    assert.equal(rowFields(cells({ itemId: '100000000' }), TODAY).fields.itemId, 100_000_000)
  })

  describe('error texts', () => {
    it('Character', () => assert.deepEqual(problems({ character: '' }), ['Write who received it in Character.']))
    it('Item', () => {
      assert.deepEqual(problems({ item: '' }), ['Enter the item.'])
      assert.deepEqual(problems({ item: 'x'.repeat(121) }), ['The item can be up to 120 characters.'])
      assert.deepEqual(problems({ item: 'x'.repeat(120) }), [])
    })
    it('Dungeon or raid and Boss', () => {
      assert.deepEqual(problems({ dungeon: 'x'.repeat(100), boss: 'y'.repeat(20) }), ['The dungeon and boss can be up to 120 characters together.'])
      assert.deepEqual(problems({ dungeon: 'Example · Keep' }), ['The dungeon\'s name cannot contain “·”.'])
      assert.deepEqual(problems({ dungeon: '', boss: 'Example Keep · First Boss' }), [], 'a whole "dungeon · boss" typed as the boss still works')
    })
    it('Raid date', () => {
      for (const raidDate of ['12/9/2026', '2026-12-9', '2026-02-30', 'December 9', '']) assert.deepEqual(problems({ raidDate }), ['Write the raid date as 2026-12-09.'], raidDate)
      assert.deepEqual(problems({ raidDate: '2026-12-17' }), ['The raid date is in the future.'])
    })
    it('Decided by', () => {
      for (const decidedBy of ['Dice', 'need', '']) assert.deepEqual(problems({ decidedBy }), ['Write Roll, Council or Other in Decided by.'], decidedBy)
    })
    it('Note', () => {
      assert.deepEqual(problems({ note: 'x'.repeat(501) }), ['The note can be up to 500 characters.'])
      assert.deepEqual(problems({ note: 'x'.repeat(500) }), [])
    })
    it('Item ID', () => {
      for (const itemId of ['abc', '12.5', '900,002', '1e5']) assert.deepEqual(problems({ itemId }), ['The item ID must be a whole number.'], itemId)
      for (const itemId of ['0', '-4', '100000001']) assert.deepEqual(problems({ itemId }), ['The item ID must be from 1 to 100,000,000.'], itemId)
    })
    it('Recorded by', () => {
      assert.deepEqual(problems({ recordedBy: 'x'.repeat(61) }), ['Recorded by can be up to 60 characters.'])
      assert.deepEqual(problems({ recordedBy: 'x'.repeat(60) }), [])
    })
    it('lists every problem of a row, and the preview shows the first as its reason', async () => {
      const [row] = await preview(['12/9/2026,Jorren Ashvale,,,,,Dice,,'])
      assert.equal(row.category, 'error')
      assert.deepEqual(row.problems, ['Enter the item.', 'Write the raid date as 2026-12-09.', 'Write Roll, Council or Other in Decided by.'])
      assert.equal(row.reason, 'Enter the item.')
      assert.equal(row.tickable, false)
    })
    it('a row with text past the last column', async () => {
      const [row] = await preview([`${CASE_1},stray`])
      assert.deepEqual(row.problems, ['This row has more cells than the header has columns.'])
    })
  })
})

describe('the phase an import goes in (design section 9 item 4)', () => {
  // Phase 0 started 2026-10-01, phase 1 on 2026-11-01, and the current phase, 2, on 2026-12-01.
  const settings = { phaseHistory: ['Phase 1', 'Phase 2'], phaseStarts: ['2026-10-01', '2026-11-01', '2026-12-01'] }

  it('is allowed into a finished phase, as designed (not yet approved by the maintainer)', () => {
    assert.equal(IMPORT_INTO_FINISHED_PHASE, true)
  })
  it('is the phase the raid date falls in, by the phase start dates', () => {
    assert.deepEqual(importPhase(settings, '2026-12-09'), { phaseNo: 2 })
    assert.deepEqual(importPhase(settings, '2026-12-01'), { phaseNo: 2 })
    assert.deepEqual(importPhase(settings, '2026-11-30'), { phaseNo: 1 })
    assert.deepEqual(importPhase(settings, '2026-10-05'), { phaseNo: 0 })
    assert.deepEqual(importPhase(settings, '2026-09-01'), { phaseNo: 0 }, 'before the first phase started, nothing else could hold it')
  })
  it('is never a phase after the current one', () => {
    assert.deepEqual(importPhase(settings, '2027-06-01'), { phaseNo: 2 })
  })
  it('is the current phase when no phase has a start date', () => {
    assert.deepEqual(importPhase({ phaseHistory: ['Phase 1'] }, '2026-01-01'), { phaseNo: 1 })
    assert.deepEqual(importPhase({}, '2026-12-09'), { phaseNo: 0 })
  })
  it('is refused before every dated phase when an undated one could hold the date', () => {
    assert.deepEqual(importPhase({ phaseHistory: ['Phase 1', 'Phase 2'], phaseStarts: ['', '', '2026-12-01'] }, '2026-11-15'), { problem: BEFORE_DATED_PHASES })
  })
  it('is only the current phase when saving into a finished phase is not allowed, with the design\'s text for an older date', () => {
    assert.equal(BEFORE_CURRENT_PHASE, 'This raid date is before the current phase started. It can be imported when saving into a finished phase is allowed.')
    assert.deepEqual(importPhase(settings, '2026-11-30', false), { problem: BEFORE_CURRENT_PHASE })
    assert.deepEqual(importPhase(settings, '2026-12-09', false), { phaseNo: 2 })
    assert.deepEqual(importPhase({ phaseHistory: ['Phase 1'] }, '2026-01-01', false), { phaseNo: 1 }, 'a current phase with no start date takes any date')
  })
  it('files each row of one import in its own phase, and refuses older rows when only the current phase is allowed', async () => {
    const lines = ['2026-11-20,Jorren Ashvale,Example Helm,,,,Roll,,', '2026-12-09,Mirelle Dunmore,Example Band,,,,Roll,,']
    assert.deepEqual((await preview(lines, [], {}, { settings })).map((row) => row.award?.phaseNo), [1, 2])
    const strict = await preview(lines, [], {}, { settings, intoFinishedPhase: false })
    assert.deepEqual(strict.map((row) => [row.category, row.reason]), [['error', BEFORE_CURRENT_PHASE], ['new', '']])
  })
  it('does not refuse a row the app already has for its date: it keeps the saved award\'s phase', async () => {
    const award = (await preview(['2026-11-20,Jorren Ashvale,Example Helm,,,,Roll,,'], [], {}, { settings })).at(0)?.award
    assert.ok(award)
    const [row] = await preview(['2026-11-20,Jorren Ashvale,Example Helm,,,,Roll,,'], [saved(award)], {}, { settings, intoFinishedPhase: false })
    assert.equal(row.category, 'duplicate')
    assert.equal(row.award?.phaseNo, 1)
  })
})

describe('ids (design section 6)', () => {
  it('is sheet-, the first 20 hex digits of the SHA-256 of "raid date|character|item|item id", and the copy number', async () => {
    const [row] = await rowsOf(CASE_1)
    const key = '2026-12-09|jorren ashvale|example helm|'
    assert.equal(sheetKey(row.cells), key)
    assert.equal(row.sourceId, `sheet-${createHash('sha256').update(key, 'utf8').digest('hex').slice(0, 20)}-1`)
    assert.match(row.sourceId, /^sheet-[0-9a-f]{20}-1$/)
    assert.equal(await sheetHash(key), createHash('sha256').update(key, 'utf8').digest('hex').slice(0, 20))
  })
  it('normalizes each part as matching does, and the item ID as its number', async () => {
    const [a, b] = await rowsOf(CASE_1, '2026-12-09,  JORREN   ashvale , EXAMPLE  Helm ,,,,Roll,,')
    assert.equal(b.sourceId.replace(/-\d+$/, ''), a.sourceId.replace(/-\d+$/, ''))
    const [c, d] = await rowsOf('2026-12-09,Jorren Ashvale,Example Helm,900001,,,Roll,,', '2026-12-09,Jorren Ashvale,Example Helm,0900001,,,Roll,,')
    assert.equal(sheetKey(d.cells), sheetKey(c.cells))
    assert.notEqual(c.sourceId.replace(/-\d+$/, ''), a.sourceId.replace(/-\d+$/, ''), 'an item ID is part of the key')
  })
  it('keeps letters other than ASCII as they are', () => {
    const cells = { raidDate: '2026-12-09', character: 'Zoë Ærinwald', item: 'Example Helm', itemId: '' }
    assert.notEqual(sheetKey(cells), sheetKey({ ...cells, character: 'ZOË ÆRINWALD' }))
  })
  it('leaves Note, Decided by, Recorded by and the place out of the key', async () => {
    const [a] = await rowsOf(CASE_1)
    const [b] = await rowsOf('2026-12-09,Jorren Ashvale,Example Helm,,Other Keep,Other Boss,Council,a note,Mirelle Dunmore')
    assert.equal(b.sourceId, a.sourceId)
  })
  it('counts the rows with the same key up to and including this one, and gives the same sheet the same ids', async () => {
    const lines = ['2026-12-09,Mirelle Dunmore,Example Band,900002,Example Keep,Second Boss,Council,,', CASE_1, '2026-12-09,Mirelle Dunmore,Example Band,900002,Example Keep,Second Boss,Roll,,']
    const first = await rowsOf(...lines)
    assert.deepEqual(first.map((row) => copyNoOf(row.sourceId)), [1, 1, 2])
    assert.deepEqual((await rowsOf(...lines)).map((row) => row.sourceId), first.map((row) => row.sourceId))
  })
  it('"It\'s another copy" takes the smallest copy number nothing has', () => {
    const stem = 'sheet-0123456789abcdef0123'
    assert.equal(nextFreeSourceId(`${stem}-1`, new Set([`${stem}-1`])), `${stem}-2`)
    assert.equal(nextFreeSourceId(`${stem}-1`, new Set([`${stem}-1`, `${stem}-3`])), `${stem}-2`)
    assert.equal(nextFreeSourceId(`${stem}-2`, new Set([`${stem}-1`, `${stem}-2`, `${stem}-3`])), `${stem}-4`)
    assert.equal(nextFreeSourceId(`${stem}-1`, new Set()), `${stem}-1`)
  })
})

describe('the worked examples (design section 6)', () => {
  it('1. New: nothing in the app', async () => {
    const [row] = await preview([CASE_1])
    assert.equal(row.category, 'new')
    assert.equal(row.ticked, true)
    assert.equal(row.tickable, true)
    assert.equal(row.outcome, 'import')
    assert.equal(row.award?.sourceId, row.sourceId)
  })
  it('2. The same sheet twice: Duplicate, already imported', async () => {
    const [row] = await preview([CASE_1], [saved(await importedCase1())])
    assert.equal(row.category, 'duplicate')
    assert.equal(row.reason, 'already imported')
    assert.equal(row.tickable, false)
    assert.equal(row.outcome, 'none')
  })
  it("2. The same row again with a Recorded by added: still a Duplicate, showing the saved award's Recorded by, which an import never changes", async () => {
    const [row] = await preview([`${CASE_1}Mirelle Dunmore`], [saved(await importedCase1())])
    assert.deepEqual([row.category, row.cells.recordedBy, recordedByShown(row)], ['duplicate', 'Mirelle Dunmore', ''])
    const [fresh] = await preview([`${CASE_1}Mirelle Dunmore`])
    assert.equal(recordedByShown(fresh), 'Mirelle Dunmore', "a new award's is the row's")
  })
  it('3. Two real copies: both New, -1 and -2', async () => {
    const rows = await preview(['2026-12-09,Mirelle Dunmore,Example Band,900002,Example Keep,Second Boss,Council,,', '2026-12-09,Mirelle Dunmore,Example Band,900002,Example Keep,Second Boss,Roll,,'])
    assert.deepEqual(rows.map((row) => row.category), ['new', 'new'])
    assert.deepEqual(rows.map((row) => copyNoOf(row.sourceId)), [1, 2])
    assert.equal(rows[0].sourceId.replace(/-1$/, ''), rows[1].sourceId.replace(/-2$/, ''))
  })
  it('3. Two real copies uploaded one row at a time: the second meets the first as a Conflict, and "It\'s another copy" saves it as -2', async () => {
    const council = '2026-12-09,Mirelle Dunmore,Example Band,900002,Example Keep,Second Boss,Council,,'
    const roll = '2026-12-09,Mirelle Dunmore,Example Band,900002,Example Keep,Second Boss,Roll,,'
    const [first] = await preview([council])
    assert.deepEqual([first.category, copyNoOf(first.sourceId)], ['new', 1])
    const app = [saved(first.award as NewImportedAward)]

    // Decided by is not in the id, so the second copy alone gets -1 too and differs from the first copy's award.
    const [second] = await preview([roll], app)
    assert.deepEqual([second.category, second.sourceId, second.reason], ['conflict', first.sourceId, 'differs from the app: decided by'])
    assert.equal(copyControl(second), 'new-copy', 'the dialog offers "It\'s another copy" on the Conflict row')

    const rows = await rowsOf(roll)
    const answered: ImportChoices = { 2: { conflict: 'import' } }
    const choices: ImportChoices = { 2: { ...answered[2], ...newCopyChoice(true) } }
    const [copy] = previewImport(rows, context(app), choices)
    assert.deepEqual([copy.category, copy.reason, copyNoOf(copy.sourceId), copy.award?.decision, copy.outcome], ['new', 'another copy', 2, 'roll', 'import'])
    assert.equal(copyControl(copy), 'undo')
    const plan = planImport(rows, context(app), choices)
    assert.deepEqual([plan.imports.map((write) => write.award.sourceId), plan.edits], [[copy.sourceId], []], 'the first copy is left as it is')

    // "Not another copy" makes it the unanswered Conflict again; the same two rows uploaded together later are both already imported.
    assert.deepEqual(previewImport(rows, context(app), { 2: { ...choices[2], ...newCopyChoice(false) } }).map((row) => [row.category, row.outcome]), [['conflict', 'none']])
    const both = await preview([council, roll], [...app, saved(copy.award as NewImportedAward)])
    assert.deepEqual(both.map((row) => row.category), ['duplicate', 'duplicate'])
  })
  it('4. Uploaded twice by two leaders: Duplicate', async () => {
    const [row] = await preview([CASE_1], [saved(await importedCase1(), { createdBy: 'uid-leader-b' })])
    assert.equal(row.category, 'duplicate')
  })
  it('5. Typed by hand, then imported: Possible duplicate (unticked), Skip or "It\'s another copy"', async () => {
    const [row] = await preview([CASE_1], [byHand()])
    assert.equal(row.category, 'possible-duplicate')
    assert.equal(row.ticked, false)
    assert.equal(row.tickable, true)
    assert.equal(row.reason, 'Recorded by hand on 2026-12-09')
    assert.equal(row.lookAlike?.id, 'kQ3fRecordLoot01')
    const [copy] = await preview([CASE_1], [byHand()], { 2: { anotherCopy: true } })
    assert.equal(copy.outcome, 'import')
    assert.equal(copy.sourceId, row.sourceId, 'a look-alike has another id, so the row keeps its own')
    const [skip] = await preview([CASE_1], [byHand()], { 2: { tick: false } })
    assert.equal(skip.outcome, 'none')
  })
  it('6. Spreadsheet and addon string for one night: Possible duplicate', async () => {
    const [row] = await preview([CASE_1], [byHand({ id: 'addon-s-tpt2u0-q4tz-1', sourceKind: 'addon', sourceId: 'addon-s-tpt2u0-q4tz-1', sourceRev: 1796866530 })])
    assert.equal(row.category, 'possible-duplicate')
    assert.equal(row.reason, 'Recorded from the addon on 2026-12-09')
  })
  it('7. Two loot masters: two different rows for different drops, both New', async () => {
    const rows = await preview([CASE_1, '2026-12-09,Mirelle Dunmore,Example Gloves,,Example Keep,Third Boss,Roll,,'])
    assert.deepEqual(rows.map((row) => row.category), ['new', 'new'])
  })
  it('8. The same text pasted twice in one import: first New, second Possible duplicate (unticked)', async () => {
    const rows = await preview([CASE_1, CASE_1])
    assert.deepEqual(rows.map((row) => [row.category, row.ticked]), [['new', true], ['possible-duplicate', false]])
    assert.equal(rows[1].twinOf, 2)
    assert.equal(rows[1].reason, 'the same as row 2')
    assert.deepEqual(rows.map((row) => copyNoOf(row.sourceId)), [1, 2])
  })
  it('9. Ambiguous name: Unmatched, two roster characters have that name', async () => {
    const [row] = await preview(['2026-12-09,Garrick Vole,Example Ring,,,,Roll,,'])
    assert.equal(row.category, 'unmatched')
    assert.equal(row.unmatched, 'tie')
    assert.equal(row.reason, 'Two roster characters are called Garrick Vole. Pick one.')
    assert.equal(row.award, undefined)
    assert.equal(row.tickable, false)
  })
  it('10. First name only: Unmatched, never matched on a first name', async () => {
    const [row] = await preview(['2026-12-09,Mirelle,Example Ring,,,,Roll,,'])
    assert.equal(row.category, 'unmatched')
    assert.equal(row.unmatched, 'none')
    assert.equal(row.reason, 'No roster character is called Mirelle. Pick one.')
  })
  it('11. Bad date: Error', async () => {
    const [row] = await preview(['12/9/2026,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Roll,,'])
    assert.equal(row.category, 'error')
    assert.deepEqual(row.problems, ['Write the raid date as 2026-12-09.'])
  })
  it('12. Disenchanted: Skipped', async () => {
    const [row] = await preview(['2026-12-09,Disenchant,Example Cloak,,Example Keep,Second Boss,Other,,'])
    assert.equal(row.category, 'skipped')
    assert.equal(row.reason, 'not recorded in the app yet')
    assert.equal(row.tickable, false)
  })
  it('13. Note changed after the import: Conflict on the note; keep the app\'s, use the import\'s, or pick per field', async () => {
    const app = saved(await importedCase1())
    const line = '2026-12-09,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Roll,won the roll-off,'
    const [row] = await preview([line], [app])
    assert.equal(row.category, 'conflict')
    assert.deepEqual(row.conflicts, [{ field: 'note', app: '', import: 'won the roll-off' }])
    assert.equal(row.answer, undefined, 'it starts unanswered')
    assert.equal(row.outcome, 'none')
    assert.equal(row.tickable, false)
    assert.equal(row.changedInApp, false)

    const rows = await rowsOf(line)
    assert.deepEqual(planImport(rows, context([app]), { 2: { conflict: 'app' } }).kept, [2])
    assert.deepEqual(planImport(rows, context([app]), { 2: { conflict: 'app' } }).edits, [], 'keeping the app\'s version of a sheet row writes nothing')
    assert.deepEqual(planImport(rows, context([app]), { 2: { conflict: 'import' } }).edits, [{ rowNo: 2, award: app, changes: { awardNote: 'won the roll-off' }, reason: 'Changed by an import from the spreadsheet', action: 'edit', outcome: 'change' }])
    assert.deepEqual(planImport(rows, context([app]), { 2: { conflict: { note: 'import' } } }).edits.map((edit) => edit.changes), [{ awardNote: 'won the roll-off' }])
  })
  it('14. Moved in the app, then the sheet uploaded again: Conflict on the character, with no suggestion', async () => {
    const app = saved(await importedCase1(), { recipient: 'Mirelle', recipientId: 'p-mirelle', rev: 2 })
    const [row] = await preview([CASE_1], [app])
    assert.equal(row.category, 'conflict')
    assert.deepEqual(row.conflicts, [{ field: 'character', app: 'Mirelle Dunmore', import: 'Jorren Ashvale' }])
    assert.equal(row.changedInApp, true)
    assert.equal(row.answer, undefined)
    const plan = planImport(await rowsOf(CASE_1), context([app]), { 2: { conflict: 'import' } })
    assert.deepEqual(plan.edits.map((edit) => edit.changes), [{ recipient: 'Jorren', recipientId: 'p-jorren' }])
    // What the Log knows (design section 7): the move's entry, award_<id>_2.
    const lastChanges = new Map([[app.id, { rev: 2, day: '2026-12-10', byName: 'Garrick Vole', reason: 'Went to Mirelle' }]])
    const [told] = await preview([CASE_1], [app], {}, { lastChanges })
    assert.deepEqual([told.category, told.appChange], ['conflict', { day: '2026-12-10', byName: 'Garrick Vole' }])
    assert.equal(appChangeText(told), 'changed in the app on 2026-12-10 by Garrick Vole')
  })
})

describe('what a Duplicate or Conflict row says about changes in the app (design section 7, Conflicts)', () => {
  const entry = (rev: number, reason = '', byName = 'Garrick Vole') => ({ rev, day: '2026-12-10', byName, reason })

  it('reads the latest Log entry of each award a row meets that was changed after it was made, once', async () => {
    const rows = await rowsOf(CASE_1, CASE_1, '2026-12-09,Mirelle Dunmore,Example Band,,,,Roll,,', '2026-12-09,Mirelle Dunmore,Example Gloves,,,,Roll,,')
    // The first row (given twice) meets an award at revision 3, the third one at revision 1, the fourth none; an award no row meets is not read.
    const awards = [byHand({ id: rows[0].sourceId, rev: 3 }), byHand({ id: rows[2].sourceId, rev: 1 }), byHand({ rev: 4 })]
    assert.deepEqual(lastChangeIds([rows[0], rows[0], rows[2], rows[3]], awards), [`award_${rows[0].sourceId}_3`])
    assert.deepEqual(lastChangeIds(rows, []), [])
  })
  it('keeps the day each entry was made, who made it and why, by award id', () => {
    const at = new Date('2026-12-11T03:00:00Z')
    const read = lastChangesOf([
      { targetType: 'award', targetId: 'sheet-a-1', rev: 2, at, byName: 'Mirelle Dunmore', reason: 'Wrong night' },
      { targetType: 'award', targetId: 'sheet-b-1', rev: 3, at: null, byName: '', reason: '' },
      { targetType: 'priority', targetId: 'sheet-a-1', rev: 9, at, byName: 'x', reason: 'x' },
    ], (day) => (day === at ? '2026-12-10' : 'never'))
    assert.deepEqual([...read], [['sheet-a-1', { rev: 2, day: '2026-12-10', byName: 'Mirelle Dunmore', reason: 'Wrong night' }], ['sheet-b-1', { rev: 3, day: '', byName: '', reason: '' }]])
  })
  it('names the day and who once the entry is read, and says only "changed in the app since" until then', async () => {
    const app = saved(await importedCase1(), { awardNote: 'old', rev: 2 })
    const [unread] = await preview([CASE_1], [app])
    assert.deepEqual([unread.changedInApp, unread.appChange, appChangeText(unread)], [true, undefined, 'changed in the app since'])
    const [stale] = await preview([CASE_1], [app], {}, { lastChanges: new Map([[app.id, entry(1)]]) })
    assert.equal(appChangeText(stale), 'changed in the app since', 'an entry of another revision says nothing about this one')
    const [noName] = await preview([CASE_1], [app], {}, { lastChanges: new Map([[app.id, entry(2, '', '')]]) })
    assert.equal(appChangeText(noName), 'changed in the app on 2026-12-10')
  })
  it('does not count an import\'s own edit as a change in the app', async () => {
    // An earlier upload of the sheet answered "Use the import's": the award is at revision 2, and the same sheet again is simply already imported.
    const app = saved(await importedCase1(), { rev: 2 })
    for (const reason of [IMPORT_REASONS.sheetChange, IMPORT_REASONS.addonChange, IMPORT_REASONS.addonRemoved]) {
      const [row] = await preview([CASE_1], [app], {}, { lastChanges: new Map([[app.id, entry(2, reason)]]) })
      assert.deepEqual([row.category, row.changedInApp, appChangeText(row)], ['duplicate', false, ''], reason)
    }
  })
  it('counts keeping the app\'s version as a change in the app, without naming the keep as the change (design case 17)', async () => {
    const app = saved(await importedCase1(), { rev: 3 })
    const [row] = await preview([CASE_1], [app], {}, { lastChanges: new Map([[app.id, entry(3, IMPORT_REASONS.kept)]]) })
    assert.equal(appChangeText(row), 'changed in the app since')
  })
  it('says nothing for an award never changed after it was made', async () => {
    const [row] = await preview([CASE_1], [saved(await importedCase1())], {}, { lastChanges: new Map() })
    assert.deepEqual([row.changedInApp, appChangeText(row)], [false, ''])
  })
})

describe('the preview beyond the worked examples', () => {
  it('a leader\'s pick resolves an Unmatched row, which then starts ticked and keeps showing it was unmatched', async () => {
    const line = '2026-12-09,Garrick Vole,Example Ring,,,,Roll,,'
    const [row] = await preview([line], [], { 2: { pick: 'p-garrick-2' } })
    assert.equal(row.category, 'new')
    assert.equal(row.unmatched, 'tie')
    assert.deepEqual(row.character, { id: 'p-garrick-2', fullName: 'Garrick Vole', how: 'picked' })
    assert.equal(row.award?.recipientId, 'p-garrick-2')
    assert.equal(row.award?.recipient, 'Garrick')
    assert.equal(row.ticked, true)
    const [unknown] = await preview([line], [], { 2: { pick: 'p-nobody' } })
    assert.equal(unknown.category, 'unmatched', 'a pick that is not on the roster picks nothing')
  })
  it('ignores a pick on a row that matched by itself', async () => {
    const [row] = await preview([CASE_1], [], { 2: { pick: 'p-mirelle' } })
    assert.equal(row.award?.recipientId, 'p-jorren')
  })
  it('remembers the pick through the saved award: the same sheet again does not ask, and is no character conflict', async () => {
    const line = '2026-12-09,Garrick Vole,Example Ring,,,,Roll,,'
    const [picked] = await preview([line], [], { 2: { pick: 'p-garrick-1' } })
    assert.ok(picked.award)
    const [again] = await preview([line], [saved(picked.award)])
    assert.equal(again.category, 'duplicate')
    assert.equal(again.character?.how, 'remembered')
    const [noted] = await preview(['2026-12-09,Garrick Vole,Example Ring,,,,Roll,a note,'], [saved(picked.award)])
    assert.deepEqual(noted.conflicts.map((diff) => diff.field), ['note'])
  })
  it('gives "It\'s another copy" the remembered character only while the roster has it', async () => {
    const line = '2026-12-09,Garrick Vole,Example Ring,,,,Roll,,'
    const [picked] = await preview([line], [], { 2: { pick: 'p-garrick-1' } })
    assert.ok(picked.award)
    const [copy] = await preview([line], [saved(picked.award)], { 2: { newCopy: true } })
    assert.deepEqual([copy.category, copy.award?.recipientId], ['new', 'p-garrick-1'])
    const gone = saved(picked.award, { recipient: 'Halden', recipientId: 'p-left-the-guild' })
    assert.equal((await preview([line], [gone]))[0].category, 'duplicate', 'the award still reads as already imported')
    assert.equal((await preview([line], [gone], { 2: { newCopy: true } }))[0].category, 'unmatched')
  })
  it('a removed award is a Conflict that the import can restore (the edit path restores a removed award), never a Duplicate', async () => {
    const app = saved(await importedCase1(), { status: 'removed', removedReason: 'Entered twice', rev: 2 })
    const [row] = await preview([CASE_1], [app])
    assert.equal(row.category, 'conflict')
    assert.deepEqual(row.conflicts, [{ field: 'removed', app: 'Removed: Entered twice', import: 'Not removed' }])
    const plan = planImport(await rowsOf(CASE_1), context([app]), { 2: { conflict: 'import' } })
    assert.deepEqual(plan.edits.map((edit) => edit.changes), [{ status: 'active', removedReason: undefined }])
    assert.ok('removedReason' in plan.edits[0].changes, 'the reason is taken away with the removal')
  })
  it('compares the character, the raid date, Decided by, the note and the removal; never the item, the place, the item ID, the phase or Recorded by', async () => {
    const app = saved(await importedCase1(), { awardedAt: '2026-12-08', decision: 'council', awardNote: 'old', phaseNo: 3, item: 'Example Helmet', encounter: '', recordedBy: 'Someone Else' })
    const [row] = await preview([CASE_1], [app])
    assert.deepEqual(row.conflicts.map((diff) => diff.field), ['raidDate', 'decision', 'note'])
    assert.deepEqual(row.conflicts.find((diff) => diff.field === 'decision'), { field: 'decision', app: 'Council', import: 'Roll' })
    assert.equal(row.award?.phaseNo, 3, 'the phase shown is the saved award\'s')
    const [same] = await preview([CASE_1], [saved(await importedCase1(), { item: 'Example Helmet', recordedBy: 'Someone Else', itemId: 5 })])
    assert.equal(same.category, 'duplicate')
  })
  it('a conflict picked per field is saved only once every differing field is answered, and changes only the fields taken from the import', async () => {
    const app = saved(await importedCase1(), { awardedAt: '2026-12-08', awardNote: 'old', rev: 2 })
    const rows = await rowsOf(CASE_1)
    assert.equal(previewImport(rows, context([app]), { 2: { conflict: { note: 'import' } } })[0].outcome, 'none')
    const plan = planImport(rows, context([app]), { 2: { conflict: { note: 'import', raidDate: 'app' } } })
    assert.deepEqual(plan.edits.map((edit) => edit.changes), [{ awardNote: '' }])
    const kept = planImport(rows, context([app]), { 2: { conflict: { note: 'app', raidDate: 'app' } } })
    assert.deepEqual([kept.edits.length, kept.kept], [0, [2]])
    assert.deepEqual(conflictChanges({ award: previewImport(rows, context([app]))[0].award, answer: { raidDate: 'import', note: 'import' } }), { awardedAt: '2026-12-09', awardNote: '' })
  })
  it('"It\'s another copy" on a row the app already has saves it as a new award under the next free id', async () => {
    // A second copy uploaded on its own gets n = 1 and meets the first copy's award.
    const first = await importedCase1()
    const [row] = await preview([CASE_1], [saved(first)], { 2: { newCopy: true } })
    assert.equal(row.category, 'new')
    assert.equal(row.newCopy, true)
    assert.equal(row.sourceId, first.sourceId.replace(/-1$/, '-2'))
    assert.equal(row.award?.sourceId, row.sourceId)
    assert.equal(row.reason, 'another copy')
    assert.equal(row.outcome, 'import')
  })
  it('"It\'s another copy" never takes an id another row of the import has', async () => {
    const first = await importedCase1()
    const rows = await preview([CASE_1, '2026-12-09,Jorren Ashvale,Example Helm,,,,Council,,'], [saved(first)], { 2: { newCopy: true } })
    assert.deepEqual(rows.map((row) => copyNoOf(row.sourceId)), [3, 2])
  })
  it('offers "It\'s another copy" on Possible duplicate, Duplicate and Conflict rows, and "Not another copy" once a row has a new id', () => {
    const offered = (['new', 'duplicate', 'possible-duplicate', 'unmatched', 'skipped', 'error', 'conflict'] as const).map((category) => copyControl({ category, newCopy: false }))
    assert.deepEqual(offered, [undefined, 'new-copy', 'look-alike', undefined, undefined, undefined, 'new-copy'])
    assert.equal(copyControl({ category: 'error', newCopy: true }), 'undo', 'a new copy that cannot be saved can still be taken back')
    assert.deepEqual(newCopyChoice(true), { newCopy: true, tick: undefined, conflict: undefined })
  })
  it('"It\'s another copy" on a look-alike never becomes a new copy when another leader saves the same row meanwhile (worked examples 4 and 5)', async () => {
    // Leader B answers a Possible duplicate; leader A then saves the same sheet, so the row's own id shows up in B's live preview.
    const rows = await rowsOf(CASE_1)
    const choices: ImportChoices = { 2: { tick: true, anotherCopy: true } }
    const [answered] = previewImport(rows, context([byHand()]), choices)
    assert.deepEqual([answered.category, answered.outcome, copyNoOf(answered.sourceId)], ['possible-duplicate', 'import', 1])
    const savedByA = saved(await importedCase1(), { createdBy: 'uid-leader-a' })
    const [after] = previewImport(rows, context([byHand(), savedByA]), choices)
    assert.deepEqual([after.category, after.reason, after.sourceId, after.newCopy, after.outcome], ['duplicate', 'already imported', savedByA.id, false, 'none'])
    assert.deepEqual(planImport(rows, context([byHand(), savedByA]), choices).imports, [], 'no third award for one drop')
  })
  it('"It\'s another copy" on a twin row never moves it past a copy another leader saved meanwhile', async () => {
    const rows = await rowsOf(CASE_1, CASE_1)
    const choices: ImportChoices = { 3: { tick: true, anotherCopy: true } }
    assert.deepEqual(planImport(rows, context(), choices).imports.map((write) => copyNoOf(write.award.sourceId)), [1, 2])
    const both = (await preview([CASE_1, CASE_1], [], choices)).map((row) => saved(row.award as NewImportedAward))
    const after = previewImport(rows, context(both), choices)
    assert.deepEqual(after.map((row) => [row.category, copyNoOf(row.sourceId)]), [['duplicate', 1], ['duplicate', 2]])
  })
  it('compares a row with the earlier rows of the same text only, and the possible-duplicate rule with the app\'s awards only', async () => {
    const rows = await preview([CASE_1, '2026-12-09,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Council,,', CASE_1])
    assert.deepEqual(rows.map((row) => row.category), ['new', 'new', 'possible-duplicate'])
    assert.equal(rows[2].twinOf, 2)
  })
  it('does not count a removed award, another character or an award two days away as a look-alike', async () => {
    for (const other of [byHand({ status: 'removed', removedReason: 'x' }), byHand({ recipient: 'Mirelle', recipientId: 'p-mirelle' }), byHand({ awardedAt: '2026-12-07' })]) {
      assert.equal((await preview([CASE_1], [other]))[0].category, 'new')
    }
    assert.equal((await preview([CASE_1], [byHand({ awardedAt: '2026-12-10', item: 'EXAMPLE HELM' })]))[0].category, 'possible-duplicate')
  })
  it('a Skipped row with a problem is an Error row', async () => {
    const [row] = await preview(['12/9/2026,Guild bank,Example Cloak,,,,Other,,'])
    assert.equal(row.category, 'error')
  })
  it('lets a leader untick a New row', async () => {
    const [row] = await preview([CASE_1], [], { 2: { tick: false } })
    assert.deepEqual([row.ticked, row.outcome], [false, 'none'])
  })
})

describe('saving (design section 7)', () => {
  it('writes one award per ticked row, the edits the answers call for, and counts the rest for the confirm dialog', async () => {
    const app13 = saved(await importedCase1())
    const app10 = saved((await preview(['2026-12-09,Jorren Ashvale,Example Bracers,,,,Roll,,']))[0].award as NewImportedAward)
    const appGloves = saved((await preview(['2026-12-09,Mirelle Dunmore,Example Gloves,,,,Roll,,']))[0].award as NewImportedAward)
    const lines = [
      '2026-12-09,Jorren Ashvale,Example Boots,,,,Roll,,', // 2 New
      '2026-12-09,Mirelle Dunmore,Example Band,900002,,,Council,,', // 3 New
      '2026-12-09,Mirelle Dunmore,Example Band,900002,,,Roll,,', // 4 New, second copy
      '2026-12-09,Jorren Ashvale,Example Ring,,,,Roll,,', // 5 Possible duplicate
      '2026-12-09,Garrick Vole,Example Ring,,,,Roll,,', // 6 Unmatched
      '2026-12-09,Disenchant,Example Cloak,,,,Other,,', // 7 Skipped
      '12/9/2026,Jorren Ashvale,Example Boots,,,,Roll,,', // 8 Error
      '2026-12-09,Mirelle Dunmore,Example Gloves,,,,Roll,,', // 9 Duplicate
      '2026-12-09,Jorren Ashvale,Example Bracers,,,,Roll,won the roll-off,', // 10 Conflict, use the import's
      '2026-12-09,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Roll,a note,', // 11 Conflict, keep the app's
    ]
    const awards = [app13, app10, appGloves, byHand({ id: 'ringByHand', item: 'Example Ring' })]
    const rows = await rowsOf(...lines)
    const shown = previewImport(rows, context(awards))
    assert.deepEqual(shown.map((row) => row.category), ['new', 'new', 'new', 'possible-duplicate', 'unmatched', 'skipped', 'error', 'duplicate', 'conflict', 'conflict'])

    const choices = answerAllConflicts(shown, 'import')
    const plan = planImport(rows, context(awards), { ...choices, 11: { conflict: 'app' } })
    assert.deepEqual(plan.imports.map((write) => write.rowNo), [2, 3, 4])
    assert.deepEqual(plan.imports.map((write) => write.award.item), ['Example Boots', 'Example Band', 'Example Band'])
    assert.deepEqual(plan.edits.map((edit) => [edit.rowNo, edit.award.id, edit.changes, edit.reason]), [[10, app10.id, { awardNote: 'won the roll-off' }, IMPORT_REASONS.sheetChange]])
    assert.deepEqual(plan.kept, [11])
    assert.deepEqual(plan.notSaved, [5, 6, 7, 8, 9])
    assert.deepEqual(plan.counts, { save: 3, change: 1, keep: 1, notSaved: 5, writes: 4 })
    assert.equal(plan.summary, 'Save 3 awards, change 1, keep the app\'s for 1; 5 rows will not be saved')
  })
  it('answers every conflict at once, and a single row can still change after', async () => {
    const app = saved(await importedCase1(), { awardNote: 'old' })
    const shown = await preview([CASE_1, '2026-12-09,Mirelle Dunmore,Example Band,,,,Roll,,'], [app])
    const all = answerAllConflicts(shown, 'app', { 3: { tick: false } })
    assert.deepEqual(all, { 2: { conflict: 'app' }, 3: { tick: false } })
    assert.deepEqual(answerAllConflicts(shown, 'import', all)[2], { conflict: 'import' })
  })
  it('saves nothing from an unanswered conflict, and counts it as not saved', async () => {
    const app = saved(await importedCase1(), { awardNote: 'old' })
    const plan = planImport(await rowsOf(CASE_1), context([app]))
    assert.deepEqual(plan.counts, { save: 0, change: 0, keep: 0, notSaved: 1, writes: 0 })
    assert.equal(plan.summary, '1 row will not be saved')
  })
  it('words the counts in the singular, and leaves out what is zero', () => {
    assert.equal(importSummary({ save: 1, change: 0, keep: 0, notSaved: 1 }), 'Save 1 award; 1 row will not be saved')
    assert.equal(importSummary({ save: 2, change: 0, keep: 0, notSaved: 0 }), 'Save 2 awards')
    assert.equal(importSummary({ save: 0, change: 2, keep: 1, notSaved: 0 }), 'Change 2, keep the app\'s for 1')
    assert.equal(importSummary({ save: 0, change: 0, keep: 0, notSaved: 0 }), 'Nothing to save')
    assert.equal(importSummary({ save: 1, change: 0, keep: 0, notSaved: 2 }, 'award'), 'Save 1 award; 2 awards will not be saved', 'an addon string names its awards')
  })
  it('the sample sheet: three New rows, a Skipped row and an Unmatched row', async () => {
    const sheet = readSheet(readFileSync(new URL('../../docs/design/award-import-samples/spreadsheet.csv', import.meta.url), 'utf8'))
    const rows = previewImport(await identifyRows(sheet.rows), context())
    assert.deepEqual(rows.map((row) => row.category), ['new', 'new', 'new', 'skipped', 'unmatched'])
    assert.deepEqual(rows.map((row) => row.award?.recordedBy), ['Mirelle Dunmore', 'Mirelle Dunmore', 'Mirelle Dunmore', undefined, undefined])
    assert.equal(planImport(await identifyRows(sheet.rows), context()).summary, 'Save 3 awards; 2 rows will not be saved')
  })
})

// MEMBER-013: a Guild Leader can delete a roster character only when nothing references it. The deletion check (functions/rosterDeletionReferences.js)
// finds an award's recipient by recipientId, so an imported award, which always has one, protects its character like any award; its import fields
// change nothing. A deleted character leaves the roster, so the importer, which matches and picks from the roster only, never offers it.
describe('a roster deletion (MEMBER-013)', () => {
  it('counts an imported award as a reference to its recipient, removed or not, and to nobody else', async () => {
    const award = { ...saved(await importedCase1()), createdAt: new Date() }
    assert.equal(award.sourceKind, 'sheet')
    assert.equal(awardDeletionBlock(award, 'p-jorren'), 'referenced')
    assert.equal(awardDeletionBlock({ ...award, status: 'removed', removedReason: 'Entered twice' }, 'p-jorren'), 'referenced')
    assert.equal(awardDeletionBlock({ ...award, sourceKind: 'addon', sourceId: 'addon-s-tpt2u0-q4tz-1', sourceRev: 2, sourcePriority: 'pr-helm' }, 'p-jorren'), 'referenced')
    assert.equal(awardDeletionBlock(award, 'p-mirelle'), null)
  })
  it('leaves a row Unmatched when its character has been deleted from the roster', async () => {
    const [row] = await preview([CASE_1], [], {}, { roster: ROSTER.filter((player) => player.id !== 'p-jorren') })
    assert.equal(row.category, 'unmatched')
    assert.equal(row.award, undefined)
  })
})
