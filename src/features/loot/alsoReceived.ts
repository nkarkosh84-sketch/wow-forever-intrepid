import type { Who } from '../../shared/game/candidates.ts'
import { decisionLabel, nightOf } from './recentAwards.ts'

// Also received (LOOT-015): under a priority's list, the awards of its item that no line stands on (listingProgress's `outside`, oldest first), so a drop
// that went to someone off the list, or a second copy for someone listed once, does not leave the list looking as if the item never dropped:
// "Bram Tollet (Roll, Nov 28), Mirelle Dunmore (Council, Nov 30)". Pure, so Node tests it; PriorityList only shows it. Nothing here writes.

type Received = { recipient: string; recipientId?: string; awardedAt: string; decision?: unknown }

/** Who received it: the roster's current full name for a character by id ("First Surname"), else the name the award was recorded with. */
export function receivedBy(award: Received, who: Who): string {
  const player = award.recipientId !== undefined ? who.player(award.recipientId) : undefined
  return player ? [player.name, player.surname?.trim()].filter(Boolean).join(' ') : award.recipient
}

/** One award: "Bram Tollet (Roll, Nov 28)". The decision is left out when the award has none (one recorded from a list). */
export function receivedEntry(award: Received, who: Who, today = new Date()): string {
  const facts = [decisionLabel(award.decision), nightOf(award.awardedAt, today)].filter(Boolean).join(', ')
  return `${receivedBy(award, who)} (${facts})`
}

/** The awards, in the order given, as one line of text. */
export const receivedText = (awards: readonly Received[], who: Who, today = new Date()) => awards.map((award) => receivedEntry(award, who, today)).join(', ')
