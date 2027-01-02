// A raid's attendance (RAID-005): match /attendance/{recordId} and /attendanceLog/{entryId}. Each raid of a scheduled raid, the 40 and the 20s, has a record
// of its own; a whole night's record, as they were at first, can only be corrected. Guild and Raid Leaders read and write both; Members,
// strangers, other guilds and signed-out visitors read and write neither. A record is written only with its entry in the same batch, rev 1 and then
// one more each time, for a raid that exists, has started and is not cancelled, carrying the raid's date and name. Neither is ever deleted, and an
// entry is never changed. The rules cannot look inside `people`; the app's validator does (tests/unit/attendance.test.ts).
import assert from 'node:assert/strict'
import { beforeEach, describe, test } from 'node:test'
import { deleteDoc, deleteField, getDoc, getDocs, query, serverTimestamp, setDoc, Timestamp, updateDoc, where, writeBatch, type DocumentData } from 'firebase/firestore'
import { attendanceChange, attendancePeopleProblems, attendanceRecordId, readAttendanceRecord, type AttendancePeople, type AttendanceRun } from '../../src/shared/raids/attendance.ts'
import { LABEL, PERSONAS, RAID_STAFF, UID, displayNameOf, type Persona } from './support/fixtures.ts'
import { asAdmin, dbFor, expectAllowed, expectDenied, guildCollection, guildDoc, outcomeOf, setUpGuildEmulator, stored } from './support/harness.ts'
import { RECORD, RUN, STARTED, STARTED_DATE, STARTED_NAME, attendancePeople, attendanceRow, saveAttendance, seedRaid, startedRaidDoc, storeAttendance, type SaveOptions } from './support/attendance.ts'

setUpGuildEmulator()

const HOUR = 3_600_000
const record = () => stored(`attendance/${RECORD}`)
const entryOf = (rev: number) => stored(`attendanceLog/attendance_${RECORD}_${rev}`)
const save = (options: SaveOptions = {}, who: Persona = 'raidLeader') => saveAttendance(dbFor(who), who, options)
/** The stored people with one row changed: Invented Raider 0 came late. */
const corrected = (people: AttendancePeople = attendancePeople(3)): AttendancePeople => ({ ...people, 'uid:uid-raider-0': attendanceRow(0, { category: 'late', lateStep: '15-60', credit: 0.5 }) })
const isStaff = (who: Persona) => RAID_STAFF.includes(who)

beforeEach(() => seedRaid(STARTED, startedRaidDoc()))

describe('reading attendance', () => {
  for (const who of PERSONAS) {
    const expected = isStaff(who) ? 'allowed' : 'denied'
    test(`a ${LABEL[who]} is ${expected} reading records and history`, async () => {
      await storeAttendance()
      const db = dbFor(who)
      assert.equal(await outcomeOf(getDoc(guildDoc(db, `attendance/${RECORD}`))), expected, 'getting a record')
      assert.equal(await outcomeOf(getDocs(guildCollection(db, 'attendance'))), expected, 'listing the records')
      assert.equal(await outcomeOf(getDocs(query(guildCollection(db, 'attendance'), where('raidDate', '>=', '2026-10-01')))), expected, 'the records since a date (the list in Raid History)')
      assert.equal(await outcomeOf(getDoc(guildDoc(db, `attendanceLog/attendance_${RECORD}_1`))), expected, 'getting an entry')
      assert.equal(await outcomeOf(getDocs(guildCollection(db, 'attendanceLog'))), expected, 'listing the history')
      assert.equal(await outcomeOf(getDocs(query(guildCollection(db, 'attendanceLog'), where('raidId', '==', STARTED)))), expected, "one raid's history")
    })
  }

  test('a removed member reads nothing', async () => {
    await storeAttendance()
    await asAdmin((db) => updateDoc(guildDoc(db, `members/${UID.raidLeader}`), { role: 'Removed' }))
    const db = dbFor('raidLeader')
    await expectDenied(getDoc(guildDoc(db, `attendance/${RECORD}`)))
    await expectDenied(getDocs(guildCollection(db, 'attendanceLog')))
  })
})

describe('writing attendance, by role', () => {
  for (const who of PERSONAS) {
    const expected = isStaff(who) ? 'allowed' : 'denied'
    test(`a ${LABEL[who]} is ${expected} recording a raid, and correcting it`, async () => {
      assert.equal(await outcomeOf(save({}, who)), expected, 'the first record')
      if (!(await record())) await storeAttendance()
      assert.equal(await outcomeOf(save({ people: corrected() }, who)), expected, 'a correction')
    })
  }

  for (const who of PERSONAS) {
    test(`a ${LABEL[who]} cannot delete a record, or change or delete an entry`, async () => {
      await storeAttendance()
      const db = dbFor(who)
      await expectDenied(deleteDoc(guildDoc(db, `attendance/${RECORD}`)), 'deleting a record')
      await expectDenied(updateDoc(guildDoc(db, `attendanceLog/attendance_${RECORD}_1`), { reason: 'rewritten' }), 'changing an entry')
      await expectDenied(setDoc(guildDoc(db, `attendanceLog/attendance_${RECORD}_1`), { reason: 'rewritten' }), 'overwriting an entry')
      await expectDenied(deleteDoc(guildDoc(db, `attendanceLog/attendance_${RECORD}_1`)), 'deleting an entry')
      assert.ok(await record())
      assert.ok(await entryOf(1))
    })
  }

  test('a record is not deleted even with an entry in the same batch', async () => {
    await storeAttendance()
    const db = dbFor('guildLeader')
    const people = attendancePeople(3)
    const batch = writeBatch(db)
    batch.delete(guildDoc(db, `attendance/${RECORD}`))
    batch.set(guildDoc(db, `attendanceLog/attendance_${RECORD}_2`), {
      at: serverTimestamp(), by: UID.guildLeader, byName: displayNameOf(UID.guildLeader), raidId: STARTED, rev: 2, action: 'edit', item: STARTED_NAME,
      changed: ['raidDate', 'raidName', 'people'], before: { raidDate: STARTED_DATE, raidName: STARTED_NAME, people }, after: {},
    })
    await expectDenied(batch.commit())
    assert.ok(await record())
    assert.equal(await entryOf(2), undefined)
  })
})

describe('a record and its entry', () => {
  test('the first record is revision 1 with a create entry that lists all three fields', async () => {
    const people = attendancePeople(5)
    await expectAllowed(save({ people }))
    const saved = await record()
    assert.equal(saved?.rev, 1)
    assert.equal(saved?.createdBy, UID.raidLeader)
    assert.deepEqual(saved?.people, people)
    const entry = await entryOf(1)
    assert.equal(entry?.action, 'create')
    assert.equal(entry?.item, STARTED_NAME)
    assert.deepEqual(entry?.changed, ['raidDate', 'raidName', 'people'])
    assert.deepEqual(entry?.before, {})
  })

  test('a correction is the next revision, keeps who recorded it, and its entry says what it was and is', async () => {
    await expectAllowed(save({}, 'raidLeader'))
    await expectAllowed(save({ people: corrected(), reason: 'Came 20 minutes late' }, 'guildLeader'))
    const saved = await record()
    assert.equal(saved?.rev, 2)
    assert.equal(saved?.createdBy, UID.raidLeader)
    assert.equal(saved?.updatedBy, UID.guildLeader)
    const entry = await entryOf(2)
    assert.equal(entry?.action, 'edit')
    assert.deepEqual(entry?.changed, ['people'])
    assert.deepEqual(entry?.before, { people: attendancePeople(3) })
    assert.deepEqual(entry?.after, { people: corrected() })
    assert.equal(entry?.reason, 'Came 20 minutes late')
    await expectAllowed(save({ people: attendancePeople(4) }))
    assert.equal((await record())?.rev, 3)
  })

  test('a record without its entry is refused, first or correction', async () => {
    await expectDenied(save({ skipEntry: true }))
    assert.equal(await record(), undefined)
    await storeAttendance()
    await expectDenied(save({ people: corrected(), skipEntry: true }))
    assert.equal((await record())?.rev, 1)
  })

  test('an entry without its record is refused, first or correction', async () => {
    await expectDenied(save({ skipRecord: true }))
    assert.equal(await entryOf(1), undefined)
    await storeAttendance()
    await expectDenied(save({ people: corrected(), skipRecord: true }))
    assert.equal(await entryOf(2), undefined)
  })

  test('an entry left from an earlier request cannot stand in for a new one', async () => {
    await storeAttendance()
    await asAdmin((db) => setDoc(guildDoc(db, `attendanceLog/attendance_${RECORD}_2`), {
      at: Timestamp.fromMillis(Date.now() - HOUR), by: UID.raidLeader, byName: displayNameOf(UID.raidLeader), raidId: STARTED, rev: 2, action: 'edit', item: STARTED_NAME,
      changed: ['people'], before: {}, after: {},
    }))
    await expectDenied(save({ people: corrected(), skipEntry: true }))
    assert.equal((await record())?.rev, 1)
  })

  test('a correction that changes nothing is refused', async () => {
    await storeAttendance()
    await expectDenied(save({ people: attendancePeople(3) }))
  })
})

describe('revisions', () => {
  const refusedFirst: [string, SaveOptions][] = [
    ['a first record at revision 2', { record: { rev: 2 }, entry: { rev: 2 }, entryId: `attendance_${RECORD}_2` }],
    ['a first record whose entry is for revision 2', { entry: { rev: 2 }, entryId: `attendance_${RECORD}_2` }],
    ['a first record with an edit entry', { entry: { action: 'edit' } }],
    ['a first record whose entry id has another revision', { entryId: `attendance_${RECORD}_7` }],
    ['a revision that is not a whole number', { record: { rev: '1' } }],
  ]
  for (const [what, options] of refusedFirst) {
    test(`${what} is refused`, async () => {
      await expectDenied(save(options))
      assert.equal(await record(), undefined)
    })
  }

  const refusedEdit: [string, SaveOptions][] = [
    ['a correction that skips a revision', { record: { rev: 3 }, entry: { rev: 3 }, entryId: `attendance_${RECORD}_3` }],
    ['a correction that keeps the revision', { record: { rev: 1 }, entry: { rev: 1 }, entryId: `attendance_${RECORD}_1` }],
    ['a correction whose entry is for another revision', { entry: { rev: 3 }, entryId: `attendance_${RECORD}_3` }],
    ['a correction with a create entry', { entry: { action: 'create', before: {} } }],
  ]
  for (const [what, options] of refusedEdit) {
    test(`${what} is refused`, async () => {
      await storeAttendance()
      await expectDenied(save({ people: corrected(), ...options }))
      assert.equal((await record())?.rev, 1)
    })
  }
})

describe('the entry has to tell the truth', () => {
  const refused: [string, SaveOptions][] = [
    ['a before that is not what was stored', { entry: { before: { people: attendancePeople(2) } } }],
    ['an after that is not what is saved', { entry: { after: { people: attendancePeople(3) } } }],
    ['a field listed that did not change', { entry: { changed: ['people', 'raidName'], before: { people: attendancePeople(3), raidName: STARTED_NAME }, after: { people: corrected(), raidName: STARTED_NAME } } }],
    ['a field that changed left out', { entry: { changed: ['raidName'], before: { raidName: STARTED_NAME }, after: { raidName: STARTED_NAME } } }],
    ['nothing listed', { entry: { changed: [], before: {}, after: {} } }],
    ['a value given for a field it does not list', { entry: { before: { people: attendancePeople(3), raidDate: STARTED_DATE } } }],
    ['no before at all', { entry: { before: undefined } }],
    ['an item that is not the raid name', { entry: { item: 'Another Raid' } }],
    ['an entry by someone else', { entry: { by: UID.guildLeader } }],
    ['an entry under another name', { entry: { byName: 'Somebody Else' } }],
    ['an entry dated by the browser', { entry: { at: new Date('2026-10-31T00:00:00Z') } }],
    ['an entry under another id', { entryId: `attendance_${RECORD}_2x` }],
    ['an entry for another raid', { entry: { raidId: 'raid-1' } }],
    ["an entry for another of the night's raids", { entry: { record: `${STARTED}.20.green` } }],
    ['an entry that does not say which record it is about', { entry: { record: undefined } }],
    ['a reason of 301 characters', { reason: 'x'.repeat(301) }],
    ['an entry with a field the app does not write', { entry: { phase: 2 } }],
    ['an entry with an unknown action', { entry: { action: 'remove' } }],
  ]
  for (const [what, options] of refused) {
    test(`${what} is refused`, async () => {
      await storeAttendance()
      await expectDenied(save({ people: corrected(), ...options }))
      assert.equal((await record())?.rev, 1)
      assert.equal(await entryOf(2), undefined)
    })
  }

  test('a reason of 300 characters is accepted', async () => {
    await storeAttendance()
    await expectAllowed(save({ people: corrected(), reason: 'x'.repeat(300) }))
  })

  test('an entry whose after holds a field it does not list is refused', async () => {
    await storeAttendance()
    await expectDenied(save({ people: corrected(), entry: { after: { people: corrected(), raidName: 'Invented Forged Name' } } }))
    assert.equal((await record())?.rev, 1)
  })

  test('a field listed twice is refused', async () => {
    await storeAttendance()
    await expectDenied(save({ people: corrected(), entry: { changed: ['people', 'people'] } }))
    assert.equal((await record())?.rev, 1)
  })

  test("after a rename, a correction whose entry gives a false old or new raid name is refused", async () => {
    await storeAttendance()
    await seedRaid(STARTED, startedRaidDoc({ name: 'Invented Renamed Night' }))
    // The people are unchanged, so the honest entry lists raidName alone, from the stored name to the raid's name now.
    await expectDenied(save({ entry: { before: { raidName: 'Invented Wrong Old Name' } } }), 'a false old name')
    await expectDenied(save({ entry: { after: { raidName: 'Invented Wrong New Name' } } }), 'a false new name')
    assert.equal((await record())?.rev, 1)
    await expectAllowed(save(), 'the honest correction')
    assert.equal((await entryOf(2))?.after?.raidName, 'Invented Renamed Night')
  })

  test("a first record whose entry gives a raid date that is not the raid's is refused", async () => {
    await expectDenied(save({ entry: { after: { raidDate: '2001-01-01', raidName: STARTED_NAME, people: attendancePeople(3) } } }))
    assert.equal(await record(), undefined)
  })

  for (const [what, value] of [['a string', 'not a map'], ['a list', ['uid:uid-raider-0']]] as const) {
    test(`people that is ${what}, with an entry that says so, is refused`, async () => {
      await expectDenied(save({ record: { people: value }, entry: { after: { raidDate: STARTED_DATE, raidName: STARTED_NAME, people: value } } }))
      assert.equal(await record(), undefined)
    })
  }

  test("an entry under one raid's id that describes another raid's change is refused", async () => {
    // Two recorded raids changed in one batch: the entry under the first raid's id honestly describes the second raid's change, so the first raid's
    // change would have no entry of its own (its history, read by raidId, would not show it). Only the entry id check can refuse this.
    const OTHER = 'raid-started-other'
    await seedRaid(OTHER, startedRaidDoc())
    await storeAttendance()
    await storeAttendance(OTHER)
    const uid = UID.raidLeader
    const db = dbFor('raidLeader')
    const stored3 = attendancePeople(3)
    const otherNext = { raidDate: STARTED_DATE, raidName: STARTED_NAME, people: corrected(stored3) }
    const otherId = attendanceRecordId(OTHER, RUN)
    const otherChange = attendanceChange(readAttendanceRecord(otherId, (await stored(`attendance/${otherId}`))!), otherNext)!
    const entry = { at: serverTimestamp(), by: uid, byName: displayNameOf(uid), raidId: OTHER, record: otherId, ...otherChange }
    const update = (people: AttendancePeople) => ({ raidDate: STARTED_DATE, raidName: STARTED_NAME, people, rev: 2, updatedBy: uid, updatedAt: serverTimestamp() })
    const batch = writeBatch(db)
    batch.update(guildDoc(db, `attendance/${RECORD}`), update({ ...stored3, 'uid:uid-raider-0': attendanceRow(0, { category: 'absent-last-minute', credit: 0 }) }))
    batch.set(guildDoc(db, `attendanceLog/attendance_${RECORD}_2`), entry)
    batch.update(guildDoc(db, `attendance/${otherId}`), update(otherNext.people))
    batch.set(guildDoc(db, `attendanceLog/attendance_${otherId}_2`), entry)
    await expectDenied(batch.commit())
    assert.equal((await record())?.rev, 1)
    assert.equal((await stored(`attendance/${otherId}`))?.rev, 1)
  })

  test('a first record whose entry gives a value before is refused', async () => {
    await expectDenied(save({ entry: { before: { raidName: 'Earlier Name', raidDate: STARTED_DATE, people: {} } } }))
    await expectDenied(save({ entry: { after: { raidName: STARTED_NAME, raidDate: STARTED_DATE, people: {} } } }))
    await expectDenied(save({ entry: { changed: ['people'], after: { people: attendancePeople(3) } } }))
  })
})

describe('the raid', () => {
  test('must exist', async () => {
    await expectDenied(save({ raidId: 'raid-missing', raidDate: STARTED_DATE, raidName: STARTED_NAME }))
    assert.equal(await stored(`attendance/${attendanceRecordId('raid-missing', RUN)}`), undefined)
  })

  test('must have started', async () => {
    await seedRaid(STARTED, startedRaidDoc({ startsAt: Timestamp.fromMillis(Date.now() + HOUR) }))
    await expectDenied(save())
  })

  test('must have a saved start time', async () => {
    await expectDenied(save({ raidId: 'raid-1' }), 'the seeded raid has no start time')
  })

  test('must not be cancelled, for a first record or a correction', async () => {
    await seedRaid(STARTED, startedRaidDoc({ rev: 1, status: 'cancelled', cancelReason: 'Invented reason' }))
    await expectDenied(save())
    await storeAttendance()
    await expectDenied(save({ people: corrected() }))
  })

  test('can be marked complete', async () => {
    await seedRaid(STARTED, startedRaidDoc({ rev: 1, status: 'complete' }))
    await expectAllowed(save())
  })

  test("the record carries the raid's date and name as they stand", async () => {
    await expectDenied(save({ raidDate: '2026-10-29' }))
    await expectDenied(save({ raidName: 'Another Raid' }))
    await expectAllowed(save())
  })

  test('a raid renamed after it was recorded: the correction carries the new name and lists it', async () => {
    await storeAttendance()
    await seedRaid(STARTED, startedRaidDoc({ name: 'Renamed Night' }))
    await expectDenied(save({ people: corrected(), raidName: STARTED_NAME }), 'the old name')
    await expectAllowed(save({ people: corrected() }))
    const entry = await entryOf(2)
    assert.deepEqual(entry?.changed, ['raidName', 'people'])
    assert.equal(entry?.item, STARTED_NAME, 'the name as it was before the change')
    assert.equal((await record())?.raidName, 'Renamed Night')
  })
})

describe('the record', () => {
  const refusedFirst: [string, SaveOptions][] = [
    ['a field the app does not write', { record: { phase: 2 } }],
    ['no people', { record: { people: undefined } }],
    ['people that is not a map', { record: { people: ['uid:uid-raider-0'] } }],
    ['no createdAt', { record: { createdAt: undefined } }],
    ['a createdBy that is someone else', { record: { createdBy: UID.guildLeader } }],
    ['a createdAt chosen by the browser', { record: { createdAt: new Date('2026-10-31T00:00:00Z') } }],
    ['an updatedBy that is someone else', { record: { updatedBy: UID.guildLeader } }],
    ['an updatedAt chosen by the browser', { record: { updatedAt: new Date('2026-10-31T00:00:00Z') } }],
  ]
  for (const [what, options] of refusedFirst) {
    test(`a first record with ${what} is refused`, async () => {
      await expectDenied(save(options))
      assert.equal(await record(), undefined)
    })
  }

  const refusedEdit: [string, DocumentData][] = [
    ['a field the app does not write', { phase: 2 }],
    ['createdBy changed', { createdBy: UID.guildLeader }],
    ['createdAt changed', { createdAt: Timestamp.fromMillis(Date.now() - 2 * HOUR) }],
    ['createdBy taken away', { createdBy: deleteField() }],
    ['an updatedBy that is someone else', { updatedBy: UID.guildLeader }],
    ['an updatedAt chosen by the browser', { updatedAt: new Date('2026-10-31T00:00:00Z') }],
    ['another size', { size: 20 }],
    ['another team', { teamKey: 'green', teamName: 'Invented Green Team' }],
    ['another scheduled raid', { raidId: 'raid-started-other' }],
    ['its team name changed', { teamName: 'Another Team' }],
  ]
  for (const [what, overrides] of refusedEdit) {
    test(`a correction with ${what} is refused`, async () => {
      await storeAttendance()
      await expectDenied(save({ people: corrected(), record: overrides }))
      assert.equal((await record())?.rev, 1)
    })
  }

  test('people can hold 150, not 151', async () => {
    await expectDenied(save({ people: attendancePeople(151) }))
    await expectAllowed(save({ people: attendancePeople(150) }))
    await expectAllowed(save({ people: corrected(attendancePeople(150)) }), 'a correction of the widest record')
  })
})

describe('a whole raid in one batch', () => {
  test('a 40-person record saves with its entry in one batch, and so does its correction', async () => {
    const people = attendancePeople(40)
    assert.deepEqual(attendancePeopleProblems(people), [], 'every row is one the app could write')
    await expectAllowed(save({ people }))
    assert.equal(Object.keys((await record())?.people ?? {}).length, 40)
    const next = { ...people }
    for (const key of Object.keys(next).slice(0, 10)) next[key] = { ...next[key], category: 'absent-last-minute', credit: 0, lateStep: undefined, ready: undefined }
    const cleaned = Object.fromEntries(Object.entries(next).map(([key, row]) => [key, Object.fromEntries(Object.entries(row).filter(([, value]) => value !== undefined))])) as AttendancePeople
    assert.deepEqual(attendancePeopleProblems(cleaned), [])
    await expectAllowed(save({ people: cleaned, reason: 'Ten left before the first boss' }))
    assert.equal((await record())?.rev, 2)
    assert.deepEqual((await entryOf(2))?.changed, ['people'])
  })
})

describe("each raid of a night", () => {
  const GREEN: AttendanceRun = { size: 20, teamKey: 'green', teamName: 'Invented Green Team' }
  const CUSTOM: AttendanceRun = { size: 20, teamKey: `custom-20-${'a1'.repeat(16)}`, teamName: 'Invented Third Team' }
  const NO_TEAM: AttendanceRun = { size: 10, teamKey: null, teamName: null }

  test('the 40, two 20s and a 10 with no team each have a record and a history of their own', async () => {
    for (const run of [RUN, GREEN, CUSTOM, NO_TEAM]) await expectAllowed(save({ run }), JSON.stringify(run))
    await expectAllowed(save({ run: GREEN, people: corrected() }, 'guildLeader'), 'a correction of one of them')
    const revisions = await Promise.all([RUN, GREEN, CUSTOM, NO_TEAM].map(async (run) => (await stored(`attendance/${attendanceRecordId(STARTED, run)}`))?.rev))
    assert.deepEqual(revisions, [1, 2, 1, 1])
    const db = dbFor('raidLeader')
    const records = await getDocs(query(guildCollection(db, 'attendance'), where('raidId', '==', STARTED)))
    assert.equal(records.size, 4, "the night's records, as the app asks for them")
    assert.ok(records.docs.every((entry) => readAttendanceRecord(entry.id, entry.data())), 'the app reads each of them')
    assert.equal((await getDocs(query(guildCollection(db, 'attendanceLog'), where('raidId', '==', STARTED)))).size, 5)
  })

  test('a size recorded as one raid takes no team of that size, and every other size still', async () => {
    const whole: AttendanceRun = { size: 20, teamKey: null, teamName: null }
    await expectAllowed(save({ run: whole }))
    await expectDenied(save({ run: GREEN }), 'a team of the same size')
    assert.equal(await stored(`attendance/${attendanceRecordId(STARTED, GREEN)}`), undefined)
    await expectAllowed(save({ run: RUN }), 'the 40')
    await expectAllowed(save({ run: whole, people: corrected() }), 'a correction of it')
  })

  const refused: [string, SaveOptions][] = [
    ['a size the game does not have', { run: { ...GREEN, size: 25 as 20 } }],
    ['a size that is text', { record: { size: '40' } }],
    ['a team with no name', { record: { teamName: null } }],
    ['a name with no team', { record: { teamKey: null } }],
    ['a name with no team, under the id of no team', { run: NO_TEAM, record: { teamName: 'Invented Team' } }],
    ['a team key with a dot', { run: { ...GREEN, teamKey: 'green.pink' } }],
    ['a team name of 101 characters', { run: { ...GREEN, teamName: 'x'.repeat(101) } }],
    ['another size than its id', { record: { size: 20 } }],
    ['another team than its id', { record: { teamKey: 'green' } }],
    ['another scheduled raid than its id', { record: { raidId: 'raid-1' } }],
    ['no size', { record: { size: undefined } }],
    ['no team fields at all', { record: { teamKey: undefined, teamName: undefined } }],
  ]
  for (const [what, options] of refused) {
    test(`a first record with ${what} is refused`, async () => {
      await expectDenied(save(options))
      assert.equal(await stored(`attendance/${attendanceRecordId(STARTED, options.run ?? RUN)}`), undefined)
    })
  }
})

describe("a whole night's record, from before each raid had its own", () => {
  const people = attendancePeople(3)

  test('is still read and corrected, with its history', async () => {
    await storeAttendance(STARTED, null)
    await expectAllowed(save({ run: null, people: corrected(people), reason: 'Came late' }, 'guildLeader'))
    const night = await stored(`attendance/${STARTED}`)
    assert.equal(night?.rev, 2)
    assert.equal(readAttendanceRecord(STARTED, night)?.run, null)
    const entry = await stored(`attendanceLog/attendance_${STARTED}_2`)
    assert.deepEqual(entry?.changed, ['people'])
    assert.equal(entry?.record, undefined)
  })

  test('cannot be made anymore', async () => {
    await expectDenied(save({ run: null }))
    await expectDenied(save({ run: null, record: { raidId: STARTED, size: 40, teamKey: null, teamName: null } }), 'with the fields of a raid')
    assert.equal(await stored(`attendance/${STARTED}`), undefined)
  })

  test('keeps the night to itself: none of its raids can be recorded beside it', async () => {
    await storeAttendance(STARTED, null)
    await expectDenied(save())
    assert.equal(await record(), undefined)
  })

  test('cannot be turned into the record of one raid', async () => {
    await storeAttendance(STARTED, null)
    await expectDenied(save({ run: null, people: corrected(people), record: { raidId: STARTED, size: 40, teamKey: null, teamName: null } }))
    await expectDenied(save({ run: null, people: corrected(people), entry: { record: STARTED } }), 'an entry that names a record')
    assert.equal((await stored(`attendance/${STARTED}`))?.rev, 1)
  })
})

describe('outside this guild', () => {
  test("a leader of another guild cannot read or write this guild's attendance", async () => {
    await storeAttendance()
    const db = dbFor('otherGuildLeader')
    await expectDenied(getDoc(guildDoc(db, `attendance/${RECORD}`)))
    await expectDenied(save({ people: corrected() }, 'otherGuildLeader'))
  })
})
