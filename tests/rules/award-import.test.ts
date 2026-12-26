// Imported awards (LOOT-005, docs/design/award-import.md section 9): a manual award that also says where it came from (validAwardSource). The award's
// document id is the row's source id, so a second import of the same row meets the award that is there and is refused. Where it came from never
// changes afterwards, except an addon award's revision (`sourceRev`), which only rises. The batches here are built the way guildApi.importAward,
// correctAward and removeAward build them, with the field lists from shared/game/lootAudit.ts, so the rules run against the app's own payload.
// All names are invented.
import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { deleteField, getDoc, serverTimestamp, setDoc, writeBatch, type DocumentData, type Firestore } from 'firebase/firestore'
import { LABEL, PERSONAS, PLAYER_2, PLAYER_3, RAID_STAFF, UID, awardDoc, rosterDoc, without, type SignedInPersona } from './support/fixtures.ts'
import { asAdmin, dbFor, expectAllowed, expectDenied, guildDoc, stored, setUpGuildEmulator } from './support/harness.ts'
import { clean, entry, entryId, inPhase, manualAwardDoc, type Staff } from './support/audit.ts'
import { awardEditFields, describeCreate, describeEdit, importedAwardCreateFields, manualAwardCreateFields } from '../../src/shared/game/lootAudit.ts'

setUpGuildEmulator()

const SHEET = 'sheet-0123456789abcdef0123-1'
const ADDON = 'addon-s-tpt2u0-q4tz-1'
const REV = 1796866530

/** A spreadsheet row as the importer saves it: a manual award with its source, who wrote the row and the item's id. */
const sheetAwardDoc = (overrides: DocumentData = {}): DocumentData => manualAwardDoc({ item: 'Example Helm', encounter: 'Example Keep · First Boss', sourceKind: 'sheet', sourceId: SHEET, recordedBy: 'Mirelle Dunmore', itemId: 900001, ...overrides })
/** An addon row: its revision and the priority it names. Recorded by, the loot master who made it (`master`, exchange-v0 draft 9), is optional. */
const addonAwardDoc = (overrides: DocumentData = {}): DocumentData => manualAwardDoc({ item: 'Example Band', sourceKind: 'addon', sourceId: ADDON, sourceRev: REV, sourcePriority: 'pr-blade', itemId: 900002, ...overrides })

type ImportOptions = { id?: string; award?: DocumentData; audit?: DocumentData; fieldList?: readonly string[]; skipEntry?: boolean }

/** One batch as guildApi.importAward writes it, signed by `who`: the award at its source id, with the stamps, and its create entry `award_{id}_1`. Honest unless overridden. */
function importAward(db: Firestore, who: SignedInPersona, fields: DocumentData, { id = String(fields.sourceId), award = {}, audit = {}, fieldList = importedAwardCreateFields, skipEntry = false }: ImportOptions = {}) {
  const batch = writeBatch(db)
  batch.set(guildDoc(db, `awards/${id}`), clean({ ...fields, rev: 1, createdBy: UID[who], createdAt: serverTimestamp(), ...award }))
  if (!skipEntry) batch.set(guildDoc(db, `auditLog/${entryId('award', id, 1)}`), clean(entry(who, 'award', id, 1, { action: 'create', item: fields.item, ...describeCreate(fields, fieldList), ...audit })))
  return batch.commit()
}

/** What correctAward and removeAward send: the change described with awardEditFields against the award as stored, the update and its entry in one batch. */
async function fixAward(db: Firestore, who: Staff, id: string, changes: DocumentData, action: 'edit' | 'remove', reason?: string) {
  const current = (await stored(`awards/${id}`))!
  const description = describeEdit(current, changes, awardEditFields)!
  const rev = (current.rev ?? 0) + 1
  const update = Object.fromEntries(description.changed.map((key) => [key, changes[key] === undefined ? deleteField() : changes[key]]))
  const batch = writeBatch(db)
  batch.update(guildDoc(db, `awards/${id}`), { ...update, rev, updatedBy: UID[who], updatedAt: serverTimestamp() })
  batch.set(guildDoc(db, `auditLog/${entryId('award', id, rev)}`), clean(entry(who, 'award', id, rev, { action, item: current.item, ...description, ...(reason ? { reason } : {}) })))
  return batch.commit()
}

/**
 * An edit that writes `changes` to the award as given, with an entry that lists exactly those fields and their stored and new values, so what refuses it
 * is the award rule and not a dishonest entry. A field to take away is passed as null (deleteField in the update, null in the entry).
 */
async function editRaw(db: Firestore, who: Staff, id: string, changes: DocumentData, action: 'edit' | 'remove' = 'edit', reason?: string) {
  const current = (await stored(`awards/${id}`))!
  const rev = (current.rev ?? 0) + 1
  const keys = Object.keys(changes)
  const batch = writeBatch(db)
  batch.update(guildDoc(db, `awards/${id}`), { ...Object.fromEntries(keys.map((key) => [key, changes[key] === null ? deleteField() : changes[key]])), rev, updatedBy: UID[who], updatedAt: serverTimestamp() })
  batch.set(guildDoc(db, `auditLog/${entryId('award', id, rev)}`), clean(entry(who, 'award', id, rev, {
    action, item: current.item, changed: keys, before: Object.fromEntries(keys.map((key) => [key, current[key] ?? null])), after: changes, ...(reason ? { reason } : {}),
  })))
  return batch.commit()
}

const CHANGED_BY_SHEET = 'Changed by an import from the spreadsheet'
const CHANGED_BY_ADDON = 'Changed by an import from the addon'
const REMOVED_IN_ADDON = 'Removed in the addon'
const KEPT_APP = "Kept the app's version over an import"

for (const who of RAID_STAFF as readonly Staff[]) {
  describe(`a ${LABEL[who]} imports an award`, () => {
    test('a spreadsheet row is saved at its source id, with its entry, and the entry lists where it came from', async () => {
      await expectAllowed(importAward(dbFor(who), who, sheetAwardDoc()))
      const award = await stored(`awards/${SHEET}`)
      assert.deepEqual({ ...award, createdAt: undefined }, { ...sheetAwardDoc(), rev: 1, createdBy: UID[who], createdAt: undefined })
      assert.ok(award?.createdAt, 'createdAt is the time of the upload')
      assert.equal(award?.awardedAt, '2026-12-09', 'awardedAt stays the raid night')
      const logged = await stored(`auditLog/${entryId('award', SHEET, 1)}`)
      assert.equal(logged?.action, 'create')
      assert.equal(logged?.by, UID[who])
      assert.deepEqual(logged?.changed, [...manualAwardCreateFields, 'sourceKind', 'sourceId', 'recordedBy', 'itemId'])
      assert.equal(logged?.after.sourceKind, 'sheet')
      assert.equal(logged?.after.recordedBy, 'Mirelle Dunmore')
    })

    test('an addon row is saved with its revision and the priority it names', async () => {
      await expectAllowed(importAward(dbFor(who), who, addonAwardDoc()))
      const award = await stored(`awards/${ADDON}`)
      assert.equal(award?.sourceRev, REV)
      assert.equal(award?.sourcePriority, 'pr-blade')
      assert.equal('priorityId' in (award ?? {}), false, 'a priority named by the addon never makes it an award from a priority')
      const logged = await stored(`auditLog/${entryId('award', ADDON, 1)}`)
      assert.deepEqual(logged?.changed, [...manualAwardCreateFields, 'sourceKind', 'sourceId', 'sourceRev', 'sourcePriority', 'itemId'])
    })

    test('an addon row with the loot master who made it is saved with Recorded by, and its entry lists it', async () => {
      await expectAllowed(importAward(dbFor(who), who, addonAwardDoc({ recordedBy: 'Garrick Vole' })))
      assert.equal((await stored(`awards/${ADDON}`))?.recordedBy, 'Garrick Vole')
      const logged = await stored(`auditLog/${entryId('award', ADDON, 1)}`)
      assert.deepEqual(logged?.changed, [...manualAwardCreateFields, 'sourceKind', 'sourceId', 'sourceRev', 'sourcePriority', 'recordedBy', 'itemId'])
      assert.equal(logged?.after.recordedBy, 'Garrick Vole')
    })

    test('a row with no Recorded by, Item ID or priority is saved with its kind and id alone', async () => {
      await expectAllowed(importAward(dbFor(who), who, sheetAwardDoc({ recordedBy: undefined, itemId: undefined })))
      await expectAllowed(importAward(dbFor(who), who, addonAwardDoc({ sourcePriority: undefined, itemId: undefined })))
    })

    test('the same row imported again is refused, and the award stays as it was', async () => {
      await expectAllowed(importAward(dbFor(who), who, sheetAwardDoc()), 'the first import')
      const first = await stored(`awards/${SHEET}`)
      await expectDenied(importAward(dbFor(who), who, sheetAwardDoc()), 'the same row again')
      await expectDenied(importAward(dbFor(who), who, sheetAwardDoc({ awardNote: 'won the roll-off' })), 'the same row with a changed note (a conflict, saved as an edit)')
      await expectDenied(importAward(dbFor(who), who, sheetAwardDoc(), { skipEntry: true }), 'the same row without its entry')
      assert.deepEqual(await stored(`awards/${SHEET}`), first)
    })

    // guildApi.importAward tells "already imported" from other refusals by reading the award after a refused write (permission-denied, which expectDenied
    // checks): the leader who imports may read it, and it is there only when the id is taken.
    test('after a refused import, the importer can read whether the award is there', async () => {
      await expectDenied(importAward(dbFor(who), who, sheetAwardDoc({ recipientId: 'player-404' })), 'a row the rules refuse for another reason')
      assert.equal((await getDoc(guildDoc(dbFor(who), `awards/${SHEET}`))).exists(), false, 'not there: the refusal is reported as it came')
      await expectAllowed(importAward(dbFor(who), who, sheetAwardDoc()), 'the import')
      await expectDenied(importAward(dbFor(who), who, sheetAwardDoc()), 'the same row again')
      assert.equal((await getDoc(guildDoc(dbFor(who), `awards/${SHEET}`))).exists(), true, 'there: reported as already imported')
    })
  })
}

describe('two leaders import the same row', () => {
  test('the second is refused, whoever saved first (design case 4)', async () => {
    await expectAllowed(importAward(dbFor('guildLeader'), 'guildLeader', addonAwardDoc()), 'the Guild Leader saves first')
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'the Raid Leader saves the same row')
    assert.equal((await stored(`awards/${ADDON}`))?.createdBy, UID.guildLeader)
  })
})

// match /awards/{awardId} and /auditLog/{entryId}: create, for everyone who is not a Guild or Raid Leader of this guild.
describe('nobody else can import an award', () => {
  for (const who of PERSONAS.filter((persona) => !RAID_STAFF.includes(persona))) {
    test(`${LABEL[who]} is refused a batch signed as the Raid Leader`, async () => {
      await expectDenied(importAward(dbFor(who), 'raidLeader', sheetAwardDoc()))
      await expectDenied(importAward(dbFor(who), 'raidLeader', addonAwardDoc()))
    })
  }
  // The batches above are refused by createdBy and the entry's author before the role is looked at. A Member's own batch is honest in every other
  // way (createdBy, by and byName are the Member's), so only canManageRaid on the award and on its entry refuses it, in a finished phase as well.
  test('a Member is refused a batch signed as themself', async () => {
    await expectDenied(importAward(dbFor('member'), 'member', sheetAwardDoc()))
    await expectDenied(importAward(dbFor('member'), 'member', addonAwardDoc()))
    await inPhase(2)
    await expectDenied(importAward(dbFor('member'), 'member', sheetAwardDoc({ phaseNo: 1 })), 'into a finished phase')
    assert.equal(await stored(`awards/${SHEET}`), undefined)
  })
})

describe('the source id is the document id', () => {
  const refused: [string, DocumentData, string?][] = [
    ['a document id that is not the source id', sheetAwardDoc(), 'sheet-0123456789abcdef0123-2'],
    ['a random document id', sheetAwardDoc(), 'AbCdEfGhIjKlMnOpQr01'],
    ['a source id with no prefix', sheetAwardDoc({ sourceId: '0123456789abcdef0123-1' })],
    ['a source id with another prefix', sheetAwardDoc({ sourceId: 'rclc-0123456789abcdef0123-1' })],
    ['a spreadsheet row with an addon id', sheetAwardDoc({ sourceId: 'addon-0123456789abcdef0123-1' })],
    ['an addon row with a spreadsheet id', addonAwardDoc({ sourceId: 'sheet-s-tpt2u0-q4tz-1' })],
    ['a prefix in capitals', sheetAwardDoc({ sourceId: 'SHEET-0123456789abcdef0123-1' })],
    ['a prefix alone', sheetAwardDoc({ sourceId: 'sheet-' })],
    ['a source id with a dot in it', sheetAwardDoc({ sourceId: 'sheet-0123.4567-1' })],
    ['a source id over 100 characters', sheetAwardDoc({ sourceId: `sheet-${'x'.repeat(95)}` })],
    ['a source id that is a number', sheetAwardDoc({ sourceId: 1 }), 'sheet-1'],
    ['a kind with no source id', sheetAwardDoc({ sourceId: undefined }), SHEET],
    ['a source id with no kind', sheetAwardDoc({ sourceKind: undefined, recordedBy: undefined })],
    ['a kind that is neither', sheetAwardDoc({ sourceKind: 'rclc', recordedBy: undefined, sourceId: 'rclc-1' })],
    ['a kind in capitals', sheetAwardDoc({ sourceKind: 'Sheet' })],
    ['a kind that is null', sheetAwardDoc({ sourceKind: null })],
  ]
  for (const [what, fields, id] of refused) {
    test(`${what} is refused`, async () => {
      await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', fields, { id }))
    })
  }

  test('a source id of exactly 100 characters is accepted', async () => {
    const sourceId = `sheet-${'x'.repeat(94)}`
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ sourceId })))
  })

  test('the ids the importer makes are accepted: a spreadsheet hash with its copy number, and an addon award id of 64 characters', async () => {
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ sourceId: 'sheet-0123456789abcdef0123-2' })), 'a second copy')
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc({ sourceId: `addon-${'A_b-9'.repeat(12)}abcd` })), 'the longest addon id')
  })
})

describe('the import fields', () => {
  const refused: [string, DocumentData][] = [
    ['Recorded by over 60 characters', sheetAwardDoc({ recordedBy: 'x'.repeat(61) })],
    ['Recorded by that is not text', sheetAwardDoc({ recordedBy: 7 })],
    ['Recorded by over 60 characters on an addon row', addonAwardDoc({ recordedBy: 'x'.repeat(61) })],
    ['Recorded by that is not text on an addon row', addonAwardDoc({ recordedBy: 7 })],
    ['an empty Recorded by on an addon row', addonAwardDoc({ recordedBy: '' })],
    ['an item ID of 0', sheetAwardDoc({ itemId: 0 })],
    ['a negative item ID', sheetAwardDoc({ itemId: -1 })],
    ['an item ID of 1.5', sheetAwardDoc({ itemId: 1.5 })],
    ['an item ID that is text', sheetAwardDoc({ itemId: '900001' })],
    ['an item ID over 100,000,000', sheetAwardDoc({ itemId: 100_000_001 })],
    ['a revision on a spreadsheet row', sheetAwardDoc({ sourceRev: REV })],
    ['an addon row without a revision', addonAwardDoc({ sourceRev: undefined })],
    ['a revision of 0', addonAwardDoc({ sourceRev: 0 })],
    ['a revision of 1.5', addonAwardDoc({ sourceRev: 1.5 })],
    ['a revision that is text', addonAwardDoc({ sourceRev: String(REV) })],
    ['a priority on a spreadsheet row', sheetAwardDoc({ sourcePriority: 'pr-blade' })],
    ['a priority over 120 characters', addonAwardDoc({ sourcePriority: 'x'.repeat(121) })],
    ['a priority that is not text', addonAwardDoc({ sourcePriority: ['pr-blade'] })],
    ['a priorityId (an import is never an award from a priority)', addonAwardDoc({ priorityId: 'pr-blade' })],
    ['an unknown field', sheetAwardDoc({ sourceSheet: 'Night 1' })],
  ]
  for (const [what, fields] of refused) {
    test(`${what} is refused`, async () => {
      await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', fields))
    })
  }

  test('the longest and the edge values are accepted', async () => {
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ recordedBy: 'x'.repeat(60), itemId: 100_000_000 })))
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc({ sourceRev: 1, sourcePriority: 'x'.repeat(120), itemId: 1 })))
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc({ sourceId: 'addon-s-edge-aaaa-1', recordedBy: 'x'.repeat(60) })), 'Recorded by of 60 on an addon row')
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc({ sourceId: 'addon-s-edge-aaaa-2', recordedBy: 'X' })), 'Recorded by of 1 on an addon row')
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc({ sourceId: 'addon-s-edge-aaaa-3', recordedBy: 'Zoë Ærinwald'.padEnd(60, 'ë') })), 'Recorded by of 60 characters, some not ASCII')
  })

  test('the import fields are checked like the rest of a manual award: a recipient not on the roster is refused', async () => {
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ recipientId: 'player-404' })))
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ decision: 'Roll' })))
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ awardedAt: '12/9/2026' })))
  })

  // An award typed with Record loot has no source. It may carry an item id; the fields of an import are refused without one.
  describe('on an award recorded by hand', () => {
    const byHand = (fields: DocumentData) => importAward(dbFor('raidLeader'), 'raidLeader', fields, { id: 'award-manual' })
    test('an item ID is accepted', async () => {
      await expectAllowed(byHand(manualAwardDoc({ itemId: 900001 })))
    })
    for (const [field, value] of [['recordedBy', 'Mirelle Dunmore'], ['sourceRev', REV], ['sourcePriority', 'pr-blade'], ['sourceId', 'award-manual']] as const) {
      test(`${field} without a kind is refused`, async () => {
        await expectDenied(byHand(manualAwardDoc({ [field]: value })))
      })
    }
  })
})

describe('the entry of an imported award', () => {
  const wrong: [string, DocumentData, ImportOptions][] = [
    ['no entry', sheetAwardDoc(), { skipEntry: true }],
    ['an entry described with Record loot\'s field list, which leaves where it came from out', sheetAwardDoc(), { fieldList: manualAwardCreateFields }],
    ['an entry that leaves the kind out', sheetAwardDoc(), { fieldList: importedAwardCreateFields.filter((field) => field !== 'sourceKind') }],
    ['an entry that leaves the source id out', sheetAwardDoc(), { fieldList: importedAwardCreateFields.filter((field) => field !== 'sourceId') }],
    ['an entry that leaves Recorded by out', sheetAwardDoc(), { fieldList: importedAwardCreateFields.filter((field) => field !== 'recordedBy') }],
    ['an entry that leaves the item ID out', sheetAwardDoc(), { fieldList: importedAwardCreateFields.filter((field) => field !== 'itemId') }],
    ['an entry that leaves the revision out', addonAwardDoc(), { fieldList: importedAwardCreateFields.filter((field) => field !== 'sourceRev') }],
    ['an entry that leaves the priority out', addonAwardDoc(), { fieldList: importedAwardCreateFields.filter((field) => field !== 'sourcePriority') }],
    ['an entry that leaves an addon row\'s Recorded by out', addonAwardDoc({ recordedBy: 'Garrick Vole' }), { fieldList: importedAwardCreateFields.filter((field) => field !== 'recordedBy') }],
    ['an entry with another Recorded by on an addon row', addonAwardDoc({ recordedBy: 'Garrick Vole' }), { audit: { after: { ...addonAwardDoc(), recordedBy: 'Jorren Ashvale' } } }],
    ['an entry that says it came from the addon', sheetAwardDoc(), { audit: { after: { ...sheetAwardDoc(), sourceKind: 'addon' } } }],
    ['an entry with another source id', sheetAwardDoc(), { audit: { after: { ...sheetAwardDoc(), sourceId: 'sheet-0123456789abcdef0123-2' } } }],
    ['an entry with another Recorded by', sheetAwardDoc(), { audit: { after: { ...sheetAwardDoc(), recordedBy: 'Jorren Ashvale' } } }],
    ['an entry with another item ID', sheetAwardDoc(), { audit: { after: { ...sheetAwardDoc(), itemId: 900009 } } }],
    ['an entry with another revision', addonAwardDoc(), { audit: { after: { ...addonAwardDoc(), sourceRev: REV + 1 } } }],
    ['an entry with another priority', addonAwardDoc(), { audit: { after: { ...addonAwardDoc(), sourcePriority: 'pr-other' } } }],
    ['an entry that lists the kind but gives it no value', sheetAwardDoc(), { audit: { after: without(sheetAwardDoc(), 'sourceKind') } }],
    ['an entry that claims an earlier source', sheetAwardDoc(), { audit: { before: { sourceKind: 'addon' } } }],
    ['an entry filed at revision 2', sheetAwardDoc(), { audit: { rev: 2 } }],
    ['an entry that says it is an edit', sheetAwardDoc(), { audit: { action: 'edit' } }],
  ]
  for (const [what, fields, options] of wrong) {
    test(`${what} is refused`, async () => {
      await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', fields, options))
    })
  }
})

// The widest entries an import makes, for the expression budget (see the headroom note above awardFieldsLogged in firestore.rules): every field an
// addon row can have (14 listed) and every field a spreadsheet row can have (12), with the longest values. A new field or check in auditDescribesChange
// has to leave these passing, as it has to leave the widest tests in roster-ids.test.ts, loot-tables.test.ts and batch-budget.test.ts passing.
describe('the widest entries an import makes', () => {
  test('an addon row with all fourteen fields and the longest values', async () => {
    const fields = addonAwardDoc({ item: 'x'.repeat(120), encounter: 'x'.repeat(120), awardNote: 'x'.repeat(500), sourceId: `addon-${'x'.repeat(94)}`, sourcePriority: 'x'.repeat(120), recordedBy: 'x'.repeat(60), itemId: 100_000_000, sourceRev: 2 ** 53 - 1 })
    await expectAllowed(importAward(dbFor('guildLeader'), 'guildLeader', fields))
    assert.equal((await stored(`auditLog/${entryId('award', fields.sourceId, 1)}`))?.changed.length, 14)
  })
  test('a spreadsheet row with all twelve fields and the longest values', async () => {
    const fields = sheetAwardDoc({ item: 'x'.repeat(120), encounter: 'x'.repeat(120), awardNote: 'x'.repeat(500), sourceId: `sheet-${'x'.repeat(94)}`, recordedBy: 'x'.repeat(60), itemId: 100_000_000 })
    await expectAllowed(importAward(dbFor('guildLeader'), 'guildLeader', fields))
    assert.equal((await stored(`auditLog/${entryId('award', fields.sourceId, 1)}`))?.changed.length, 12)
  })
  test('an addon row corrected in every field an edit can change at once', async () => {
    await expectAllowed(importAward(dbFor('guildLeader'), 'guildLeader', addonAwardDoc({ awardNote: 'x'.repeat(500), recordedBy: 'x'.repeat(60) })))
    await expectAllowed(fixAward(dbFor('guildLeader'), 'guildLeader', ADDON, { recipient: rosterDoc(3).name, recipientId: PLAYER_3, awardedAt: '2026-12-10', awardNote: 'y'.repeat(500), decision: 'council', status: 'removed', removedReason: 'x'.repeat(300), sourceRev: REV + 1 }, 'remove', 'x'.repeat(300)))
  })
})

// MEMBER-013's roster deletion guard (settings/rosterDeletionGuard, written by the server only). While a deletion checks for references, it freezes every
// award write, an import and an import's edit included. After the first deletion it holds the deleted ids, the deleted character's roster entry is gone,
// and an import naming it is refused like any id the roster does not have. The widest import entries still fit with the guard in place.
const guardState = (state: string, deletedIds: string[] = []) => asAdmin((db) => setDoc(guildDoc(db, 'settings/rosterDeletionGuard'), { deletedIds, state }))

describe('the roster deletion guard (MEMBER-013)', () => {
  test('a freeze refuses an import and an import\'s edit until it is released', async () => {
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'an import before the freeze')
    await guardState('frozen')
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc()), 'a new import')
    await expectDenied(fixAward(dbFor('guildLeader'), 'guildLeader', ADDON, { sourceRev: REV + 1 }, 'edit', KEPT_APP), 'keeping the app\'s version over a later copy')
    await guardState('active')
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc()), 'a new import after the freeze')
    await expectAllowed(fixAward(dbFor('guildLeader'), 'guildLeader', ADDON, { sourceRev: REV + 1 }, 'edit', KEPT_APP), 'the edit after the freeze')
  })
  test('after a deletion, an import naming the deleted character is refused, and one naming a character on the roster is saved', async () => {
    await guardState('active', ['p-deleted'])
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ recipient: 'Halden', recipientId: 'p-deleted' })), 'the deleted character')
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc()), 'a character on the roster')
  })
  test('the widest import and the widest edit of one still fit with the guard in place', async () => {
    await guardState('active', ['p-deleted'])
    const fields = addonAwardDoc({ item: 'x'.repeat(120), encounter: 'x'.repeat(120), awardNote: 'x'.repeat(500), sourceId: `addon-${'x'.repeat(94)}`, sourcePriority: 'x'.repeat(120), recordedBy: 'x'.repeat(60), itemId: 100_000_000, sourceRev: 2 ** 53 - 2 })
    await expectAllowed(importAward(dbFor('guildLeader'), 'guildLeader', fields), 'the widest import')
    await expectAllowed(fixAward(dbFor('guildLeader'), 'guildLeader', fields.sourceId, { recipient: rosterDoc(3).name, recipientId: PLAYER_3, awardedAt: '2026-12-10', awardNote: 'y'.repeat(500), decision: 'council', status: 'removed', removedReason: 'x'.repeat(300), sourceRev: 2 ** 53 - 1 }, 'remove', 'x'.repeat(300)), 'the widest edit')
  })
})

// A conflict choice is the audited award edit Fix receipt writes (award-import.md, Conflicts), with the reason saying it came from an import.
for (const who of RAID_STAFF as readonly Staff[]) {
  describe(`a ${LABEL[who]} corrects an imported award`, () => {
    test('a spreadsheet row\'s changes are an ordinary edit, and where it came from stays', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc()), 'the import')
      await expectAllowed(fixAward(dbFor(who), who, SHEET, { awardNote: 'won the roll-off', decision: 'council' }, 'edit', CHANGED_BY_SHEET))
      const award = await stored(`awards/${SHEET}`)
      assert.equal(award?.rev, 2)
      assert.deepEqual([award?.sourceKind, award?.sourceId, award?.recordedBy, award?.itemId], ['sheet', SHEET, 'Mirelle Dunmore', 900001])
      const logged = await stored(`auditLog/${entryId('award', SHEET, 2)}`)
      assert.deepEqual(logged?.changed, ['awardNote', 'decision'])
      assert.equal(logged?.reason, CHANGED_BY_SHEET)
    })

    test('Fix receipt moves an imported award to someone else, and removes one with a reason', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc()), 'the import')
      await expectAllowed(fixAward(dbFor(who), who, SHEET, { recipient: rosterDoc(3).name, recipientId: PLAYER_3 }, 'edit'), 'a move')
      await expectAllowed(fixAward(dbFor(who), who, SHEET, { status: 'removed', removedReason: 'Entered twice' }, 'remove', 'Entered twice'), 'a removal')
      assert.equal((await stored(`awards/${SHEET}`))?.status, 'removed')
    })

    test('an addon row\'s change takes its revision, logged with the old and new revision', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'the import')
      await expectAllowed(fixAward(dbFor(who), who, ADDON, { awardNote: 'Changed in the game', sourceRev: REV + 60 }, 'edit', CHANGED_BY_ADDON))
      const logged = await stored(`auditLog/${entryId('award', ADDON, 2)}`)
      assert.deepEqual(logged?.changed, ['awardNote', 'sourceRev'])
      assert.deepEqual(logged?.before, { awardNote: '', sourceRev: REV })
      assert.deepEqual(logged?.after, { awardNote: 'Changed in the game', sourceRev: REV + 60 })
    })

    test('keeping the app\'s version over an addon row records the revision alone', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'the import')
      await expectAllowed(fixAward(dbFor(who), who, ADDON, { sourceRev: REV + 1 }, 'edit', KEPT_APP))
      const award = await stored(`awards/${ADDON}`)
      assert.equal(award?.sourceRev, REV + 1)
      assert.equal(award?.rev, 2)
    })

    test('a removal in the addon removes the award and takes its revision in one entry', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'the import')
      await expectAllowed(fixAward(dbFor(who), who, ADDON, { status: 'removed', removedReason: REMOVED_IN_ADDON, sourceRev: REV + 1 }, 'remove', REMOVED_IN_ADDON))
      const award = await stored(`awards/${ADDON}`)
      assert.equal(award?.status, 'removed')
      assert.equal(award?.sourceRev, REV + 1)
    })

    // The importer's other addon writes (awardImport.ts planImport): a removal that also takes a field from the addon's copy, a restore of an award the
    // app removed, and a change at the revision the app already took (a crash in the game), which leaves the revision as it is.
    test('a removal in the addon that also takes its note is one removal, with the note and the revision in its entry', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'the import')
      const removal = { awardNote: 'Given to the wrong player', sourceRev: REV + 1, status: 'removed', removedReason: REMOVED_IN_ADDON }
      await expectDenied(editRaw(dbFor(who), who, ADDON, removal, 'edit', REMOVED_IN_ADDON), 'logged as an edit, not a removal')
      await expectAllowed(fixAward(dbFor(who), who, ADDON, removal, 'remove', REMOVED_IN_ADDON))
      const logged = await stored(`auditLog/${entryId('award', ADDON, 2)}`)
      assert.equal(logged?.action, 'remove')
      assert.deepEqual([...(logged?.changed ?? [])].sort(), ['awardNote', 'removedReason', 'sourceRev', 'status'])
    })

    test('an award the app removed is restored by an addon copy that still has it, taking its revision', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'the import')
      await expectAllowed(fixAward(dbFor('raidLeader'), 'raidLeader', ADDON, { status: 'removed', removedReason: 'Entered twice' }, 'remove', 'Entered twice'), 'removed in the app')
      await expectAllowed(fixAward(dbFor(who), who, ADDON, { status: 'active', removedReason: undefined, sourceRev: REV + 1 }, 'edit', CHANGED_BY_ADDON))
      const award = await stored(`awards/${ADDON}`)
      assert.deepEqual([award?.status, 'removedReason' in (award ?? {}), award?.sourceRev, award?.rev], ['active', false, REV + 1, 3])
    })

    test('a change at the revision the app already took leaves the revision as it is', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'the import')
      await expectAllowed(fixAward(dbFor(who), who, ADDON, { awardNote: 'Written after a crash' }, 'edit', CHANGED_BY_ADDON))
      assert.equal((await stored(`awards/${ADDON}`))?.sourceRev, REV)
      await expectDenied(editRaw(dbFor(who), who, ADDON, { sourceRev: REV }), 'the same revision written as a change')
    })

    test('the revision never goes down, and never stays when an edit says it changed', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'the import')
      await expectDenied(editRaw(dbFor(who), who, ADDON, { sourceRev: REV - 1 }), 'a lower revision')
      await expectDenied(editRaw(dbFor(who), who, ADDON, { sourceRev: 0 }), 'a revision of 0')
      await expectDenied(editRaw(dbFor(who), who, ADDON, { sourceRev: REV + 0.5 }), 'a revision that is not whole')
      await expectDenied(editRaw(dbFor(who), who, ADDON, { sourceRev: String(REV + 1) }), 'a revision that is text')
      await expectDenied(editRaw(dbFor(who), who, ADDON, { sourceRev: null }), 'the revision taken away')
    })

    test('a rising revision has to be logged truthfully', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'the import')
      const db = dbFor(who)
      const batch = (audit: DocumentData) => {
        const write = writeBatch(db)
        write.update(guildDoc(db, `awards/${ADDON}`), { sourceRev: REV + 1, rev: 2, updatedBy: UID[who], updatedAt: serverTimestamp() })
        write.set(guildDoc(db, `auditLog/${entryId('award', ADDON, 2)}`), clean(entry(who, 'award', ADDON, 2, { item: 'Example Band', ...audit })))
        return write.commit()
      }
      await expectDenied(batch({ changed: [], before: {}, after: {} }), 'not logged')
      await expectDenied(batch({ changed: ['sourceRev'], before: { sourceRev: REV - 5 }, after: { sourceRev: REV + 1 } }), 'a wrong old revision')
      await expectDenied(batch({ changed: ['sourceRev'], before: { sourceRev: REV }, after: { sourceRev: REV + 9 } }), 'a wrong new revision')
      await expectAllowed(batch({ changed: ['sourceRev'], before: { sourceRev: REV }, after: { sourceRev: REV + 1 } }), 'logged truthfully')
    })

    test('a revision is never added to an award that has none', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc()), 'a spreadsheet row')
      await expectDenied(editRaw(dbFor(who), who, SHEET, { sourceRev: REV }), 'on a spreadsheet row')
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', manualAwardDoc(), { id: 'award-manual' }), 'an award recorded by hand')
      await expectDenied(editRaw(dbFor(who), who, 'award-manual', { sourceRev: REV }), 'on an award recorded by hand')
      await asAdmin((db) => setDoc(guildDoc(db, 'awards/award-old'), awardDoc({ phaseNo: 0 })))
      await expectDenied(editRaw(dbFor(who), who, 'award-old', { sourceRev: REV }), 'on an award from a priority made before the Log')
    })

    test('where it came from cannot be changed, added or taken away', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc()), 'a spreadsheet row')
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc()), 'an addon row')
      const MASTERED = 'addon-s-tpt2u0-q4tz-2'
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc({ sourceId: MASTERED, recordedBy: 'Garrick Vole' })), 'an addon row with Recorded by')
      const attempts: [string, string, DocumentData][] = [
        ['the kind', SHEET, { sourceKind: 'addon' }],
        ['the source id', SHEET, { sourceId: 'sheet-0123456789abcdef0123-2' }],
        ['Recorded by', SHEET, { recordedBy: 'Jorren Ashvale' }],
        ['the item ID', SHEET, { itemId: 900009 }],
        ['the priority', ADDON, { sourcePriority: 'pr-other' }],
        ['the kind taken away', SHEET, { sourceKind: null }],
        ['the source id taken away', ADDON, { sourceId: null }],
        ['Recorded by taken away', SHEET, { recordedBy: null }],
        ['the item ID taken away', SHEET, { itemId: null }],
        ['the priority taken away', ADDON, { sourcePriority: null }],
        ['Recorded by added to an addon row', ADDON, { recordedBy: 'Jorren Ashvale' }],
        ['an addon row\'s Recorded by', MASTERED, { recordedBy: 'Jorren Ashvale' }],
        ['an addon row\'s Recorded by taken away', MASTERED, { recordedBy: null }],
        ['a priority added to a spreadsheet row', SHEET, { sourcePriority: 'pr-blade' }],
      ]
      for (const [what, id, changes] of attempts) await expectDenied(editRaw(dbFor(who), who, id, changes), what)
    })

    test('an award recorded by hand cannot be passed off as imported afterwards', async () => {
      await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', manualAwardDoc(), { id: 'award-manual' }), 'an award recorded by hand')
      await expectDenied(editRaw(dbFor(who), who, 'award-manual', { sourceKind: 'sheet', sourceId: 'award-manual' }), 'a kind and an id')
      await expectDenied(editRaw(dbFor(who), who, 'award-manual', { recordedBy: 'Mirelle Dunmore' }), 'Recorded by')
      await expectDenied(editRaw(dbFor(who), who, 'award-manual', { itemId: 900001 }), 'an item ID')
    })
  })
}

// Saving into a finished phase (award-import.md section 9 item 4): an import, and only an import, may name any phase up to the current one, so a raid night
// uploaded after the next phase started is filed under the phase it belongs to. An award recorded by hand stays in the current phase.
describe('the phase of an imported award', () => {
  test('is the current phase or a finished one', async () => {
    await inPhase(2)
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ phaseNo: 2 })), 'the current phase')
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ phaseNo: 1, sourceId: 'sheet-0123456789abcdef0123-2' })), 'a spreadsheet row, the phase before')
    await expectAllowed(importAward(dbFor('guildLeader'), 'guildLeader', addonAwardDoc({ phaseNo: 0 })), 'an addon row, the first phase')
  })
  test('an import into a finished phase is logged with where it came from and its phase', async () => {
    await inPhase(2)
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ phaseNo: 0 })))
    const logged = await stored(`auditLog/${entryId('award', SHEET, 1)}`)
    assert.equal(logged?.after.sourceKind, 'sheet')
    assert.equal(logged?.after.phaseNo, 0)
  })
  test('the next phase, or one further on, is refused', async () => {
    await inPhase(2)
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ phaseNo: 3 })), 'the next phase')
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', addonAwardDoc({ phaseNo: 30 })), 'phase 30')
  })
  test('with no phase closed, only phase 0 is accepted', async () => {
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ phaseNo: 1 })), 'phase 1, with no settings stored')
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ phaseNo: 0 })), 'phase 0')
  })
  test('an award recorded by hand is still refused in a finished phase, with or without an item ID', async () => {
    await inPhase(2)
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', manualAwardDoc({ phaseNo: 1 }), { id: 'award-manual' }), 'without an item ID')
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', manualAwardDoc({ phaseNo: 1, itemId: 900001 }), { id: 'award-manual' }), 'with an item ID')
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', manualAwardDoc({ phaseNo: 2 }), { id: 'award-manual' }), 'the current phase')
  })
  test('an imported award in a finished phase is corrected like any other', async () => {
    await inPhase(2)
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ phaseNo: 1 })), 'the import')
    await expectAllowed(fixAward(dbFor('guildLeader'), 'guildLeader', SHEET, { awardNote: 'won the roll-off' }, 'edit', CHANGED_BY_SHEET))
    assert.equal((await stored(`awards/${SHEET}`))?.phaseNo, 1)
  })
})

describe('what the importer leaves out', () => {
  test('a row with no recipient id (disenchanted or banked, design section 10) is refused', async () => {
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', without(sheetAwardDoc(), 'recipientId', 'recipient')))
  })
  test('a recipient name that is not the roster\'s name for the id is refused', async () => {
    await expectDenied(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ recipient: 'Garrick Vole' })))
    await expectAllowed(importAward(dbFor('raidLeader'), 'raidLeader', sheetAwardDoc({ recipient: rosterDoc(2).name, recipientId: PLAYER_2 })))
  })
})
