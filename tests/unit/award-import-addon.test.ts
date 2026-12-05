import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { describe, it } from 'node:test'
import type { AwardChanges, AwardRecord, NewImportedAward } from '../../src/guildApi.ts'
import {
  addonFields, addonPhase, AFTER_CURRENT_PHASE, answerAllConflicts, appChangeText, CHANGED_IN_ADDON, conflictChanges, copyControl, FINISHED_PHASE, identifyAddonRows, identifyRows,
  IMPORT_REASONS, lastChangeIds, planImport, previewImport, recordedByShown, saveLabel, STALE_TEXT, SUGGEST_IMPORT, TEST_AWARD_TEXT,
  type IdentifiedRow, type ImportChoices, type ImportContext, type ImportEdit, type LastChange, type PreviewRow, type SavedAward,
} from '../../src/features/loot/awardImport.ts'
import { OLDER_COPY_SAVED, SAVED_MEANWHILE, saveImport, type ImportWriters } from '../../src/features/loot/awardImportSave.ts'
import { readAwardsPaste, unreadableText } from '../../src/features/loot/awardsString.ts'
import { describeEntry } from '../../src/features/loot/auditText.ts'
import { provenanceLine } from '../../src/features/loot/provenance.ts'
import { describeCreate, importedAwardCreateFields } from '../../src/shared/game/lootAudit.ts'
import { envelope } from '../../src/features/loot/nightString.ts'
import { readSheet, SHEET_COLUMNS } from '../../src/features/loot/sheetReader.ts'

// The addon's awards string in Import awards (LOOT-005, docs/design/award-import.md sections 6 to 8, docs/spec/exchange-v0.md section 6.3). The
// roster is the worked examples' (Mirelle Dunmore, Jorren Ashvale, two entries called Garrick Vole) with the roster ids of the spec's fixtures, plus
// Zoë Ærinwald and Tamsin, who has no surname. The guild is in phase 1. Invented names only.
const ROSTER = [
  { id: 'AbCdEfGhIjKlMnOpQr01', name: 'Jorren', surname: 'Ashvale' },
  { id: 'AbCdEfGhIjKlMnOpQr02', name: 'Mirelle', surname: 'Dunmore' },
  { id: 'AbCdEfGhIjKlMnOpQr04', name: 'Zoë', surname: 'Ærinwald' },
  { id: 'p-garrick-1', name: 'Garrick', surname: 'Vole' },
  { id: 'p-garrick-2', name: 'Garrick', surname: 'Vole' },
  { id: 'p-tamsin', name: 'Tamsin' },
]
const JORREN = 'AbCdEfGhIjKlMnOpQr01'
const MIRELLE = 'AbCdEfGhIjKlMnOpQr02'
const TODAY = '2026-12-16'
const SETTINGS = { phaseHistory: ['Launch'] }
const SAMPLE = readFileSync(new URL('../../docs/design/award-import-samples/awards-string.txt', import.meta.url), 'utf8')
// Worked example 15's revision, and later ones (exchange-v0 section 6.1: every change sets max(rev + 1, server time)).
const R1 = 1796866530
const R2 = 1796870000
const R3 = 1796873000

const context = (awards: SavedAward[] = [], overrides: Partial<ImportContext> = {}): ImportContext => ({ roster: ROSTER, awards, settings: SETTINGS, today: TODAY, ...overrides })

type RawAward = Record<string, unknown>
/** An award as the addon writes it: Jorren Ashvale's Example Helm on 2026-12-09, phase 1, decided by a roll, assigned. */
const raw = (overrides: RawAward = {}): RawAward => ({
  id: 's-tpt2u0-q4tz-1', rev: R1, session: 's-tpt2u0-q4tz', at: 1796866512, date: '2026-12-09', phase: 1, itemId: 900010, item: 'Example Helm', toId: JORREN, to: 'Jorren Ashvale',
  decision: 'roll', encounter: 'First Boss', delivery: { state: 'assigned' }, ...overrides,
})
/** An awards string holding these awards, sealed as section 1 says, with non-ASCII escaped as section 3 says. */
const stringOf = (...awards: RawAward[]) => envelope('awards', JSON.stringify({ schema: 1, id: 'a-test-0001', at: 1796875200, by: 'IntrepidManager/test', awards })
  .replace(/[\u007f-￿|]/g, (c) => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0')))

function rowsOf(text: string): IdentifiedRow[] {
  const paste = readAwardsPaste(text)
  assert.ok(paste.ok, paste.ok ? '' : paste.message)
  return identifyAddonRows(paste.awards)
}
const preview = (awards: RawAward[], saved: SavedAward[] = [], choices: ImportChoices = {}, overrides: Partial<ImportContext> = {}): PreviewRow[] =>
  previewImport(rowsOf(stringOf(...awards)), context(saved, overrides), choices)
const plan = (awards: RawAward[], saved: SavedAward[] = [], choices: ImportChoices = {}, overrides: Partial<ImportContext> = {}) =>
  planImport(rowsOf(stringOf(...awards)), context(saved, overrides), choices)

/** The award as the app holds it once imported (importAward adds rev, createdBy and createdAt; the reader fills the fields a manual award lacks). */
const savedAs = (award: NewImportedAward, overrides: Partial<SavedAward> = {}): SavedAward => ({ priorityId: '', prioritySnapshot: [], councilNoteSnapshot: '', rev: 1, createdBy: 'uid-leader-a', ...award, id: award.sourceId, ...overrides })
/** The default award, imported at revision R1. */
function imported(overrides: RawAward = {}, saved: Partial<SavedAward> = {}): SavedAward {
  const [row] = preview([raw(overrides)])
  assert.ok(row?.award, 'the award imports')
  return savedAs(row.award, saved)
}
const logEntry = (rev: number, reason = '', byName = 'Garrick Vole'): LastChange => ({ rev, day: '2026-12-10', byName, reason })
/** The award once a planned edit is saved (correctAward or removeAward raise its revision by one), and the Log entry that edit wrote. */
function afterEdit(edit: ImportEdit | undefined): { award: SavedAward; lastChanges: Map<string, LastChange> } {
  assert.ok(edit, 'the plan has the edit')
  const rev = (edit.award.rev ?? 0) + 1
  return { award: { ...edit.award, ...edit.changes, rev }, lastChanges: new Map([[edit.award.id, logEntry(rev, edit.reason)]]) }
}

describe('the addon string as rows (exchange-v0 section 6.3)', () => {
  it('reads the design sample: New, Skipped (disenchanted), New, Unmatched (two Garrick Voles), Skipped (removed, never imported)', () => {
    const rows = previewImport(rowsOf(SAMPLE), context())
    assert.deepEqual(rows.map((row) => [row.rowNo, row.category, row.reason]), [
      [1, 'new', ''],
      [2, 'skipped', 'not recorded in the app yet'],
      [3, 'new', ''],
      [4, 'unmatched', 'Two roster characters are called Garrick Vole. Pick one.'],
      [5, 'skipped', 'removed in the addon; never imported'],
    ])
    assert.deepEqual(rows.map((row) => row.ticked), [true, false, true, false, false])
  })

  it('makes a manual award with the import fields: sourceKind addon, the id, the revision, the item id and the priority as reference text only', () => {
    const [row] = previewImport(rowsOf(SAMPLE), context())
    assert.deepEqual(row?.award, {
      item: 'Blade of the Fixture', encounter: 'Grimtooth the Test Boss', recipient: 'Mirelle', recipientId: MIRELLE, awardedAt: '2026-12-09', awardNote: '', decision: 'council', phaseNo: 1,
      sourceKind: 'addon', sourceId: 'addon-s-tpt2u0-q4tz-1', sourceRev: 1796866530, itemId: 900001, sourcePriority: 'pr-blade',
    })
    assert.equal(row?.sourceId, 'addon-s-tpt2u0-q4tz-1')
    assert.equal('priorityId' in (row?.award ?? {}) || 'prioritySnapshot' in (row?.award ?? {}), false, 'never a priority award or a snapshot')
    assert.deepEqual(row?.character, { id: MIRELLE, fullName: 'Mirelle Dunmore', how: 'roster' })
  })

  it('shows the award in the cells: the date, the name the game showed, the item, its id, the boss, the decision and the note', () => {
    const [, , zoe] = rowsOf(SAMPLE)
    assert.deepEqual(zoe?.cells, {
      raidDate: '2026-12-09', character: 'Zoë Ærinwald', item: 'Cloak of Many Commas, Semicolons; and 100% Percent', itemId: '900002', dungeon: '', boss: "Matron Vexa'ri", decidedBy: 'Council',
      note: 'Holding it: she logged off; trade tomorrow "after reset" \\ see |list| 🎉', recordedBy: '',
    })
  })

  it('numbers the awards of two strings pasted together on, and keeps both', () => {
    const rows = rowsOf(`${stringOf(raw())}\n${stringOf(raw({ id: 's-second-aaaa-1', item: 'Example Band' }))}`)
    assert.deepEqual(rows.map((row) => [row.rowNo, row.sourceId]), [[1, 'addon-s-tpt2u0-q4tz-1'], [2, 'addon-s-second-aaaa-1']])
  })

  describe('the raid the night named', () => {
    const raid = (zones: { name: string }[]) => ({ id: 'raid-1209', date: '2026-12-08', zones })
    it("gives the raid date when the app has the raid (a raid past midnight keeps its own date), else the loot master's date", () => {
      assert.equal(preview([raw({ raid: 'raid-1209' })], [], {}, { raids: [raid([])] })[0]?.award?.awardedAt, '2026-12-08')
      assert.equal(preview([raw({ raid: 'raid-gone' })], [], {}, { raids: [raid([])] })[0]?.award?.awardedAt, '2026-12-09')
    })
    it('names the place when the raid has one zone, as Record loot joins it, else the boss alone', () => {
      const raids = [raid([{ name: 'Hollow Test Barrow' }])]
      assert.equal(preview([raw({ raid: 'raid-1209' })], [], {}, { raids })[0]?.award?.encounter, 'Hollow Test Barrow · First Boss')
      assert.equal(preview([raw({ raid: 'raid-1209', encounter: '' })], [], {}, { raids })[0]?.award?.encounter, 'Hollow Test Barrow ·')
      assert.equal(preview([raw({ raid: 'raid-1209' })], [], {}, { raids: [raid([{ name: 'Hollow Test Barrow' }, { name: 'Example Keep' }])] })[0]?.award?.encounter, 'First Boss')
      assert.equal(preview([raw({ raid: 'raid-1209' })], [], {}, { raids: [raid([{ name: 'Bad · Name' }])] })[0]?.award?.encounter, 'First Boss')
      assert.equal(preview([raw({ raid: 'raid-1209' })], [], {}, { raids: [raid([{ name: 'x'.repeat(115) }])] })[0]?.award?.encounter, 'First Boss', 'too long together: the boss alone')
    })
    it("names the place by the award's label (draft 5) when it has one, in the raid's zone's stead", () => {
      const raids = [raid([{ name: 'Hollow Test Barrow' }])]
      assert.equal(preview([raw({ raid: 'raid-1209', label: ' Alt run ' })], [], {}, { raids })[0]?.award?.encounter, 'Alt run · First Boss')
      assert.equal(preview([raw({ label: 'Alt run' })])[0]?.award?.encounter, 'Alt run · First Boss', 'with no raid the app has')
      assert.equal(preview([raw({ raid: 'raid-1209', label: '  ' })], [], {}, { raids })[0]?.award?.encounter, 'Hollow Test Barrow · First Boss', 'a blank label is none')
      assert.equal(preview([raw({ label: 'Bad · Label' })])[0]?.award?.encounter, 'First Boss')
      assert.equal(preview([raw({ label: 'x'.repeat(60), encounter: 'y'.repeat(60) })])[0]?.award?.encounter, 'y'.repeat(60), 'too long together: the boss alone')
      assert.equal(rowsOf(stringOf(raw({ label: 'Alt run' })))[0]?.cells.dungeon, 'Alt run', 'shown where a sheet has its dungeon')
    })
    // An award made from a priority has the priority's encounter (Exchange.lua), which the app writes as "dungeon · boss".
    it('keeps the dungeon of an encounter written as "dungeon · boss", never adds the raid\'s zone to it, and a label takes its place (exchange-v0 section 6.3)', () => {
      const fromPriority = { encounter: 'Example Keep · First Boss', priority: 'pr-helm' }
      const encounterOf = (award: RawAward, overrides: Partial<ImportContext> = {}) => preview([raw({ ...fromPriority, ...award })], [], {}, overrides)[0]?.award?.encounter
      assert.equal(encounterOf({ raid: 'raid-1209' }, { raids: [raid([{ name: 'Example Keep' }])] }), 'Example Keep · First Boss', 'the raid in the same zone')
      assert.equal(encounterOf({ raid: 'raid-1209' }, { raids: [raid([{ name: 'Hollow Test Barrow' }])] }), 'Example Keep · First Boss', 'the raid in another zone')
      assert.equal(encounterOf({}), 'Example Keep · First Boss', 'with no raid the app has')
      assert.equal(encounterOf({ raid: 'raid-1209', label: ' Alt run ' }, { raids: [raid([{ name: 'Example Keep' }])] }), 'Alt run · First Boss', 'the label in the dungeon\'s stead')
      assert.equal(encounterOf({ label: 'Alt run' }), 'Alt run · First Boss', 'the label with no raid the app has')
      assert.equal(encounterOf({ label: '  ' }), 'Example Keep · First Boss', 'a blank label is none')
      assert.equal(encounterOf({ label: 'Bad · Label' }), 'Example Keep · First Boss', 'a label with the separator')
      assert.equal(encounterOf({ encounter: `Example Keep · ${'y'.repeat(100)}`, label: 'x'.repeat(30) }), `Example Keep · ${'y'.repeat(100)}`, 'too long together: the encounter as sent')
      assert.equal(encounterOf({ encounter: 'Example Keep ·', label: 'Alt run' }), 'Alt run ·', 'a dungeon with no boss')
      assert.equal(encounterOf({ encounter: 'Example Keep ·' }), 'Example Keep ·')
      const [long] = preview([raw({ encounter: `Example Keep · ${'🎉'.repeat(53)}` })])
      assert.deepEqual([long?.category, long?.problems], ['error', ['The dungeon and boss can be up to 120 characters together.']], '121 UTF-16 units as sent')
    })
    it('shows the same place in the cells of a row with no award yet (an Unmatched row)', () => {
      const cells = (award: RawAward) => rowsOf(stringOf(raw({ encounter: 'Example Keep · First Boss', ...award })))[0]?.cells
      assert.deepEqual([cells({})?.dungeon, cells({})?.boss], ['Example Keep', 'First Boss'])
      assert.deepEqual([cells({ label: 'Alt run' })?.dungeon, cells({ label: 'Alt run' })?.boss], ['Alt run', 'First Boss'])
      const [row] = preview([raw({ encounter: 'Example Keep · First Boss', label: 'Alt run', toId: undefined, to: 'Garrick Vole' })])
      assert.deepEqual([row?.category, row?.cells.dungeon, row?.cells.boss], ['unmatched', 'Alt run', 'First Boss'])
    })
    it('a label renamed in the addon after the import is no conflict: the place is named once (exchange-v0 section 6.3)', () => {
      const [row] = preview([raw({ rev: R2, label: 'Renamed run' })], [imported({ label: 'Alt run' })])
      assert.equal(row?.category, 'duplicate')
    })
  })

  describe('the recipient', () => {
    it('is the roster id the addon sent, with the roster name, whatever name the game showed', () => {
      const [row] = preview([raw({ to: 'Jorren Renamed' })])
      assert.deepEqual([row?.category, row?.award?.recipientId, row?.award?.recipient], ['new', JORREN, 'Jorren'])
    })
    it('is matched by the full name when the addon sent no roster id, or one the roster no longer has', () => {
      for (const award of [raw({ toId: undefined, to: '  mirelle   DUNMORE ' }), raw({ toId: 'GoneFromTheRoster01', to: 'Mirelle Dunmore' })]) {
        const [row] = preview([award])
        assert.deepEqual([row?.category, row?.award?.recipientId], ['new', MIRELLE])
      }
    })
    it('is never matched on the first name alone, nor to a roster entry with no surname', () => {
      assert.deepEqual(preview([raw({ toId: undefined, to: 'Mirelle' })]).map((row) => [row.category, row.reason]), [['unmatched', 'No roster character is called Mirelle. Pick one.']])
      assert.equal(preview([raw({ toId: undefined, to: 'Tamsin' })])[0]?.category, 'unmatched')
    })
    it('matches non-ASCII letters exactly, case included', () => {
      assert.equal(preview([raw({ toId: undefined, to: 'ZOë Ærinwald' })])[0]?.category, 'new')
      assert.equal(preview([raw({ toId: undefined, to: 'zoë ærinwald' })])[0]?.category, 'unmatched')
    })
    it("is a leader's pick for an Unmatched row, which then starts ticked; the saved award remembers it for the same id", () => {
      const award = raw({ toId: undefined, to: 'Garrick Vole' })
      const [picked] = preview([award], [], { 1: { pick: 'p-garrick-2' } })
      assert.deepEqual([picked?.category, picked?.ticked, picked?.unmatched, picked?.award?.recipientId, picked?.character?.how], ['new', true, 'tie', 'p-garrick-2', 'picked'])
      const app = savedAs(picked!.award!)
      const [again] = preview([award], [app])
      assert.deepEqual([again?.category, again?.character?.how], ['duplicate', 'remembered'])
    })
  })
})

describe('the categories of an addon row (exchange-v0 section 6.3, design section 7)', () => {
  it('Error: an award the content check rejected, with the fields that failed', () => {
    const rows = preview([raw(), raw({ id: 's-tpt2u0-q4tz-2', item: ' ' }), raw({ id: 's-tpt2u0-q4tz-3', decision: undefined })])
    assert.deepEqual(rows.map((row) => row.category), ['new', 'error', 'error'])
    assert.equal(rows[1]?.reason, "This award can't be read (item). Tell the addon maintainers.")
    assert.equal(rows[2]?.reason, "This award can't be read (decision). Tell the addon maintainers.")
    assert.equal(rows[1]?.tickable, false)
  })
  it('Error: a date that is not real, or in the future', () => {
    assert.deepEqual(preview([raw({ date: '2026-02-30' })]).map((row) => [row.category, row.reason]), [['error', "The date 2026-02-30 isn't a real date."]])
    assert.deepEqual(preview([raw({ date: '2026-12-17' })]).map((row) => [row.category, row.reason]), [['error', 'The raid date is in the future.']])
  })
  it('Error: a phase that has not started, or a finished one while saving into one is not allowed', () => {
    assert.deepEqual(preview([raw({ phase: 2 })]).map((row) => [row.category, row.reason]), [['error', AFTER_CURRENT_PHASE]])
    assert.deepEqual(preview([raw({ phase: 0 })]).map((row) => [row.category, row.award?.phaseNo]), [['new', 0]])
    assert.deepEqual(preview([raw({ phase: 0 })], [], {}, { intoFinishedPhase: false }).map((row) => [row.category, row.reason]), [['error', FINISHED_PHASE]])
  })
  it("takes the night's phase, and the raid date's phase when no night was loaded", () => {
    assert.deepEqual(addonPhase(SETTINGS, { phase: 1 }, '2026-12-09'), { phaseNo: 1 })
    assert.deepEqual(addonPhase(SETTINGS, {}, '2026-12-09'), { phaseNo: 1 }, 'no start dates: the current phase')
    const dated = { phaseHistory: ['Launch'], phaseStarts: ['2026-11-01', '2026-12-10'] }
    assert.deepEqual(addonPhase(dated, {}, '2026-12-09'), { phaseNo: 0 })
    assert.deepEqual(preview([raw({ phase: undefined })], [], {}, { settings: dated }).map((row) => row.award?.phaseNo), [0])
  })
  it('Skipped: a test award from the sync test (draft 10), before any other category, and nothing of it is written', () => {
    const test = { id: 't-tq0z00-abcd-1', session: 't-tq0z00-abcd', label: 'TEST', test: true }
    const rows = preview([raw(test), raw({ ...test, id: 't-tq0z00-abcd-2', status: 'removed' }), raw({ ...test, id: 't-tq0z00-abcd-3', toId: undefined, to: 'Nobody Here' }), raw()])
    assert.deepEqual(rows.map((row) => [row.category, row.reason, row.tickable]), [
      ['skipped', TEST_AWARD_TEXT, false], ['skipped', TEST_AWARD_TEXT, false], ['skipped', TEST_AWARD_TEXT, false], ['new', '', true],
    ])
    assert.equal(rows[0]?.award, undefined, 'no award is made of it')
    const sameId = preview([raw({ test: true })], [imported()])
    assert.deepEqual(sameId.map((row) => row.category), ['skipped'], 'even when the app has an award with its id')
    const planned = plan([raw(test), raw({ ...test, id: 't-tq0z00-abcd-2' })])
    assert.deepEqual([planned.imports, planned.edits, planned.counts.writes], [[], [], 0])
    assert.deepEqual(preview([raw({ test: 'true' })]).map((row) => [row.category, row.reason]), [['error', "This award can't be read (test). Tell the addon maintainers."]])
    assert.deepEqual(preview([raw({ test: false })]).map((row) => row.category), ['new'], 'false is a real award (section 3)')
  })
  it('Skipped: a pseudo award, and an award removed in the addon that the app never had', () => {
    const rows = preview([raw({ toId: undefined, to: 'Guild bank', pseudo: 'guild-bank', decision: undefined }), raw({ id: 's-tpt2u0-q4tz-2', status: 'removed' })])
    assert.deepEqual(rows.map((row) => [row.category, row.reason, row.tickable]), [['skipped', 'not recorded in the app yet', false], ['skipped', 'removed in the addon; never imported', false]])
  })
  it('Duplicate: the same revision the app took, with nothing an edit can change differing', () => {
    const [row] = preview([raw()], [imported()])
    assert.deepEqual([row?.category, row?.reason, row?.tickable, row?.outcome], ['duplicate', 'already imported', false, 'none'])
  })
  it('Duplicate: a newer revision that changed nothing the app stores (the delivery, say)', () => {
    const [row] = preview([raw({ rev: R2, delivery: { state: 'received', at: R2, how: 'trade' } })], [imported()])
    assert.equal(row?.category, 'duplicate')
  })
  it('Possible duplicate: no id match, but an award for the same character and item within a day; Skip or "It\'s another copy"', () => {
    const byHand: SavedAward = { id: 'kQ3fRecordLoot01', priorityId: '', prioritySnapshot: [], councilNoteSnapshot: '', item: 'Example Helm', encounter: '', recipient: 'Jorren', recipientId: JORREN, awardedAt: '2026-12-10', awardNote: '', decision: 'roll', phaseNo: 1, rev: 1 }
    const [row] = preview([raw()], [byHand])
    assert.deepEqual([row?.category, row?.reason, row?.ticked, row?.lookAlike?.id], ['possible-duplicate', 'Recorded by hand on 2026-12-10', false, 'kQ3fRecordLoot01'])
    assert.equal(copyControl(row!), 'look-alike')
    const [copy] = preview([raw()], [byHand], { 1: { tick: true, anotherCopy: true } })
    assert.deepEqual([copy?.outcome, copy?.sourceId], ['import', 'addon-s-tpt2u0-q4tz-1'])
  })
  it('Unmatched rows wait for a pick, and are never ticked before it', () => {
    const [row] = preview([raw({ toId: undefined, to: 'Nobody Known' })])
    assert.deepEqual([row?.category, row?.tickable, row?.outcome], ['unmatched', false, 'none'])
  })
  it('never offers "It\'s another copy" on an addon row the app has: addon ids are unique forever', () => {
    const [duplicate] = preview([raw()], [imported()])
    const [conflict] = preview([raw({ rev: R2, note: 'changed' })], [imported()])
    assert.deepEqual([copyControl(duplicate!), copyControl(conflict!)], [undefined, undefined])
  })
})

describe('the worked examples of the addon (design section 6)', () => {
  it('6. Spreadsheet and addon string for one night: an addon row meets a spreadsheet award as a Possible duplicate, and the other way round', async () => {
    const header = SHEET_COLUMNS.map((column) => column.header).join(',')
    const sheet = await identifyRows(readSheet(`${header}\n2026-12-09,Jorren Ashvale,Example Helm,,Example Keep,First Boss,Roll,,`).rows)
    const sheetAward = previewImport(sheet, context())[0]!.award!
    const [addonRow] = preview([raw()], [savedAs(sheetAward)])
    assert.deepEqual([addonRow?.category, addonRow?.reason], ['possible-duplicate', 'Recorded from the spreadsheet on 2026-12-09'])
    const [sheetRow] = previewImport(sheet, context([imported()]))
    assert.deepEqual([sheetRow?.category, sheetRow?.reason], ['possible-duplicate', 'Recorded from the addon on 2026-12-09'])
  })

  it('15. Removed in the addon after an import: Conflict, suggested "use the import\'s", and never pre-selected', () => {
    const app = imported()
    const [row] = preview([raw({ rev: R2, status: 'removed' })], [app])
    assert.equal(row?.category, 'conflict')
    assert.deepEqual(row?.conflicts, [{ field: 'removed', app: 'Not removed', import: 'Removed in the addon' }])
    assert.deepEqual([row?.suggested, row?.answer, row?.outcome, row?.changedInApp, row?.changedInAddon], ['import', undefined, 'none', false, true])
    assert.equal(SUGGEST_IMPORT, "Suggested: use the import's")
    assert.equal(CHANGED_IN_ADDON, 'changed in the addon since it was imported')

    const used = plan([raw({ rev: R2, status: 'removed' })], [app], { 1: { conflict: 'import' } })
    assert.deepEqual(used.edits, [{ rowNo: 1, award: app, changes: { status: 'removed', removedReason: 'Removed in the addon', sourceRev: R2 }, reason: IMPORT_REASONS.addonRemoved, action: 'remove', outcome: 'change' }])
    assert.equal(used.summary, 'Change 1')

    const kept = plan([raw({ rev: R2, status: 'removed' })], [app], { 1: { conflict: 'app' } })
    assert.deepEqual(kept.edits, [{ rowNo: 1, award: app, changes: { sourceRev: R2 }, reason: IMPORT_REASONS.kept, action: 'edit', outcome: 'keep' }])
    assert.deepEqual([kept.kept, kept.counts], [[], { save: 0, change: 0, keep: 1, notSaved: 0, writes: 1 }])
  })

  it('16. An older addon copy: Stale, "an older copy of an award already imported", never saved', () => {
    const app = imported({ rev: R2 })
    const [row] = preview([raw({ rev: R1 })], [app])
    assert.deepEqual([row?.category, row?.reason, row?.tickable, row?.outcome], ['stale', STALE_TEXT, false, 'none'])
    assert.equal(STALE_TEXT, 'an older copy of an award already imported')
    const stale = plan([raw({ rev: R1, note: 'an older note' })], [app], answerAllConflicts([row!], 'import'))
    assert.deepEqual([stale.imports, stale.edits, stale.notSaved], [[], [], [1]])
  })

  it('17. The same copy after "Keep the app\'s": Duplicate, "already imported; changed in the app since", not asked again', () => {
    // Case 15 answered "Keep the app's": the award is at revision 2, with the copy's revision recorded, and the entry is the keep.
    const app = imported({}, { rev: 2, sourceRev: R2 })
    const removedCopy = raw({ rev: R2, status: 'removed' })
    const [row] = preview([removedCopy], [app], {}, { lastChanges: new Map([[app.id, logEntry(2, IMPORT_REASONS.kept)]]) })
    assert.deepEqual([row?.category, row?.reason, appChangeText(row!)], ['duplicate', 'already imported', 'changed in the app since'])
    const [unread] = preview([removedCopy], [app])
    assert.equal(unread?.category, 'duplicate', 'also before the Log entry is read')
  })
})

describe('conflicts with revisions (design section 7, Conflicts)', () => {
  it('a newer copy with a changed note, nothing changed in the app: Conflict with the hint; "Use the import\'s" takes the note and the revision', () => {
    const app = imported()
    const [row] = preview([raw({ rev: R2, note: 'won the roll-off' })], [app])
    assert.deepEqual([row?.category, row?.suggested, row?.reason], ['conflict', 'import', 'differs from the app: note'])
    const used = plan([raw({ rev: R2, note: 'won the roll-off' })], [app], { 1: { conflict: 'import' } })
    assert.deepEqual(used.edits.map((edit) => [edit.changes, edit.reason, edit.action]), [[{ awardNote: 'won the roll-off', sourceRev: R2 }, IMPORT_REASONS.addonChange, 'edit']])
  })

  it('a newer copy of an award the app changed since: Conflict that names the change and suggests nothing', () => {
    const app = imported({}, { rev: 2, recipient: 'Mirelle', recipientId: MIRELLE })
    const lastChanges = new Map([[app.id, logEntry(2, 'Wrong raider', 'Garrick Vole')]])
    const [row] = preview([raw({ rev: R2, decision: 'council' })], [app], {}, { lastChanges })
    assert.equal(row?.category, 'conflict')
    assert.deepEqual(row?.conflicts.map((diff) => diff.field), ['character', 'decision'])
    assert.deepEqual([row?.suggested, row?.changedInApp, row?.changedInAddon, appChangeText(row!)], [undefined, true, true, 'changed in the app on 2026-12-10 by Garrick Vole'])
  })

  it('an import\'s own earlier edit is no change in the app: the next newer copy is suggested again', () => {
    const app = imported({}, { rev: 2, sourceRev: R2, awardNote: 'first change' })
    const lastChanges = new Map([[app.id, logEntry(2, IMPORT_REASONS.addonChange)]])
    const [row] = preview([raw({ rev: R3, note: 'second change' })], [app], {}, { lastChanges })
    assert.deepEqual([row?.category, row?.suggested], ['conflict', 'import'])
  })

  it('the same revision with other content and nobody touched the award (a crash in the game): Conflict with no hint; keeping writes nothing', () => {
    const app = imported()
    const [row] = preview([raw({ note: 'written after a crash' })], [app])
    assert.deepEqual([row?.category, row?.suggested, row?.changedInAddon], ['conflict', undefined, false])
    const kept = plan([raw({ note: 'written after a crash' })], [app], { 1: { conflict: 'app' } })
    assert.deepEqual([kept.edits, kept.kept, kept.counts.writes], [[], [1], 0])
    const used = plan([raw({ note: 'written after a crash' })], [app], { 1: { conflict: 'import' } })
    assert.deepEqual(used.edits.map((edit) => edit.changes), [{ awardNote: 'written after a crash' }], 'no revision to raise')
  })

  it('the same revision of an award changed in the app since: Duplicate, "already imported; changed in the app on …"', () => {
    const app = imported({}, { rev: 2, awardNote: 'fixed in the app' })
    const [row] = preview([raw()], [app], {}, { lastChanges: new Map([[app.id, logEntry(2, '', 'Mirelle Dunmore')]]) })
    assert.deepEqual([row?.category, row?.reason, appChangeText(row!)], ['duplicate', 'already imported', 'changed in the app on 2026-12-10 by Mirelle Dunmore'])
  })

  it('pick per field: the removal from the import and the note from the app is a removal; the other way round an edit; either says it kept some', () => {
    const app = imported()
    const copy = raw({ rev: R2, status: 'removed', note: 'given to the wrong player' })
    const [row] = preview([copy], [app])
    assert.deepEqual(row?.conflicts.map((diff) => diff.field), ['note', 'removed'])
    const remove = plan([copy], [app], { 1: { conflict: { removed: 'import', note: 'app' } } })
    assert.deepEqual(remove.edits.map((edit) => [edit.changes, edit.reason, edit.action, edit.outcome]), [[{ status: 'removed', removedReason: IMPORT_REASONS.addonPartRemoved, sourceRev: R2 }, IMPORT_REASONS.addonPartRemoved, 'remove', 'change']])
    assert.equal(IMPORT_REASONS.addonPartRemoved, "Removed in the addon, keeping some of the app's version")
    const both = plan([copy], [app], { 1: { conflict: 'import' } })
    assert.deepEqual(both.edits.map((edit) => [edit.changes, edit.reason]), [[{ awardNote: 'given to the wrong player', status: 'removed', removedReason: 'Removed in the addon', sourceRev: R2 }, IMPORT_REASONS.addonRemoved]])
    const allImport = plan([copy], [app], { 1: { conflict: { removed: 'import', note: 'import' } } })
    assert.deepEqual(allImport.edits.map((edit) => edit.reason), [IMPORT_REASONS.addonRemoved], 'every field from the import is no keep')
    const note = plan([copy], [app], { 1: { conflict: { removed: 'app', note: 'import' } } })
    assert.deepEqual(note.edits.map((edit) => [edit.changes, edit.reason, edit.action]), [[{ awardNote: 'given to the wrong player', sourceRev: R2 }, IMPORT_REASONS.addonPartChange, 'edit']])
    assert.equal(IMPORT_REASONS.addonPartChange, "Changed by an import from the addon, keeping some of the app's version")
    const keepAll = plan([copy], [app], { 1: { conflict: { removed: 'app', note: 'app' } } })
    assert.deepEqual(keepAll.edits.map((edit) => [edit.changes, edit.outcome]), [[{ sourceRev: R2 }, 'keep']])
  })

  it('an award the app removed while the addon still has it: "Use the import\'s" restores it and takes the revision', () => {
    const app = imported({}, { rev: 2, status: 'removed', removedReason: 'Entered twice' })
    const [row] = preview([raw({ rev: R2 })], [app])
    assert.deepEqual(row?.conflicts, [{ field: 'removed', app: 'Removed: Entered twice', import: 'Not removed' }])
    const used = plan([raw({ rev: R2 })], [app], { 1: { conflict: 'import' } })
    assert.deepEqual(used.edits.map((edit) => [edit.changes, edit.action]), [[{ status: 'active', removedReason: undefined, sourceRev: R2 }, 'edit']])
  })

  it('records no revision for a spreadsheet row, and none that is not newer', () => {
    const app = imported()
    const [row] = preview([raw({ rev: R2, note: 'x' })], [app], { 1: { conflict: 'import' } })
    assert.deepEqual(conflictChanges(row!), { awardNote: 'x', sourceRev: R2 })
    assert.deepEqual(conflictChanges({ ...row!, addon: undefined }), { awardNote: 'x' })
    assert.deepEqual(conflictChanges({ ...row!, saved: { ...app, sourceRev: R3 } }), { awardNote: 'x' })
  })

  it('reads the latest Log entry of an addon award changed after it was made', () => {
    const app = imported({}, { rev: 3 })
    assert.deepEqual(lastChangeIds(rowsOf(stringOf(raw())), [app]), [`award_${app.id}_3`])
  })
})

describe('a per-field answer that keeps some fields from the app (design section 7, Conflicts)', () => {
  // The same copy again is a Duplicate, as after "Keep the app's" (case 17), and a newer copy suggests nothing: the leader kept a field against the
  // addon. An export with no night loaded holds every award of the last 14 days, so the same copy is pasted again often.
  const newerDelivery = { delivery: { state: 'received', at: R3, how: 'trade' } }

  it('the note from the import and the award kept active: the same copy is a Duplicate; a newer one is a Conflict with no hint', () => {
    const copy = raw({ rev: R2, status: 'removed', note: 'given to the wrong player' })
    const answered = plan([copy], [imported()], { 1: { conflict: { removed: 'app', note: 'import' } } })
    const { award, lastChanges } = afterEdit(answered.edits[0])
    assert.deepEqual([award.status, award.awardNote, award.sourceRev], [undefined, 'given to the wrong player', R2])
    const [again] = preview([copy], [award], {}, { lastChanges })
    assert.deepEqual([again?.category, again?.reason, appChangeText(again!)], ['duplicate', 'already imported', 'changed in the app since'])
    assert.equal(preview([copy], [award])[0]?.category, 'duplicate', 'also before the Log entry is read')
    const [newer] = preview([raw({ rev: R3, status: 'removed', note: 'given to the wrong player', ...newerDelivery })], [award], {}, { lastChanges })
    assert.deepEqual([newer?.category, newer?.conflicts.map((diff) => diff.field), newer?.suggested, newer?.changedInApp, newer?.changedInAddon], ['conflict', ['removed'], undefined, true, true])
  })

  it('the note from the import and the character the app moved with Fix receipt: the same copy is a Duplicate; a newer one never suggests undoing the move', () => {
    const moved = imported({}, { rev: 2, recipient: 'Mirelle', recipientId: MIRELLE })
    const copy = raw({ rev: R2, note: 'won the roll-off' })
    const fixLog = new Map([[moved.id, logEntry(2, 'Wrong raider', 'Mirelle Dunmore')]])
    const answered = plan([copy], [moved], { 1: { conflict: { character: 'app', note: 'import' } } }, { lastChanges: fixLog })
    assert.deepEqual(answered.edits.map((edit) => [edit.changes, edit.reason]), [[{ awardNote: 'won the roll-off', sourceRev: R2 }, IMPORT_REASONS.addonPartChange]])
    const { award, lastChanges } = afterEdit(answered.edits[0])
    const [again] = preview([copy], [award], {}, { lastChanges })
    assert.deepEqual([again?.category, again?.outcome], ['duplicate', 'none'])
    const [newer] = preview([raw({ rev: R3, note: 'won the roll-off', decision: 'council' })], [award], {}, { lastChanges })
    assert.deepEqual([newer?.category, newer?.conflicts.map((diff) => diff.field), newer?.suggested], ['conflict', ['character', 'decision'], undefined])
  })

  it('the removal from the import and the note kept: the same copy is a Duplicate; a newer one suggests nothing', () => {
    const copy = raw({ rev: R2, status: 'removed', note: 'given to the wrong player' })
    const answered = plan([copy], [imported()], { 1: { conflict: { removed: 'import', note: 'app' } } })
    const { award, lastChanges } = afterEdit(answered.edits[0])
    assert.deepEqual([award.status, award.removedReason, award.awardNote], ['removed', IMPORT_REASONS.addonPartRemoved, ''])
    assert.equal(preview([copy], [award], {}, { lastChanges })[0]?.category, 'duplicate')
    const [newer] = preview([raw({ rev: R3, status: 'removed', note: 'given to the wrong player', ...newerDelivery })], [award], {}, { lastChanges })
    assert.deepEqual([newer?.category, newer?.conflicts.map((diff) => diff.field), newer?.suggested], ['conflict', ['note'], undefined])
  })

  it('every field from the import is no keep: the next newer copy is suggested again', () => {
    const copy = raw({ rev: R2, note: 'won the roll-off' })
    const { award, lastChanges } = afterEdit(plan([copy], [imported()], { 1: { conflict: 'import' } }).edits[0])
    assert.equal(preview([copy], [award], {}, { lastChanges })[0]?.category, 'duplicate')
    const [newer] = preview([raw({ rev: R3, note: 'won the roll-off', decision: 'council' })], [award], {}, { lastChanges })
    assert.deepEqual([newer?.category, newer?.suggested], ['conflict', 'import'])
  })
})

describe('an award the addon removed and made again (exchange-v0 section 6.1)', () => {
  // To change an award's priority, or to undo a removal, the addon removes the award and makes a new one with a new id. One export usually holds both.
  const removal = raw({ rev: R2, status: 'removed' })
  const remade = raw({ id: 's-tpt2u0-q4tz-2', rev: R2, priority: 'pr-helm' })

  it('the new award is a Possible duplicate of the old one until the removal is answered with the import\'s, then New and ticked', () => {
    const app = imported()
    const rows = rowsOf(stringOf(removal, remade))
    const [old, made] = previewImport(rows, context([app]))
    assert.deepEqual([old?.category, old?.suggested], ['conflict', 'import'])
    assert.deepEqual([made?.category, made?.ticked, made?.lookAlike?.id], ['possible-duplicate', false, app.id])

    const choices = answerAllConflicts(previewImport(rows, context([app])), 'import')
    const [, now] = previewImport(rows, context([app]), choices)
    assert.deepEqual([now?.category, now?.ticked, now?.reason, now?.lookAlike], ['new', true, '', undefined])
    const used = planImport(rows, context([app]), choices)
    assert.deepEqual(used.imports.map((write) => write.award.sourceId), ['addon-s-tpt2u0-q4tz-2'])
    assert.deepEqual(used.edits.map((edit) => [edit.award.id, edit.action]), [[app.id, 'remove']])
    assert.equal(used.summary, 'Save 1 award, change 1')
  })

  it('stays a Possible duplicate while the old award is kept, and a leader\'s Skip still stands once the removal is answered', () => {
    const app = imported()
    const rows = rowsOf(stringOf(removal, remade))
    const kept = previewImport(rows, context([app]), answerAllConflicts(previewImport(rows, context([app])), 'app'))
    assert.deepEqual([kept[1]?.category, kept[1]?.ticked], ['possible-duplicate', false])
    const skipped = previewImport(rows, context([app]), { 1: { conflict: 'import' }, 2: { tick: false, anotherCopy: false } })
    assert.deepEqual([skipped[1]?.category, skipped[1]?.ticked], ['new', false])
  })
})

describe('the Save button (saveLabel)', () => {
  const counts = (save: number, change: number, keep: number, writes: number) => ({ save, change, keep, notSaved: 0, writes })
  it('names the saves and the changes', () => {
    assert.equal(saveLabel(counts(3, 0, 0, 3)), 'Save 3 awards')
    assert.equal(saveLabel(counts(2, 1, 0, 3)), 'Save 2 awards, change 1')
    assert.equal(saveLabel(counts(0, 2, 0, 2)), 'Change 2 awards')
    assert.equal(saveLabel(counts(0, 0, 0, 0)), 'Save')
  })
  it('names a keep that writes (it records a newer copy\'s revision) beside the saves and changes, and leaves out one that writes nothing', () => {
    assert.equal(saveLabel(counts(0, 0, 1, 1)), "Keep the app's for 1")
    assert.equal(saveLabel(counts(1, 0, 1, 2)), "Save 1 award, keep the app's for 1")
    assert.equal(saveLabel(counts(0, 1, 2, 2)), "Change 1 award, keep the app's for 1")
    assert.equal(saveLabel(counts(1, 0, 1, 1)), 'Save 1 award', 'a spreadsheet keep writes nothing')
  })
  it('counts the keep of a paste with a new award and a newer copy kept', () => {
    const app = imported()
    const used = plan([raw({ id: 's-new-aaaa-1', item: 'Example Boots' }), raw({ rev: R2, note: 'won the roll-off' })], [app], { 2: { conflict: 'app' } })
    assert.deepEqual([used.counts.writes, saveLabel(used.counts), used.summary], [2, "Save 1 award, keep the app's for 1", "Save 1 award, keep the app's for 1"])
  })
})

describe('the same award twice in one import (two exports pasted together)', () => {
  it('the newest copy stands for it; an older one is Stale and an equal one a Duplicate, never saved', () => {
    const rows = previewImport(rowsOf([stringOf(raw({ rev: R1 })), stringOf(raw({ rev: R2, note: 'later' })), stringOf(raw({ rev: R2, note: 'later' }))].join('\n')), context())
    assert.deepEqual(rows.map((row) => [row.rowNo, row.category, row.reason]), [[1, 'stale', 'an older copy of award 2'], [2, 'new', ''], [3, 'duplicate', 'the same as award 2']])
    assert.equal(rows[1]?.award?.sourceRev, R2)
    assert.equal(rows[1]?.award?.awardNote, 'later')
  })
  it('within one string the same id twice is the content check\'s row error, as the spec says', () => {
    const rows = previewImport(rowsOf(stringOf(raw(), raw({ note: 'again' }))), context())
    assert.deepEqual(rows.map((row) => [row.category, row.reason]), [['new', ''], ['error', "This award can't be read (an id used before in this string). Tell the addon maintainers."]])
  })
})

describe('addonFields', () => {
  it('keeps the note as the loot master wrote it, trims the item, and never fills the date in with today', () => {
    const { fields, problems } = addonFields({ id: 'a', rev: 1, date: '2026-12-09', itemId: 1, item: '  Example Helm ', to: 'x', decision: 'other', note: ' a note ', removed: false }, new Map(), TODAY)
    assert.deepEqual(problems, [])
    assert.deepEqual(fields, { item: 'Example Helm', encounter: '', awardedAt: '2026-12-09', awardNote: ' a note ', decision: 'other', itemId: 1, sourceRev: 1 })
  })
})

// An award's `master` (exchange-v0 draft 9, ADDON-004, #221; the loot owner's decision 3a): the full name of the loot master who made it, saved as
// Recorded by. Optional, at any position in the award; when there, 1 to 60 code points, not blank, no NUL, else that award is an Error row. It is never
// compared, so a later copy that adds it or names another loot master changes nothing.
describe("the loot master who made the award (master): Recorded by", () => {
  const MASTER = 'Garrick Vole'
  it('is saved as Recorded by at 1 and at 60 code points, trimmed as a sheet cell is, and shown in the row', () => {
    assert.equal(preview([raw({ master: 'G' })])[0]?.award?.recordedBy, 'G')
    assert.equal(preview([raw({ master: 'x'.repeat(60) })])[0]?.award?.recordedBy, 'x'.repeat(60))
    const [row] = preview([raw({ master: ` ${MASTER} ` })])
    assert.deepEqual([row?.category, row?.award?.recordedBy, row?.cells.recordedBy], ['new', MASTER, MASTER])
  })

  it('is read at any position in the award', () => {
    const { master: _, ...rest } = raw({ master: MASTER })
    const [id, ...after] = Object.entries(rest)
    const middle = Object.fromEntries([id!, ...after.slice(0, 6), ['master', MASTER], ...after.slice(6)])
    for (const award of [{ master: MASTER, ...rest }, middle, { ...rest, master: MASTER }]) {
      assert.equal(preview([award])[0]?.award?.recordedBy, MASTER, Object.keys(award).indexOf('master').toString())
    }
  })

  it('makes only that award an Error row when it is over 60, blank, empty, not text, or holds a NUL', () => {
    for (const bad of ['x'.repeat(61), '   ', '', 7, ['Garrick Vole'], { name: MASTER }, 'Garrick\u0000Vole']) {
      const rows = preview([raw({ master: bad }), raw({ id: 's-tpt2u0-q4tz-2', item: 'Example Band', master: MASTER })])
      assert.deepEqual(rows.map((row) => [row.category, row.reason]), [['error', unreadableText('master')], ['new', '']], JSON.stringify(bad))
    }
    assert.equal(unreadableText('master'), "This award can't be read (master). Tell the addon maintainers.")
  })

  it('makes the award an Error row when it is only whitespace that is not an ASCII space: the spec reads it as text, and trimming leaves nothing', () => {
    for (const blank of ['\u00a0', '\u3000', ' \u00a0 ']) {
      const rows = preview([raw({ master: blank }), raw({ id: 's-tpt2u0-q4tz-2', item: 'Example Band', master: MASTER })])
      assert.deepEqual(rows.map((row) => [row.category, row.problems]), [['error', ['Recorded by is blank.']], ['new', []]], JSON.stringify(blank))
    }
    assert.equal(preview([raw({ master: '\u00a0Garrick Vole\u3000' })])[0]?.award?.recordedBy, MASTER, 'trimmed around a name')
  })

  it('may be left out, and null or false is left out too (exchange-v0 section 3): no Recorded by', () => {
    for (const award of [raw(), raw({ master: null }), raw({ master: false })]) {
      const [row] = preview([award])
      assert.deepEqual([row?.category, row?.award && 'recordedBy' in row.award, row?.cells.recordedBy], ['new', false, ''])
    }
  })

  it("counts the spec's 60 in code points and the app's 60 in UTF-16 units, as for the item: 60 emoji read, but can't be saved", () => {
    const [astral] = preview([raw({ master: '🎉'.repeat(60) })])
    assert.deepEqual([astral?.category, astral?.problems], ['error', ['Recorded by can be up to 60 characters.']])
    assert.equal(preview([raw({ master: '🎉'.repeat(30) })])[0]?.award?.recordedBy, '🎉'.repeat(30), '60 UTF-16 units')
    assert.equal(preview([raw({ master: 'Zoë Ærinwald'.padEnd(60, 'ë') })])[0]?.award?.recordedBy?.length, 60, 'letters that are not ASCII count once')
    assert.equal(preview([raw({ master: '🎉'.repeat(61) })])[0]?.reason, unreadableText('master'), 'over 60 code points: the content check')
  })

  it("reaches the saved award, its Log entry, and the line Recently recorded and Fix receipt show", async () => {
    const rows = rowsOf(stringOf(raw({ master: MASTER })))
    const confirmed = planImport(rows, context())
    const award = confirmed.imports[0]?.award
    assert.equal(award?.recordedBy, MASTER)
    const saved: NewImportedAward[] = []
    await saveImport(confirmed, previewImport(rows, context()), {
      importAward: async (write) => { saved.push(write) },
      correctAward: async () => assert.fail('no edit'),
      removeAward: async () => assert.fail('no removal'),
    })
    assert.equal(saved[0]?.recordedBy, MASTER)
    const logged = describeCreate(saved[0]!, importedAwardCreateFields)
    assert.ok(logged.changed.includes('recordedBy'))
    assert.equal(logged.after.recordedBy, MASTER)
    const { details } = describeEntry({ id: 'x', at: null, by: 'uid-leader-a', byName: 'Jorren Ashvale', targetType: 'award', targetId: saved[0]!.sourceId, rev: 1, action: 'create', item: 'Example Helm', reason: '', before: {}, ...logged }, () => 'Launch')
    assert.equal(details[0], `Imported from the addon by Jorren Ashvale · decided 2026-12-09 · recorded by ${MASTER}`)
    assert.equal(provenanceLine(savedAs(saved[0]!)), `Imported from the addon · decided 2026-12-09 · recorded by ${MASTER}`)
  })

  it('is never compared: a copy that adds it, or names another loot master, is still a Duplicate and writes nothing', () => {
    const without = imported()
    for (const copy of [raw({ master: MASTER }), raw({ rev: R2, master: MASTER })]) {
      const [row] = preview([copy], [without])
      assert.deepEqual([row?.category, row?.reason], ['duplicate', 'already imported'])
      const planned = plan([copy], [without])
      assert.deepEqual([planned.imports, planned.edits, planned.counts.writes], [[], [], 0])
    }
    const withMaster = imported({ master: MASTER })
    assert.equal(withMaster.recordedBy, MASTER)
    assert.equal(preview([raw({ rev: R2, master: 'Jorren Ashvale' })], [withMaster])[0]?.category, 'duplicate')
  })

  it("is shown from the award the app has on a row it already has (Duplicate, Conflict, Stale), since saving never writes the copy's", () => {
    const without = imported({}, { sourceRev: R2 })
    const rows = preview([raw({ rev: R2, master: MASTER }), raw({ id: 's-other-aaaa-1', master: MASTER })], [without, imported({ id: 's-other-aaaa-1' })])
    assert.deepEqual(rows.map((row) => [row.category, row.cells.recordedBy, recordedByShown(row)]), [['duplicate', MASTER, ''], ['duplicate', MASTER, '']])
    const conflict = preview([raw({ rev: R3, note: 'traded', master: 'Jorren Ashvale' })], [imported({ master: MASTER })])[0]
    assert.deepEqual([conflict?.category, conflict && recordedByShown(conflict)], ['conflict', MASTER])
    const stale = preview([raw({ master: 'Jorren Ashvale' })], [imported({ master: MASTER }, { sourceRev: R2 })])[0]
    assert.deepEqual([stale?.category, stale && recordedByShown(stale)], ['stale', MASTER])
    const fresh = preview([raw({ master: MASTER })])[0]
    assert.deepEqual([fresh?.category, fresh && recordedByShown(fresh)], ['new', MASTER], "a new award's is the copy's")
  })
})

describe('saving addon rows (design section 7)', () => {
  type Written = { kind: 'import' | 'edit' | 'remove'; id: string; changes?: AwardChanges; reason?: string }
  function writers(): ImportWriters & { written: Written[] } {
    const written: Written[] = []
    return {
      written,
      importAward: async (award: NewImportedAward) => { written.push({ kind: 'import', id: award.sourceId }) },
      correctAward: async (award: AwardRecord, changes: AwardChanges, reason: string) => { written.push({ kind: 'edit', id: award.id, changes, reason }) },
      removeAward: async (award: AwardRecord, changes: AwardChanges, reason: string) => { written.push({ kind: 'remove', id: award.id, changes, reason }) },
    }
  }

  it('saves New with its revision, removes with "Removed in the addon", changes and records a kept revision, one write each', async () => {
    const removedApp = imported()
    const changedApp = imported({ id: 's-change-aaaa-1', item: 'Example Band' })
    const keptApp = imported({ id: 's-keep-aaaa-1', item: 'Example Ring' })
    const awards = [
      raw({ id: 's-new-aaaa-1', item: 'Example Boots' }),
      raw({ rev: R2, status: 'removed' }),
      raw({ id: 's-change-aaaa-1', item: 'Example Band', rev: R2, note: 'won the roll-off' }),
      raw({ id: 's-keep-aaaa-1', item: 'Example Ring', rev: R2, decision: 'council' }),
      raw({ id: 's-old-aaaa-1', item: 'Example Cloak', toId: undefined, to: 'Disenchant', pseudo: 'disenchant', decision: undefined }),
    ]
    const saved = [removedApp, changedApp, keptApp]
    const rows = rowsOf(stringOf(...awards))
    const choices: ImportChoices = { 2: { conflict: 'import' }, 3: { conflict: 'import' }, 4: { conflict: 'app' } }
    const shown = previewImport(rows, context(saved), choices)
    const confirmed = planImport(rows, context(saved), choices)
    assert.equal(confirmed.summary, "Save 1 award, change 2, keep the app's for 1; 1 award will not be saved")
    const out = writers()
    const results = await saveImport(confirmed, shown, out)
    assert.deepEqual(out.written, [
      { kind: 'import', id: 'addon-s-new-aaaa-1' },
      { kind: 'remove', id: removedApp.id, changes: { status: 'removed', removedReason: 'Removed in the addon', sourceRev: R2 }, reason: 'Removed in the addon' },
      { kind: 'edit', id: changedApp.id, changes: { awardNote: 'won the roll-off', sourceRev: R2 }, reason: 'Changed by an import from the addon' },
      { kind: 'edit', id: keptApp.id, changes: { sourceRev: R2 }, reason: "Kept the app's version over an import" },
    ])
    assert.deepEqual(results.map((result) => [result.rowNo, result.kind, result.text]), [
      [1, 'saved', ''], [2, 'changed', ''], [3, 'changed', ''], [4, 'kept', "recorded, so this copy won't ask again"], [5, 'skipped', 'not recorded in the app yet'],
    ])
  })

  it('says when another leader saved an older copy of the award meanwhile, so this one was not taken', async () => {
    const rows = rowsOf(stringOf(raw({ rev: R2, note: 'won the roll-off' })))
    const confirmed = planImport(rows, context())
    const shown = previewImport(rows, context())
    const alreadyWith = (storedRev?: number): ImportWriters => ({
      ...writers(),
      importAward: async () => { throw Object.assign(new Error('This award was already imported.'), { name: 'AwardAlreadyImportedError', ...(storedRev !== undefined ? { storedRev } : {}) }) },
    })
    assert.deepEqual(await saveImport(confirmed, shown, alreadyWith(R1)), [{ rowNo: 1, kind: 'already', text: OLDER_COPY_SAVED }])
    assert.equal(OLDER_COPY_SAVED, 'an older copy was saved meanwhile; paste the string again to take this one')
    assert.deepEqual(await saveImport(confirmed, shown, alreadyWith(R2)), [{ rowNo: 1, kind: 'already', text: SAVED_MEANWHILE }])
    assert.deepEqual(await saveImport(confirmed, shown, alreadyWith(R3)), [{ rowNo: 1, kind: 'already', text: SAVED_MEANWHILE }])
    assert.deepEqual(await saveImport(confirmed, shown, alreadyWith()), [{ rowNo: 1, kind: 'already', text: SAVED_MEANWHILE }])
  })

  it('reports Stale and in-import copies as not saved, with why', async () => {
    const app = imported({ rev: R2 })
    const rows = rowsOf(`${stringOf(raw({ rev: R1 }), raw({ id: 's-new-aaaa-1', item: 'Example Boots' }))}\n${stringOf(raw({ id: 's-new-aaaa-1', item: 'Example Boots' }))}`)
    const shown = previewImport(rows, context([app]))
    const results = await saveImport(planImport(rows, context([app])), shown, writers())
    assert.deepEqual(results.map((result) => [result.rowNo, result.kind, result.text]), [
      [1, 'skipped', STALE_TEXT], [2, 'saved', ''], [3, 'skipped', 'the same as award 2'],
    ])
  })
})
