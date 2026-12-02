// Reading the guild's loot spreadsheet (LOOT-005, docs/design/award-import.md section 2). Text copied from Google Sheets or Excel arrives
// tab-separated and a downloaded .csv is comma-separated; the header line tells them apart. Quoted fields follow RFC 4180: a comma, a tab or a
// line break inside quotes is text, and "" is one quote. A UTF-8 byte order mark is dropped. The headers match ignoring case and surrounding
// spaces, in any order; a missing required column, an unknown column or a repeated column refuses the whole import and names the columns. Blank
// rows are ignored and every cell is trimmed. Nothing here imports anything, so Node tests it directly; awardImport.ts turns the rows into awards.

export type SheetField = 'raidDate' | 'character' | 'item' | 'itemId' | 'dungeon' | 'boss' | 'decidedBy' | 'note' | 'recordedBy'
/** One row's cells by field, trimmed. A field whose column the sheet does not have (or SHEET_COLUMNS does not list) is ''. */
export type SheetCells = Record<SheetField, string>
export type SheetColumn = { field: SheetField; header: string; required: boolean }

/**
 * The columns, in the order the sheet has them (the order is advice: the reader goes by the headers). This list is the only place the columns are
 * named, so one can be added, renamed or dropped here alone. A field with no entry reads as '' on every row: dropping Recorded by, for example,
 * means no award gets `recordedBy`, and a sheet that still has that column is refused as having an unknown column.
 */
export const SHEET_COLUMNS: readonly SheetColumn[] = [
  { field: 'raidDate', header: 'Raid date', required: true },
  { field: 'character', header: 'Character', required: true },
  { field: 'item', header: 'Item', required: true },
  { field: 'itemId', header: 'Item ID', required: false },
  { field: 'dungeon', header: 'Dungeon or raid', required: false },
  { field: 'boss', header: 'Boss', required: false },
  { field: 'decidedBy', header: 'Decided by', required: true },
  { field: 'note', header: 'Note', required: false },
  { field: 'recordedBy', header: 'Recorded by', required: false },
]

const FIELDS: readonly SheetField[] = ['raidDate', 'character', 'item', 'itemId', 'dungeon', 'boss', 'decidedBy', 'note', 'recordedBy']

/**
 * A row of the sheet. `rowNo` is its place in the text, counting the header and blank rows, so a sheet copied from its first row numbers its rows
 * as the spreadsheet does; a cell with a line break in it is still one row. `extraCells` is true when the row has text to the right of the last
 * column, which happens when a comma in a .csv was not quoted: the row is then an Error row (awardImport.ts), never guessed at.
 */
export type SheetRow = { rowNo: number; cells: SheetCells; extraCells: boolean }
/** What the text holds: its rows, or, when `problems` is not empty, why the whole import is refused (and no rows). */
export type SheetRead = { separator: 'tab' | 'comma'; rows: SheetRow[]; problems: string[] }

const BOM = '﻿'
const headerKey = (text: string) => text.trim().toLowerCase()
const isBlank = (record: readonly string[]) => record.every((cell) => cell.trim() === '')
const listed = (names: readonly string[]) => names.join(', ')
const plural = (count: number, word: string) => (count === 1 ? word : `${word}s`)

/** Tab-separated when the header line has more tabs than commas (no header has either), else comma-separated. */
export function separatorOf(text: string): 'tab' | 'comma' {
  const header = text.split(/\r\n|\n|\r/).find((line) => line.trim() !== '') ?? ''
  const tabs = header.split('\t').length - 1
  const commas = header.split(',').length - 1
  return tabs > commas ? 'tab' : 'comma'
}

/**
 * The records of delimited text, by RFC 4180. A quote opens a quoted field only at the start of a field; inside one, "" is a quote and a separator
 * or line break is text (a line break inside quotes is kept as "\n"). Text after a closing quote is kept as it is, and a quote in the middle of an
 * unquoted field is an ordinary character, so a sheet that is not quite RFC 4180 still reads. Records end at CRLF, LF or CR. `unclosedRow` is the
 * row a quote opened in and never closed: everything after it would be one cell, so the caller refuses the text.
 */
export function parseRecords(text: string, separator: string): { records: string[][]; unclosedRow?: number } {
  const records: string[][] = []
  let record: string[] = []
  let field = ''
  let quoted = false
  let atStart = true
  let quoteRow = 0
  const endField = () => {
    record.push(field)
    field = ''
    atStart = true
  }
  const endRecord = () => {
    endField()
    records.push(record)
    record = []
  }
  for (let at = 0; at < text.length; at += 1) {
    const char = text[at]
    if (quoted) {
      if (char === '"') {
        if (text[at + 1] === '"') {
          field += '"'
          at += 1
        } else quoted = false
      } else if (char === '\r') {
        field += '\n'
        if (text[at + 1] === '\n') at += 1
      } else field += char
      continue
    }
    if (char === '"' && atStart) {
      quoted = true
      atStart = false
      quoteRow = records.length + 1
    } else if (char === separator) endField()
    else if (char === '\n') endRecord()
    else if (char === '\r') {
      if (text[at + 1] === '\n') at += 1
      endRecord()
    } else {
      field += char
      atStart = false
    }
  }
  if (quoted) return { records, unclosedRow: quoteRow }
  if (field !== '' || record.length > 0 || !atStart) endRecord()
  return { records }
}

const refuse = (separator: 'tab' | 'comma', ...problems: string[]): SheetRead => ({ separator, rows: [], problems })

export const NOT_UTF8 = 'This file is not UTF-8 text. Save the sheet as CSV UTF-8 and pick it again.'

/**
 * A picked file's text, which has to be UTF-8 (a Google Sheets download is, and so is Excel's "CSV UTF-8"). Excel's plain "CSV (Comma delimited)" on
 * Windows is Windows-1252: read as UTF-8, "Zoë" would become "Zo�", match nobody and give the row another id than a paste of it, so a file that
 * is not valid UTF-8 is refused instead of guessed at. A paste is always text already.
 */
export function decodeSheetFile(bytes: ArrayBuffer | Uint8Array): { text: string } | { problem: string } {
  try {
    return { text: new TextDecoder('utf-8', { fatal: true }).decode(bytes) }
  } catch {
    return { problem: NOT_UTF8 }
  }
}

/** The rows of a pasted sheet or a .csv file's text, or why the import is refused. */
export function readSheet(text: string): SheetRead {
  const body = text.startsWith(BOM) ? text.slice(BOM.length) : text
  const separator = separatorOf(body)
  const { records, unclosedRow } = parseRecords(body, separator === 'tab' ? '\t' : ',')
  if (unclosedRow !== undefined) return refuse(separator, `Row ${unclosedRow} has a quote that is never closed.`)
  const headerAt = records.findIndex((record) => !isBlank(record))
  if (headerAt === -1) return refuse(separator, 'There is nothing to import.')

  const header = records[headerAt]
  const known = new Map(SHEET_COLUMNS.map((column) => [headerKey(column.header), column]))
  const fieldAt: (SheetField | undefined)[] = []
  const seen = new Set<SheetField>()
  const unknown: string[] = []
  const repeated: string[] = []
  const unnamed: number[] = []
  header.forEach((cell, index) => {
    const key = headerKey(cell)
    const column = known.get(key)
    if (key === '') unnamed.push(index)
    else if (!column) unknown.push(cell.trim())
    else if (seen.has(column.field)) {
      if (!repeated.includes(column.header)) repeated.push(column.header)
    } else {
      seen.add(column.field)
      fieldAt[index] = column.field
    }
  })
  if (seen.size === 0) return refuse(separator, `The first row has to be the headers: ${listed(SHEET_COLUMNS.map((column) => column.header))}.`)

  const data = records.slice(headerAt + 1)
  const missing = SHEET_COLUMNS.filter((column) => column.required && !seen.has(column.field)).map((column) => column.header)
  // A column with no header is ignored when it is empty (a trailing separator), and refused when it holds text: nobody can say what that text is.
  const unnamedWithText = unnamed.filter((index) => data.some((record) => (record[index] ?? '').trim() !== ''))
  const problems = [
    ...(missing.length ? [`Missing ${plural(missing.length, 'column')}: ${listed(missing)}.`] : []),
    ...(unknown.length ? [`Unknown ${plural(unknown.length, 'column')}: ${listed(unknown)}.`] : []),
    ...(repeated.length ? [`Repeated ${plural(repeated.length, 'column')}: ${listed(repeated)}.`] : []),
    ...unnamedWithText.map((index) => `Column ${index + 1} has text but no header.`),
  ]
  if (problems.length) return refuse(separator, ...problems)

  const rows: SheetRow[] = []
  data.forEach((record, index) => {
    if (isBlank(record)) return
    const cells = Object.fromEntries(FIELDS.map((field) => [field, ''])) as SheetCells
    record.forEach((cell, at) => {
      const field = fieldAt[at]
      if (field) cells[field] = cell.trim()
    })
    rows.push({ rowNo: headerAt + index + 2, cells, extraCells: record.slice(header.length).some((cell) => cell.trim() !== '') })
  })
  if (rows.length === 0) return refuse(separator, 'There are no rows under the headers.')
  return { separator, rows, problems: [] }
}
