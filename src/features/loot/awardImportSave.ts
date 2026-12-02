import type { AwardChanges, AwardRecord, NewImportedAward } from '../../guildApi.ts'
import { appChangeText, type ImportCategory, type ImportPlan, type PreviewRow } from './awardImport.ts'

// Saving an import (LOOT-005, docs/design/award-import.md section 7): the confirmed plan written one row at a time, and what happened to every row.
// Each new award is its own batch (guildApi importAward) and each answered conflict its own audited edit (correctAward), so a row the rules refuse
// never stops the others, and a retry is safe because the ids are fixed. The writers are handed in, so Node tests this without Firebase.

export type ResultKind = 'saved' | 'changed' | 'kept' | 'already' | 'refused' | 'skipped'
export type RowResult = { rowNo: number; kind: ResultKind; text: string }

export type ImportWriters = {
  importAward: (award: NewImportedAward) => Promise<void>
  correctAward: (award: AwardRecord, changes: AwardChanges, reason: string) => Promise<void>
}

export const RESULT_LABELS: Record<ResultKind, string> = { saved: 'Saved', changed: 'Changed', kept: "Kept the app's", already: 'Already imported', refused: 'Refused', skipped: 'Not saved' }

/** guildApi's AwardAlreadyImportedError, told by its name so this file does not load Firebase. */
export const isAlreadyImported = (error: unknown) => error instanceof Error && error.name === 'AwardAlreadyImportedError'

/** Why a write failed, in plain words. */
export function refusalText(error: unknown): string {
  const code = (error as { code?: unknown } | null)?.code
  if (code === 'permission-denied') return "The app's rules refused it."
  if (code === 'unavailable') return 'The app could not be reached. Try again.'
  return error instanceof Error && error.message ? error.message : 'It could not be saved.'
}

/** Why a row the plan does not write was left out. */
function skippedText(row: PreviewRow | undefined): { kind: ResultKind; text: string } {
  if (!row) return { kind: 'skipped', text: '' }
  if (row.category === 'duplicate') return { kind: 'already', text: ['already imported', appChangeText(row)].filter(Boolean).join('; ') }
  const why: Partial<Record<ImportCategory, string>> = { error: row.problems.join(' '), skipped: row.reason, unmatched: 'no character picked', conflict: 'not answered' }
  return { kind: 'skipped', text: why[row.category] ?? 'not ticked' }
}

/**
 * Writes the plan, one row at a time in row order, and says what happened to every row of the preview. `onProgress` gets the number of writes done
 * and the number to do, after each one.
 */
export async function saveImport(plan: ImportPlan, preview: readonly PreviewRow[], writers: ImportWriters, onProgress?: (done: number, total: number) => void): Promise<RowResult[]> {
  const byRow = new Map(preview.map((row) => [row.rowNo, row]))
  const writes = [
    ...plan.imports.map((write) => ({ rowNo: write.rowNo, run: () => writers.importAward(write.award), done: 'saved' as const })),
    ...plan.edits.map((write) => ({ rowNo: write.rowNo, run: () => writers.correctAward(write.award, write.changes, write.reason), done: 'changed' as const })),
  ].sort((a, b) => a.rowNo - b.rowNo)
  const results: RowResult[] = []
  let done = 0
  for (const write of writes) {
    try {
      await write.run()
      results.push({ rowNo: write.rowNo, kind: write.done, text: '' })
    } catch (error) {
      results.push(isAlreadyImported(error) ? { rowNo: write.rowNo, kind: 'already', text: 'already imported; saved meanwhile' } : { rowNo: write.rowNo, kind: 'refused', text: refusalText(error) })
    }
    done += 1
    onProgress?.(done, writes.length)
  }
  for (const rowNo of plan.kept) results.push({ rowNo, kind: 'kept', text: 'nothing written' })
  for (const rowNo of plan.notSaved) results.push({ rowNo, ...skippedText(byRow.get(rowNo)) })
  return results.sort((a, b) => a.rowNo - b.rowNo)
}

/** How many rows ended each way, in the result's order, leaving out kinds with none: "Saved 3 · Changed 1 · Not saved 2". */
export function resultCounts(results: readonly RowResult[]): { kind: ResultKind; count: number }[] {
  const order: ResultKind[] = ['saved', 'changed', 'kept', 'already', 'refused', 'skipped']
  return order.map((kind) => ({ kind, count: results.filter((result) => result.kind === kind).length })).filter((entry) => entry.count > 0)
}
