// Builders for the attendance rules tests (RAID-005): a started raid, invented rows, and the batch saveRaidAttendance in src/guildApi.ts sends, a record
// and its history entry. The entry is built with the app's own attendanceChange (src/shared/raids/attendance.ts), so the honest case is exactly what the
// app writes; a test overrides one part to see what the rules do with it. If saveRaidAttendance changes how it builds the batch, change it here too.
// Every name and uid here is invented: this repository is public.
import { serverTimestamp, setDoc, Timestamp, writeBatch, type DocumentData, type Firestore } from 'firebase/firestore'
import { attendanceChange, attendanceRecordId, readAttendanceRecord, type AttendancePeople, type AttendanceRow, type AttendanceRun } from '../../../src/shared/raids/attendance.ts'
import { UID, displayNameOf, raidDoc, uidOf, type Persona } from './fixtures.ts'
import { asAdmin, guildDoc, stored } from './harness.ts'

/** A raid that started yesterday, as the rules require for a record. */
export const STARTED = 'raid-started'
export const STARTED_NAME = 'Invented Raid Night'
export const STARTED_DATE = '2026-10-30'
/** Which of that night's raids the tests record, unless they say another: the 40. And the id of its record. */
export const RUN: AttendanceRun = { size: 40, teamKey: 'brown', teamName: 'Invented Brown Team' }
export const RECORD = attendanceRecordId(STARTED, RUN)
const HOUR = 3_600_000

export const startedRaidDoc = (overrides: DocumentData = {}): DocumentData =>
  raidDoc(UID.raidLeader, { date: STARTED_DATE, time: '21:00', name: STARTED_NAME, size: 40, startsAt: Timestamp.fromMillis(Date.now() - 24 * HOUR), ...overrides })

export const seedRaid = (id: string, data: DocumentData) => asAdmin((db) => setDoc(guildDoc(db, `raids/${id}`), data))

const CATEGORY_ROWS: Pick<AttendanceRow, 'category' | 'credit' | 'lateStep' | 'ready'>[] = [
  { category: 'in', credit: 1 },
  { category: 'late', lateStep: 'under-15', credit: 0.75 },
  { category: 'bench-guild', ready: true, credit: 1 },
  { category: 'bench-self', ready: false, credit: 0 },
  { category: 'absent-scheduled', credit: 0 },
  { category: 'absent-last-minute', credit: 0 },
  { category: 'not-counted', credit: 0 },
]
const ROLES = ['Tank', 'Healer', 'Melee', 'Ranged'] as const

/** One invented person's row; n picks the category (the first is In). */
export function attendanceRow(n: number, overrides: Partial<AttendanceRow> = {}): AttendanceRow {
  const fields = CATEGORY_ROWS[n % CATEGORY_ROWS.length]
  return {
    name: `Invented Raider ${n}`,
    ...fields,
    characterId: `char-${n}`,
    characterName: `Inventa ${n}`,
    className: 'Warrior',
    specialization: 'Protection',
    role: ROLES[n % ROLES.length],
    ...overrides,
  } as AttendanceRow
}

/** `count` people, every category in turn, keyed as the app keys them (an account, or a character for an unlinked one). */
export function attendancePeople(count: number, start = 0): AttendancePeople {
  return Object.fromEntries(Array.from({ length: count }, (_, i) => {
    const n = start + i
    return [n % 3 === 2 ? `char:char-${n}` : `uid:uid-raider-${n}`, attendanceRow(n)]
  }))
}

export type SaveOptions = {
  raidId?: string
  /** Which raid of the night; null for a whole night's record (the rules take a correction of one, and no new one). */
  run?: AttendanceRun | null
  people?: AttendancePeople
  raidDate?: string
  raidName?: string
  /** Overrides for the record write (undefined drops a field). */
  record?: DocumentData
  /** Overrides for the entry (undefined drops a field). */
  entry?: DocumentData
  entryId?: string
  reason?: string
  skipRecord?: boolean
  skipEntry?: boolean
}

const clean = (data: DocumentData): DocumentData => Object.fromEntries(Object.entries(data).filter(([, value]) => value !== undefined))

/**
 * One save as saveRaidAttendance sends it, by `who`: the record (a set of a new one, an update of a stored one) and its entry. The raid's date and name
 * default to what is stored on the raid now. Honest unless a test overrides a part or leaves one out.
 */
export async function saveAttendance(db: Firestore, who: Persona, { raidId = STARTED, run = RUN, people = attendancePeople(3), raidDate, raidName, record = {}, entry = {}, entryId, reason, skipRecord = false, skipEntry = false }: SaveOptions = {}) {
  const raid = await stored(`raids/${raidId}`)
  const id = attendanceRecordId(raidId, run)
  const existing = await stored(`attendance/${id}`)
  const current = existing ? readAttendanceRecord(id, existing) : null
  if (existing && !current) throw new Error(`The stored record ${id} cannot be read.`)
  const next = { raidDate: raidDate ?? raid?.date ?? STARTED_DATE, raidName: raidName ?? raid?.name ?? STARTED_NAME, people }
  const change = attendanceChange(current, next) ?? { rev: (current?.rev ?? 0) + 1, action: current ? 'edit' : 'create', item: next.raidName, changed: [], before: {}, after: {} }
  const uid = uidOf(who)
  const batch = writeBatch(db)
  if (!skipRecord) {
    const ref = guildDoc(db, `attendance/${id}`)
    if (current) batch.update(ref, clean({ ...next, rev: change.rev, updatedBy: uid, updatedAt: serverTimestamp(), ...record }))
    else batch.set(ref, clean({ ...next, ...(run ? { raidId, ...run } : {}), rev: 1, createdBy: uid, createdAt: serverTimestamp(), updatedBy: uid, updatedAt: serverTimestamp(), ...record }))
  }
  if (!skipEntry) {
    batch.set(guildDoc(db, `attendanceLog/${entryId ?? `attendance_${id}_${change.rev}`}`), clean({
      at: serverTimestamp(), by: uid, byName: displayNameOf(uid), raidId, ...(run ? { record: id } : {}), ...change, ...(reason ? { reason } : {}), ...entry,
    }))
  }
  return batch.commit()
}

/** A record and its first entry as if a Raid Leader had saved them earlier, written with the rules off. */
export async function storeAttendance(raidId = STARTED, run: AttendanceRun | null = RUN, people: AttendancePeople = attendancePeople(3), rev = 1) {
  const id = attendanceRecordId(raidId, run)
  await asAdmin(async (db) => {
    const at = Timestamp.fromMillis(Date.now() - HOUR)
    await setDoc(guildDoc(db, `attendance/${id}`), {
      ...(run ? { raidId, ...run } : {}), raidDate: STARTED_DATE, raidName: STARTED_NAME, people, rev, createdBy: UID.raidLeader, createdAt: at, updatedBy: UID.raidLeader, updatedAt: at,
    })
    await setDoc(guildDoc(db, `attendanceLog/attendance_${id}_${rev}`), {
      at, by: UID.raidLeader, byName: displayNameOf(UID.raidLeader), raidId, ...(run ? { record: id } : {}), rev, action: rev === 1 ? 'create' : 'edit', item: STARTED_NAME,
      changed: ['raidDate', 'raidName', 'people'], before: {}, after: { raidDate: STARTED_DATE, raidName: STARTED_NAME, people },
    })
  })
}
