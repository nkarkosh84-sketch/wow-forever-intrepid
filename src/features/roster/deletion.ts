import { Timestamp } from 'firebase/firestore'
import type { PlayerRecord } from '../../shared/game/players'

export const rosterDeletionEnabled = true

export type DeletionConfirmation = {
  characterId: string
  expectedName: string
  expectedSurname: string
  expectedClassName: string
  expectedSpecialization: string
  expectedRole: string
  expectedMainId: string | null
  expectedLinkedUid: string | null
  expectedAltIds: string[]
}

export function deletionConfirmation(player: PlayerRecord, roster: readonly PlayerRecord[]): DeletionConfirmation {
  return {
    characterId: player.id,
    expectedName: player.name,
    expectedSurname: player.surname ?? '',
    expectedClassName: player.className,
    expectedSpecialization: player.specialization,
    expectedRole: player.role,
    expectedMainId: player.mainId ?? null,
    expectedLinkedUid: player.linkedUid ?? null,
    expectedAltIds: roster.filter((entry) => entry.mainId === player.id).map((entry) => entry.id).sort(),
  }
}

export function confirmationMatches(expected: DeletionConfirmation, roster: readonly PlayerRecord[]): boolean {
  const player = roster.find((entry) => entry.id === expected.characterId)
  if (!player) return false
  const actual = deletionConfirmation(player, roster)
  return actual.expectedName === expected.expectedName && actual.expectedSurname === expected.expectedSurname
    && actual.expectedClassName === expected.expectedClassName && actual.expectedSpecialization === expected.expectedSpecialization
    && actual.expectedRole === expected.expectedRole && actual.expectedMainId === expected.expectedMainId
    && actual.expectedLinkedUid === expected.expectedLinkedUid
    && actual.expectedAltIds.length === expected.expectedAltIds.length
    && actual.expectedAltIds.every((id, index) => id === expected.expectedAltIds[index])
}

export type RosterDeletionEntry = {
  id: string
  characterId: string
  name: string
  surname: string
  className: string
  specialization: string
  role: string
  mainId: string | null
  linkedUid: string | null
  detachedAltIds: string[]
  deletedBy: string
  deletedAt: Date
}

export function readRosterDeletionEntry(id: string, value: Record<string, unknown>): RosterDeletionEntry | null {
  const { characterId, name, surname, className, specialization, role, mainId, linkedUid, detachedAltIds, deletedBy, deletedAt } = value
  if (!id || typeof characterId !== 'string' || !characterId || typeof name !== 'string' || !name
    || typeof surname !== 'string' || typeof className !== 'string' || !className
    || typeof specialization !== 'string' || !specialization || typeof role !== 'string' || !role
    || (mainId !== null && (typeof mainId !== 'string' || !mainId))
    || (linkedUid !== null && (typeof linkedUid !== 'string' || !linkedUid))
    || !Array.isArray(detachedAltIds) || !detachedAltIds.every((alt) => typeof alt === 'string' && alt)
    || new Set(detachedAltIds).size !== detachedAltIds.length
    || typeof deletedBy !== 'string' || !deletedBy || !(deletedAt instanceof Timestamp)) return null
  return { id, characterId, name, surname, className, specialization, role, mainId, linkedUid, detachedAltIds, deletedBy, deletedAt: deletedAt.toDate() }
}
