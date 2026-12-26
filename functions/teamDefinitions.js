import { randomBytes } from 'node:crypto'
import { FieldValue } from 'firebase-admin/firestore'
import { HttpsError } from 'firebase-functions/v2/https'
import { input, membership } from './access.js'
import { prepareTeamForUpcomingRaids } from './teamPlanning.js'

export const MAX_TEAMS_PER_SIZE = 10
export const TEAM_NAME_MAX = 40

export const standingDefinitions = [
  { size: 10, collection: 'teamAssignments', teams: ['blue', 'yellow', 'red', 'white'] },
  { size: 20, collection: 'teamAssignments20', teams: ['green', 'pink'] },
  { size: 40, collection: 'teamAssignments40', teams: ['brown'] },
]

// Extra keys encode the size and use a server-generated random suffix; names and colors may change without changing an assignment's identity.
const customKey = /^custom-(10|20|40)-[0-9a-f]{32}$/
const color = /^#[0-9a-fA-F]{6}$/

export function validTeamKey(size, key) {
  const definition = standingDefinitions.find((entry) => entry.size === size)
  const match = typeof key === 'string' ? customKey.exec(key) : null
  return !!definition && (definition.teams.includes(key) || !!match && Number(match[1]) === size)
}

export function readExtraTeams(value) {
  if (value === undefined) return []
  if (!Array.isArray(value)) throw new Error('Extra raid teams must be an array.')
  const counts = new Map(standingDefinitions.map(({ size, teams }) => [size, teams.length]))
  const keys = new Set()
  const result = []
  for (const team of value) {
    if (!team || typeof team !== 'object' || Array.isArray(team)
      || Object.keys(team).length !== 4
      || !Object.hasOwn(team, 'key') || !Object.hasOwn(team, 'size') || !Object.hasOwn(team, 'name') || !Object.hasOwn(team, 'color')) {
      throw new Error('Extra raid team definition has invalid fields.')
    }
    const match = typeof team.key === 'string' ? customKey.exec(team.key) : null
    if (!match || Number(match[1]) !== team.size || keys.has(team.key)) throw new Error('Extra raid team has an invalid or duplicate key.')
    if (typeof team.name !== 'string' || !team.name.trim() || team.name !== team.name.trim() || team.name.length > TEAM_NAME_MAX) {
      throw new Error('Extra raid team name must be trimmed and between 1 and 40 characters.')
    }
    if (typeof team.color !== 'string' || !color.test(team.color)) throw new Error('Extra raid team color must be a six-digit hex color.')
    const count = counts.get(team.size)
    if (count === undefined || count >= MAX_TEAMS_PER_SIZE) throw new Error('Extra raid teams exceed the limit for their size.')
    counts.set(team.size, count + 1)
    keys.add(team.key)
    result.push({ key: team.key, size: team.size, name: team.name, color: team.color })
  }
  return result
}

export function extraTeamsFromDocument(document) {
  if (!document) return []
  if (!Object.hasOwn(document, 'teams')) throw new Error('Saved raid teams have no team list.')
  return readExtraTeams(document.teams)
}

export async function createExtraTeam(db, request) {
  const data = input(request, ['guildId', 'size', 'name', 'color'])
  const name = typeof data.name === 'string' ? data.name.trim() : data.name
  const team = { key: `custom-${data.size}-${randomBytes(16).toString('hex')}`, size: data.size, name, color: data.color }
  try {
    readExtraTeams([team])
  } catch (error) {
    throw new HttpsError('invalid-argument', error instanceof Error ? error.message : 'Invalid team definition.')
  }
  const guild = db.collection('guilds').doc(data.guildId)
  const ref = guild.collection('settings').doc('extraTeams')
  await db.runTransaction(async (tx) => {
    const member = await membership(tx, guild, data.uid)
    if (member.role !== 'Guild Leader') throw new HttpsError('permission-denied', 'Only Guild Leaders can add raid teams.')
    const document = (await tx.get(ref)).data()
    let existing
    try {
      existing = extraTeamsFromDocument(document)
    } catch (error) {
      throw new HttpsError('failed-precondition', `Saved raid teams are invalid: ${error.message}`)
    }
    let next
    try {
      next = readExtraTeams([...existing, team])
    } catch (error) {
      throw new HttpsError('failed-precondition', error.message)
    }
    const updates = await prepareTeamForUpcomingRaids(tx, guild, team)
    for (const update of updates) tx.set(update.ref, update.data)
    tx.set(ref, { teams: next, updatedBy: data.uid, updatedAt: FieldValue.serverTimestamp() })
  })
  return { team }
}

export async function editExtraTeam(db, request) {
  const data = input(request, ['guildId', 'key', 'name', 'color'])
  const guild = db.collection('guilds').doc(data.guildId)
  const ref = guild.collection('settings').doc('extraTeams')
  await db.runTransaction(async (tx) => {
    const member = await membership(tx, guild, data.uid)
    if (member.role !== 'Guild Leader') throw new HttpsError('permission-denied', 'Only Guild Leaders can edit raid teams.')
    let teams
    try { teams = extraTeamsFromDocument((await tx.get(ref)).data()) } catch (error) {
      throw new HttpsError('failed-precondition', `Saved raid teams are invalid: ${error.message}`)
    }
    const original = teams.find((team) => team.key === data.key)
    if (!original) throw new HttpsError('not-found', 'That raid team no longer exists.')
    const edited = { ...original, name: typeof data.name === 'string' ? data.name.trim() : data.name, color: data.color }
    let next
    try { next = readExtraTeams(teams.map((team) => team.key === data.key ? edited : team)) } catch (error) {
      throw new HttpsError('invalid-argument', error.message)
    }
    tx.set(ref, { teams: next, updatedBy: data.uid, updatedAt: FieldValue.serverTimestamp() })
  })
  return { saved: true }
}
