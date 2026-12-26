import { FieldValue, Timestamp } from 'firebase-admin/firestore'
import { HttpsError } from 'firebase-functions/v2/https'

const maxUpcomingRaids = 400

export async function prepareTeamForUpcomingRaids(tx, guild, team, clock = Date.now) {
  const raids = await tx.get(guild.collection('raids').where('startsAt', '>', Timestamp.fromMillis(clock())).limit(maxUpcomingRaids + 1))
  if (raids.size > maxUpcomingRaids) {
    throw new HttpsError('failed-precondition', 'Too many future-dated raids to update atomically, including cancelled raids. Contact a Guild Leader for assistance.')
  }
  const upcoming = raids.docs.filter((raid) => raid.data().status !== 'cancelled')
  const plans = await Promise.all(upcoming.map((raid) => tx.get(raid.ref.collection('planning').doc('working'))))
  const updates = []
  for (let index = 0; index < upcoming.length; index++) {
    if (upcoming[index].data().startsAt.toMillis() <= clock()) {
      throw new HttpsError('failed-precondition', 'A raid started while the team was being added. Please try again.')
    }
    const snapshot = plans[index]
    if (!snapshot.exists) continue
    const plan = snapshot.data()
    if (plan.schemaVersion !== 1 || !Number.isSafeInteger(plan.revision) || plan.revision < 0 || plan.revision >= Number.MAX_SAFE_INTEGER
      || !Array.isArray(plan.lineups) || !Array.isArray(plan.invitations)
      || plan.lineups.some((lineup) => !lineup || typeof lineup !== 'object' || !Array.isArray(lineup.teams))) {
      throw new HttpsError('failed-precondition', 'An upcoming raid has an unreadable working roster. Resolve it before adding a team.')
    }
    const matching = plan.lineups.filter((lineup) => lineup && lineup.size === team.size)
    if (matching.length !== 1 || !Array.isArray(matching[0].teams) || matching[0].teams.length >= 10
      || matching[0].teams.some((entry) => !entry || typeof entry.key !== 'string' || entry.key === team.key)) {
      throw new HttpsError('failed-precondition', 'An upcoming raid has an invalid team lineup. Resolve it before adding a team.')
    }
    const lineups = plan.lineups.map((lineup) => lineup.size === team.size
      ? { ...lineup, teams: [...lineup.teams, { key: team.key, name: team.name, color: team.color, characterIds: [], overflowCharacterIds: [] }] }
      : lineup)
    updates.push({ ref: snapshot.ref, data: { ...plan, lineups, revision: plan.revision + 1, updatedAt: FieldValue.serverTimestamp() } })
  }
  if (upcoming.some((raid) => raid.data().startsAt.toMillis() <= clock())) {
    throw new HttpsError('failed-precondition', 'A raid started while the team was being added. Please try again.')
  }
  return updates
}
