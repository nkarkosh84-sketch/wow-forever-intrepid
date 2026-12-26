import { useEffect, useMemo, useRef, useState, type ChangeEvent } from 'react'
import { ArrowLeft, Check, FileUp, Upload } from 'lucide-react'
import { correctAward, getAuditEntries, importAward, removeAward } from '../../guildApi'
import { encounterLabel } from '../../shared/game/encounter'
import { easternDateOf, phaseName } from '../../shared/game/phases'
import type { TabContext } from '../../shared/tabs/types'
import { Modal } from '../../shared/ui/Modal'
import { answerAllConflicts, appChangeText, CHANGED_IN_ADDON, CONFLICT_LABELS, copyControl, copyNoOf, fullNameOf, identifyAddonRows, identifyRows, lastChangeIds, lastChangesOf, newCopyChoice, planImport, previewImport, recordedByShown, saveLabel, SUGGEST_IMPORT, type ConflictAnswer, type ConflictField, type IdentifiedRow, type ImportCategory, type ImportChoices, type ImportContext, type ImportPlan, type ImportUnit, type LastChange, type PreviewRow, type RowChoice } from './awardImport'
import { RESULT_LABELS, resultCounts, saveImport, type RowResult } from './awardImportSave'
import { pasteKind, readAwardsPaste } from './awardsString'
import { DECISIONS, encounterOf } from './manualAward'
import { decodeSheetFile, readSheet, SHEET_COLUMNS } from './sheetReader'
import '../../shared/ui/spacing.css'
import './AwardImport.css'

const CATEGORY_LABELS: Record<ImportCategory, string> = { new: 'New', duplicate: 'Duplicate', 'possible-duplicate': 'Possible duplicate', unmatched: 'Unmatched', skipped: 'Skipped', error: 'Error', conflict: 'Conflict', stale: 'Stale' }
// The counts above the list: "3 new, 1 conflict, 2 possible duplicates".
const CATEGORY_COUNTS: Record<ImportCategory, [string, string]> = { new: ['new', 'new'], duplicate: ['duplicate', 'duplicates'], 'possible-duplicate': ['possible duplicate', 'possible duplicates'], unmatched: ['unmatched', 'unmatched'], skipped: ['skipped', 'skipped'], error: ['error', 'errors'], conflict: ['conflict', 'conflicts'], stale: ['stale', 'stale'] }
const CATEGORY_ORDER: ImportCategory[] = ['new', 'conflict', 'possible-duplicate', 'unmatched', 'duplicate', 'stale', 'skipped', 'error']
// A file this large is not one night's sheet; reading it would only freeze the page.
const FILE_MAX = 1_000_000

const decisionLabel = (value: string) => DECISIONS.find((option) => option.value === value)?.label ?? value
const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`
const shown = (value: string) => (value === '' ? '(empty)' : value)
const ordinal = (n: number) => (n === 2 ? 'second copy' : n === 3 ? 'third copy' : `copy ${n}`)

type Stage = 'input' | 'preview' | 'confirm' | 'saving' | 'done'

const uploadDay = () => easternDateOf(Date.now())

// Import awards (LOOT-005, docs/design/award-import.md): a night's awards from the guild's loot spreadsheet, pasted or picked as a .csv file, or
// the addon's awards string, pasted into the same box (told apart by the string's envelope prefix, awardsString.ts). The browser reads the text
// itself; nothing is uploaded and the text is never stored. A string that doesn't read shows the spec's message and imports nothing. The preview shows
// every row with its category (sections 6 and 7) and nothing is written before the leader confirms the counts. Then each row is saved on its own: a
// new award with its Log entry in one batch (importAward), or an answered conflict as the audited edit Fix receipt writes (correctAward, or
// removeAward for a removal in the addon). The rules decide; a refused row never stops the others. The button that opens this is for Guild and Raid
// Leaders, and never shows in the VIEW AS preview.
export function AwardImportModal({ close, live }: { close: () => void; live: TabContext }) {
  const { busy, setBusy, setMutationError, setNotice } = live.feedback
  const { roster, awards, settings, raids } = live.data
  // The upload day, Eastern, as raids are dated: a raid date after it is refused. Read once, when the dialog opens.
  const [today] = useState(uploadDay)
  const [stage, setStage] = useState<Stage>('input')
  const [text, setText] = useState('')
  const [source, setSource] = useState('the paste')
  // A spreadsheet's rows, or an addon string's awards: what the preview counts and calls each line.
  const [unit, setUnit] = useState<ImportUnit>('row')
  const [problems, setProblems] = useState<string[]>([])
  const [reading, setReading] = useState(false)
  const [rows, setRows] = useState<IdentifiedRow[]>([])
  const [choices, setChoices] = useState<ImportChoices>({})
  const [frozen, setFrozen] = useState<{ plan: ImportPlan; preview: PreviewRow[] } | null>(null)
  const [progress, setProgress] = useState({ done: 0, total: 0 })
  const [results, setResults] = useState<RowResult[]>([])
  const [lastChanges, setLastChanges] = useState<ReadonlyMap<string, LastChange>>(() => new Map())
  const fileInput = useRef<HTMLInputElement>(null)

  // The latest Log entry of each award a row meets that was changed after it was made, read once per set of entries (the ids name the revision), so
  // a Duplicate or Conflict row can say "changed in the app on 2026-12-10 by …". Until it is read, or if the read fails, the row says only that it
  // was changed. Nothing is read in the VIEW AS preview, where this dialog does not open anyway.
  const wanted = useMemo(() => lastChangeIds(rows, awards).join(' '), [rows, awards])
  const previewing = live.identity.isPreviewing
  useEffect(() => {
    if (!wanted || previewing) return
    let current = true
    getAuditEntries(wanted.split(' ')).then((entries) => { if (current) setLastChanges(lastChangesOf(entries, (at) => easternDateOf(at.getTime()))) }, () => undefined)
    return () => { current = false }
  }, [wanted, previewing])

  const context = useMemo((): ImportContext => ({ roster, awards, settings, today, lastChanges, raids }), [roster, awards, settings, today, lastChanges, raids])
  const preview = useMemo(() => previewImport(rows, context, choices), [rows, context, choices])
  const plan = useMemo(() => planImport(rows, context, choices), [rows, context, choices])
  const people = useMemo(() => [...roster].sort((a, b) => fullNameOf(a).localeCompare(fullNameOf(b)) || a.className.localeCompare(b.className)), [roster])
  const conflicts = preview.filter((row) => row.category === 'conflict').length
  const tally = CATEGORY_ORDER.map((category) => ({ category, count: preview.filter((row) => row.category === category).length })).filter((entry) => entry.count > 0)
  const writes = plan.counts.writes

  // An addon string: every award of every string in the paste. A paste that doesn't read shows the spec's message and nothing else.
  function readString(input: string) {
    let paste: ReturnType<typeof readAwardsPaste>
    try {
      paste = readAwardsPaste(input)
    } catch {
      setProblems(['This browser could not read the string. Try another browser.'])
      return
    }
    if (!paste.ok) { setProblems([paste.message]); return }
    if (paste.awards.length === 0) { setProblems([paste.strings === 1 ? 'This string has no awards.' : 'These strings have no awards.']); return }
    setRows(identifyAddonRows(paste.awards))
    setChoices({})
    setProblems([])
    setSource(paste.strings === 1 ? 'the addon string' : `${paste.strings} addon strings`)
    setUnit('award')
    setStage('preview')
  }

  async function read(input: string, label: string) {
    if (pasteKind(input) === 'string') { readString(input); return }
    const sheet = readSheet(input)
    if (sheet.problems.length) { setProblems(sheet.problems); return }
    setReading(true)
    try {
      setRows(await identifyRows(sheet.rows))
      setChoices({})
      setProblems([])
      setSource(label)
      setUnit('row')
      setStage('preview')
    } catch {
      setProblems(['This browser could not read the rows. Try another browser.'])
    } finally {
      setReading(false)
    }
  }

  async function pickFile(event: ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0]
    event.target.value = ''
    if (!file) return
    if (file.size > FILE_MAX) { setProblems(['The file is too large. Pick a .csv file of one night or a few.']); return }
    const decoded = decodeSheetFile(await file.arrayBuffer())
    if ('problem' in decoded) { setProblems([decoded.problem]); return }
    setText(decoded.text)
    await read(decoded.text, file.name)
  }

  const choose = (rowNo: number, change: Partial<RowChoice>) => setChoices((current) => ({ ...current, [rowNo]: { ...current[rowNo], ...change } }))
  const conflictMode = (rowNo: number) => { const answer = choices[rowNo]?.conflict; return answer === undefined ? undefined : typeof answer === 'string' ? answer : 'field' }
  const answerField = (rowNo: number, field: ConflictField, answer: ConflictAnswer) => {
    const current = choices[rowNo]?.conflict
    choose(rowNo, { conflict: { ...(typeof current === 'object' ? current : {}), [field]: answer } })
  }

  function confirm() {
    if (writes === 0) return
    setFrozen({ plan, preview })
    setStage('confirm')
  }

  async function save() {
    // The VIEW AS preview never writes, and only leaders can: the button that opens this is hidden otherwise, and the rules refuse anyone else.
    if (!frozen || busy || live.identity.isPreviewing || !live.identity.canEditRaidData) return
    const who = { uid: live.identity.uid, displayName: live.identity.displayName }
    setBusy(true)
    setStage('saving')
    setProgress({ done: 0, total: frozen.plan.counts.writes })
    try {
      const done = await saveImport(frozen.plan, frozen.preview, {
        importAward: (award) => importAward(award, who),
        correctAward: (award, changes, reason) => correctAward(award, changes, who, reason),
        removeAward: (award, changes, reason) => removeAward(award, reason, who, changes),
      }, (count, total) => setProgress({ done: count, total }))
      setResults(done)
      setMutationError('')
      setNotice(`Import finished: ${resultCounts(done).map((entry) => `${RESULT_LABELS[entry.kind].toLowerCase()} ${entry.count}`).join(', ')}.`)
    } catch (error) {
      setMutationError(error instanceof Error ? error.message : 'The import stopped.')
    } finally {
      setBusy(false)
      setStage('done')
    }
  }

  function startOver() {
    setStage('input')
    setRows([])
    setChoices({})
    setFrozen(null)
    setResults([])
    setProblems([])
  }

  // The typed name beside the roster character it resolved to.
  function character(row: PreviewRow) {
    const typed = row.cells.character
    const resolved = row.character
    if (!resolved) return <span className="import-who">{typed ? `“${typed}”` : '(no character)'}</span>
    if (resolved.how === 'roster') return <span className="import-who">{resolved.fullName}</span>
    return <span className="import-who"><span className="import-typed">{`“${typed}”`}</span> {'→'} {resolved.fullName}{resolved.how === 'remembered' ? ' (picked before)' : ''}</span>
  }

  function facts(row: PreviewRow) {
    const award = row.award
    const place = encounterLabel(award ? award.encounter : encounterOf(row.cells.dungeon, row.cells.boss))
    const recordedBy = recordedByShown(row)
    return [
      award?.awardedAt ?? row.cells.raidDate,
      award ? decisionLabel(award.decision) : row.cells.decidedBy,
      award ? phaseName(settings, award.phaseNo) : '',
      place,
      row.cells.note ? `Note: ${row.cells.note}` : '',
      recordedBy ? `Recorded by ${recordedBy}` : '',
      row.addon?.priority ? `Priority in the addon: ${row.addon.priority}` : '',
      row.addon?.removed ? 'Removed in the addon' : '',
    ].filter(Boolean).join(' · ')
  }

  function reason(row: PreviewRow): string {
    if (row.category === 'error') return row.problems.join(' ')
    if (row.category === 'new' && !row.addon && !row.reason && copyNoOf(row.sourceId) > 1) return ordinal(copyNoOf(row.sourceId))
    const changed = row.category === 'duplicate' || row.category === 'conflict' ? appChangeText(row) : ''
    return [row.reason, changed, row.category === 'conflict' && row.changedInAddon ? CHANGED_IN_ADDON : ''].filter(Boolean).join('; ')
  }

  // A spreadsheet row by its place in the sheet, an addon award by its place in the paste.
  const rowLabel = (row: { rowNo: number }) => `${unit === 'award' ? 'Award' : 'Row'} ${row.rowNo}`

  function actions(row: PreviewRow) {
    const pickable = row.unmatched !== undefined && row.character?.how !== 'remembered' && !row.newCopy
    const copy = copyControl(row)
    return <>
      {pickable && <label className="import-pick">Character<select value={choices[row.rowNo]?.pick ?? ''} disabled={busy} onChange={(event) => choose(row.rowNo, { pick: event.target.value || undefined })}>
        <option value="">Pick a character</option>
        {people.map((player) => <option key={player.id} value={player.id}>{fullNameOf(player)} ({player.className})</option>)}
      </select></label>}
      {copy === 'look-alike' && <div className="segmented-control import-choice" role="group" aria-label={rowLabel(row)}>
        <button type="button" className={!row.ticked ? 'segment selected' : 'segment'} aria-pressed={!row.ticked} disabled={busy} onClick={() => choose(row.rowNo, { tick: false, anotherCopy: false })}>Skip</button>
        <button type="button" className={row.ticked ? 'segment selected' : 'segment'} aria-pressed={row.ticked} disabled={busy} onClick={() => choose(row.rowNo, { tick: true, anotherCopy: true })}>It&apos;s another copy</button>
      </div>}
      {row.category === 'conflict' && conflict(row)}
      {copy === 'new-copy' && <button type="button" className="import-link" disabled={busy} onClick={() => choose(row.rowNo, newCopyChoice(true))}>It&apos;s another copy</button>}
      {copy === 'undo' && <button type="button" className="import-link" disabled={busy} onClick={() => choose(row.rowNo, newCopyChoice(false))}>Not another copy</button>}
    </>
  }

  function conflict(row: PreviewRow) {
    const mode = conflictMode(row.rowNo)
    const name = `import-row-${row.rowNo}`
    const answers = choices[row.rowNo]?.conflict
    const cell = (field: ConflictField, side: ConflictAnswer, value: string) => mode === 'field' && typeof answers === 'object'
      ? <label className="import-diff-pick"><input type="radio" name={`${name}-${field}`} checked={answers[field] === side} disabled={busy} onChange={() => answerField(row.rowNo, field, side)} /> {shown(value)}</label>
      : shown(value)
    return <div className="import-versions">
      <table className="import-diff">
        <thead><tr><th scope="col">Differs</th><th scope="col">In the app</th><th scope="col">In the import</th></tr></thead>
        <tbody>{row.conflicts.map((diff) => <tr key={diff.field}><th scope="row">{CONFLICT_LABELS[diff.field]}</th><td>{cell(diff.field, 'app', diff.app)}</td><td>{cell(diff.field, 'import', diff.import)}</td></tr>)}</tbody>
      </table>
      {row.suggested === 'import' && <p className="import-hint">{SUGGEST_IMPORT}</p>}
      <fieldset className="import-answer" disabled={busy}>
        <legend className="visually-hidden">{rowLabel(row)}: which version to keep</legend>
        <label><input type="radio" name={name} checked={mode === 'app'} onChange={() => choose(row.rowNo, { conflict: 'app' })} /> Keep the app&apos;s</label>
        <label><input type="radio" name={name} checked={mode === 'import'} onChange={() => choose(row.rowNo, { conflict: 'import' })} /> Use the import&apos;s</label>
        {row.conflicts.length > 1 && <label><input type="radio" name={name} checked={mode === 'field'} onChange={() => choose(row.rowNo, { conflict: {} })} /> Pick per field</label>}
      </fieldset>
    </div>
  }

  const rowItem = (rowNo: number, list: readonly PreviewRow[]) => list.find((row) => row.rowNo === rowNo)

  return <Modal title="Import awards" onClose={close}><div className="award-import">
    {stage === 'input' && <form className="modal-form award-import-input" onSubmit={(event) => { event.preventDefault(); void read(text, 'the paste') }}>
      <p className="import-intro">Paste the addon&apos;s awards string, or the night&apos;s rows from the loot spreadsheet with the header row, or pick a .csv file. Nothing is saved until you confirm.</p>
      <p className="import-columns">Spreadsheet columns: {SHEET_COLUMNS.map((column) => `${column.header}${column.required ? '' : ' (optional)'}`).join(', ')}</p>
      <label>Paste<textarea value={text} rows={8} spellCheck={false} wrap="off" placeholder={SHEET_COLUMNS.map((column) => column.header).join('\t')} onChange={(event) => setText(event.target.value)} autoFocus /></label>
      {problems.length > 0 && <ul className="import-problems" role="alert">{problems.map((problem) => <li key={problem}>{problem}</li>)}</ul>}
      <input ref={fileInput} type="file" className="visually-hidden" tabIndex={-1} aria-hidden="true" accept=".csv,.tsv,.txt,text/csv,text/tab-separated-values,text/plain" onChange={(event) => void pickFile(event)} />
      <div className="modal-actions">
        <button type="button" className="button button-secondary" onClick={() => fileInput.current?.click()} disabled={reading}><FileUp size={15} /> Pick a .csv file</button>
        <button type="button" className="button button-secondary" onClick={close}>Cancel</button>
        <button className="button button-primary" disabled={reading || text.trim() === ''}><Upload size={15} /> {reading ? 'Reading…' : 'Preview'}</button>
      </div>
    </form>}

    {(stage === 'preview' || stage === 'confirm') && <>
      <p className="import-intro"><strong>{plural(rows.length, unit, `${unit}s`)}</strong> read from {source}: {tally.map((entry) => plural(entry.count, ...CATEGORY_COUNTS[entry.category])).join(', ')}.</p>
      {conflicts > 0 && <div className="import-bulk" role="group" aria-label="Answer every conflict">
        <span>{plural(conflicts, 'conflict', 'conflicts')}:</span>
        <button type="button" className="button button-secondary" disabled={busy || stage === 'confirm'} onClick={() => setChoices(answerAllConflicts(preview, 'app', choices))}>Keep the app&apos;s for all</button>
        <button type="button" className="button button-secondary" disabled={busy || stage === 'confirm'} onClick={() => setChoices(answerAllConflicts(preview, 'import', choices))}>Use the import&apos;s for all</button>
      </div>}
      <fieldset className="import-fieldset" disabled={stage === 'confirm'}>
        <legend className="visually-hidden">Rows</legend>
        <ol className="import-list">{preview.map((row) => <li key={row.rowNo} className={`import-row import-${row.category}`}>
          <div className="import-row-head">
            {row.tickable
              ? <input type="checkbox" className="import-tick" checked={row.ticked} disabled={busy} onChange={(event) => choose(row.rowNo, { tick: event.target.checked })} aria-label={`Save ${rowLabel(row).toLowerCase()}`} />
              : <span className="import-tick-none" aria-hidden="true" />}
            <span className="import-tag">{CATEGORY_LABELS[row.category]}</span>
            <span className="import-rowno">{rowLabel(row)}</span>
            <strong className="import-item">{row.cells.item || '(no item)'}</strong>
            {character(row)}
          </div>
          <small className="import-facts">{facts(row)}</small>
          {reason(row) && <small className="import-reason">{reason(row)}</small>}
          {actions(row)}
        </li>)}</ol>
      </fieldset>
      {stage === 'preview' && <div className="modal-actions import-actions">
        <button type="button" className="button button-secondary" onClick={() => setStage('input')} disabled={busy}><ArrowLeft size={15} /> Back</button>
        <button type="button" className="button button-secondary" onClick={close} disabled={busy}>Cancel</button>
        <button type="button" className="button button-primary" onClick={confirm} disabled={busy || writes === 0}><Check size={15} /> {saveLabel(plan.counts)}</button>
      </div>}
      {stage === 'confirm' && frozen && <div className="import-confirm" role="group" aria-label="Confirm the import">
        <p><strong>{frozen.plan.summary}.</strong> Each award is saved with its entry in the Log.</p>
        <div className="modal-actions import-actions">
          <button type="button" className="button button-secondary" onClick={() => { setFrozen(null); setStage('preview') }} disabled={busy}><ArrowLeft size={15} /> Go back</button>
          <button type="button" className="button button-primary" onClick={() => void save()} disabled={busy} autoFocus><Check size={15} /> {saveLabel(frozen.plan.counts)}</button>
        </div>
      </div>}
    </>}

    {stage === 'saving' && <p className="import-intro" role="status">Saving {progress.done} of {progress.total}{'…'}</p>}

    {stage === 'done' && frozen && <>
      <p className="import-intro" role="status"><strong>Import finished.</strong> {resultCounts(results).map((entry) => `${RESULT_LABELS[entry.kind]} ${entry.count}`).join(' · ')}</p>
      <ol className="import-list">{results.map((result) => {
        const row = rowItem(result.rowNo, frozen.preview)
        return <li key={result.rowNo} className={`import-row import-result-${result.kind}`}>
          <div className="import-row-head">
            <span className="import-tag">{RESULT_LABELS[result.kind]}</span>
            <span className="import-rowno">{row ? rowLabel(row) : `Row ${result.rowNo}`}</span>
            <strong className="import-item">{row?.cells.item || '(no item)'}</strong>
            {row && character(row)}
          </div>
          {result.text && <small className="import-reason">{result.text}</small>}
        </li>
      })}</ol>
      <div className="modal-actions import-actions">
        <button type="button" className="button button-secondary" onClick={startOver}>Import more</button>
        <button type="button" className="button button-primary" onClick={close}>Done</button>
      </div>
    </>}
  </div></Modal>
}
