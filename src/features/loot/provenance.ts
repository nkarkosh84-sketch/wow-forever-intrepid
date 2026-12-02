// Where an imported award came from (LOOT-005, docs/design/award-import.md section 4), in one line for the Log and the award displays:
// "Imported from the spreadsheet by Mirelle · decided 2026-12-09 · recorded by Jorren Ashvale". createdBy and createdAt keep saying who saved it and
// when; this line says the decision was the raid night's, not the upload's. Pure, so Node tests it.

type Source = { sourceKind?: unknown; awardedAt?: unknown; recordedBy?: unknown }

/** The words for where an award came from, or undefined for an award recorded in the app. */
export function sourceWords(kind: unknown): string | undefined {
  if (kind === 'sheet') return 'the spreadsheet'
  if (kind === 'addon') return 'the addon'
  return undefined
}

const filled = (value: unknown) => (typeof value === 'string' && value.trim() !== '' ? value.trim() : undefined)

/**
 * The provenance line of an imported award, or undefined when it was not imported. `uploader` is who saved it; it is left out when the app cannot
 * tell (an award display that has only the saver's uid and no name for it).
 */
export function provenanceLine(award: Source, uploader?: string): string | undefined {
  const from = sourceWords(award.sourceKind)
  if (!from) return undefined
  const by = filled(uploader)
  const decided = filled(award.awardedAt)
  const recordedBy = filled(award.recordedBy)
  return [`Imported from ${from}${by ? ` by ${by}` : ''}`, ...(decided ? [`decided ${decided}`] : []), ...(recordedBy ? [`recorded by ${recordedBy}`] : [])].join(' · ')
}

/**
 * Who saved an award, by name, when the viewer can tell: the viewer themself, or a member a Guild Leader's member list names. Other roles have no
 * member list, so the name is left out rather than guessed.
 */
export function saverName(createdBy: unknown, viewer: { uid: string; displayName: string }, members: readonly { id: string; displayName?: string }[]): string | undefined {
  if (typeof createdBy !== 'string' || createdBy === '') return undefined
  if (createdBy === viewer.uid) return filled(viewer.displayName)
  return filled(members.find((member) => member.id === createdBy)?.displayName)
}
