import { Timestamp } from 'firebase-admin/firestore'

const checks = ['level60', 'raidRequirements', 'gear', 'enchants', 'professions', 'talentsAndAbilities', 'rotation', 'consumables', 'raidKnowledge']

export function isTeamEligible(record) {
  const checklist = record?.checklist
  return record?.schemaVersion === 1 && typeof record.updatedBy === 'string' && !!record.updatedBy
    && record.updatedAt instanceof Timestamp && typeof record.ready === 'boolean'
    && checklist !== null && typeof checklist === 'object' && !Array.isArray(checklist)
    && Object.keys(checklist).length === checks.length && checks.every((key) => typeof checklist[key] === 'boolean')
    && record.ready === checks.every((key) => checklist[key]) && checklist.level60 === true
}

export function isRaidReady(record) {
  const checklist = record?.checklist
  return record?.schemaVersion === 1 && record.ready === true
    && checklist !== null && typeof checklist === 'object' && !Array.isArray(checklist)
    && Object.keys(checklist).length === checks.length && checks.every((key) => checklist[key] === true)
}
