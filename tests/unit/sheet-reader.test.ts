import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { describe, it } from 'node:test'
import { decodeSheetFile, NOT_UTF8, parseRecords, readSheet, separatorOf, SHEET_COLUMNS } from '../../src/features/loot/sheetReader.ts'

// The spreadsheet reader of the award import (LOOT-005, docs/design/award-import.md section 2). Invented names only.
const HEADERS = SHEET_COLUMNS.map((column) => column.header)
const CSV_HEADER = HEADERS.join(',')
const TSV_HEADER = HEADERS.join('\t')

const read = (...lines: string[]) => readSheet(lines.join('\n'))

describe('the spreadsheet columns', () => {
  it('are the ones the design lists, in its order, with the required ones marked', () => {
    assert.deepEqual(HEADERS, ['Raid date', 'Character', 'Item', 'Item ID', 'Dungeon or raid', 'Boss', 'Decided by', 'Note', 'Recorded by'])
    assert.deepEqual(SHEET_COLUMNS.filter((column) => column.required).map((column) => column.header), ['Raid date', 'Character', 'Item', 'Decided by'])
  })
})

describe('telling a paste from a .csv', () => {
  it('reads text copied from a spreadsheet as tab-separated and a .csv as comma-separated, by the header line', () => {
    assert.equal(separatorOf(TSV_HEADER), 'tab')
    assert.equal(separatorOf(CSV_HEADER), 'comma')
    assert.equal(separatorOf(`\n\n${TSV_HEADER}\nrow,with,commas`), 'tab', 'blank lines before the header are passed over')
  })
  it('keeps a comma inside a tab-separated cell as text', () => {
    const sheet = read(TSV_HEADER, ['2026-12-09', 'Mirelle Dunmore', 'Example Band', '', '', '', 'Roll', 'Second copy, won on a roll', ''].join('\t'))
    assert.equal(sheet.separator, 'tab')
    assert.equal(sheet.rows[0].cells.note, 'Second copy, won on a roll')
  })
})

describe('quoted fields (RFC 4180)', () => {
  it('keeps a comma, a tab and a line break inside quotes as text, and reads "" as one quote', () => {
    assert.deepEqual(parseRecords('"a,b","c\td","e\nf","say ""hi"""\n', ',').records, [['a,b', 'c\td', 'e\nf', 'say "hi"']])
    assert.deepEqual(parseRecords('"a\tb"\t"c,d"\n', '\t').records, [['a\tb', 'c,d']])
  })
  it('reads a line break inside quotes as one "\\n", whichever line ending the file uses', () => {
    assert.deepEqual(parseRecords('"a\r\nb","c\rd"\r\n', ',').records, [['a\nb', 'c\nd']])
  })
  it('treats a quote that does not start a field as an ordinary character, and keeps text after a closing quote', () => {
    assert.deepEqual(parseRecords('Example 5" Blade,"Example"Band\n', ',').records, [['Example 5" Blade', 'ExampleBand']])
  })
  it('ends records at CRLF, LF or CR, and an empty quoted field is a field', () => {
    assert.deepEqual(parseRecords('a,b\r\nc,d\re,f\ng,""', ',').records, [['a', 'b'], ['c', 'd'], ['e', 'f'], ['g', '']])
  })
  it('reads the sample sheet, whose item has a comma in quotes', () => {
    const sample = readFileSync(new URL('../../docs/design/award-import-samples/spreadsheet.csv', import.meta.url), 'utf8')
    const sheet = readSheet(sample)
    assert.deepEqual(sheet.problems, [])
    assert.equal(sheet.separator, 'comma')
    assert.deepEqual(sheet.rows.map((row) => row.rowNo), [2, 3, 4, 5, 6])
    assert.equal(sheet.rows[4].cells.item, 'Ring of Commas, Semicolons; and 100%')
    assert.equal(sheet.rows[2].cells.note, 'Second copy, won on a roll')
    assert.equal(sheet.rows[3].cells.character, 'Disenchant')
  })
  it('refuses the import when a quote is never closed, naming the row it opened in', () => {
    const sheet = read(CSV_HEADER, '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,', '2026-12-09,Jorren Ashvale,Example Ring,,,,Roll,"won the roll-off', '2026-12-09,Mirelle Dunmore,Example Band,,,,Roll,')
    assert.deepEqual(sheet.problems, ['Row 3 has a quote that is never closed.'])
    assert.deepEqual(sheet.rows, [])
  })
})

describe('reading a picked file', () => {
  const row = '2026-12-09,Zoë Ærinwald,Example Helm,,,,Roll,café run,'
  it('reads a UTF-8 file, with or without a byte order mark', () => {
    const utf8 = new TextEncoder().encode(`${CSV_HEADER}\n${row}`)
    assert.deepEqual(decodeSheetFile(utf8), { text: `${CSV_HEADER}\n${row}` })
    const withMark = decodeSheetFile(new Uint8Array([0xef, 0xbb, 0xbf, ...utf8]))
    assert.ok('text' in withMark)
    assert.deepEqual(readSheet(withMark.text).rows[0].cells.character, 'Zoë Ærinwald')
    assert.ok('text' in decodeSheetFile(utf8.buffer), 'an ArrayBuffer, as File.arrayBuffer gives it')
  })
  it('refuses a file saved as Windows-1252 or UTF-16 rather than reading it with replacement characters', () => {
    // Excel's "CSV (Comma delimited)" on Windows: ë is 0xEB, Æ is 0xC6, é is 0xE9.
    const windows1252 = new Uint8Array([...`${CSV_HEADER}\n`].map((char) => char.charCodeAt(0)).concat([...row].map((char) => ({ ë: 0xeb, Æ: 0xc6, é: 0xe9 } as Record<string, number>)[char] ?? char.charCodeAt(0))))
    assert.deepEqual(decodeSheetFile(windows1252), { problem: NOT_UTF8 })
    const utf16 = new Uint8Array([0xff, 0xfe, ...[...CSV_HEADER].flatMap((char) => [char.charCodeAt(0), 0])])
    assert.deepEqual(decodeSheetFile(utf16), { problem: NOT_UTF8 })
    assert.equal(NOT_UTF8, 'This file is not UTF-8 text. Save the sheet as CSV UTF-8 and pick it again.')
  })
})

describe('reading the text', () => {
  it('drops a UTF-8 byte order mark, so the first header still matches', () => {
    const sheet = readSheet(`﻿${CSV_HEADER}\n2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,`)
    assert.deepEqual(sheet.problems, [])
    assert.equal(sheet.rows[0].cells.raidDate, '2026-12-09')
  })
  it('matches the headers ignoring case and surrounding spaces, in any order', () => {
    const sheet = read(' decided BY ,ITEM,  raid date,character ', 'Council,Example Band,2026-12-09,Mirelle Dunmore')
    assert.deepEqual(sheet.problems, [])
    assert.deepEqual(sheet.rows[0].cells, { raidDate: '2026-12-09', character: 'Mirelle Dunmore', item: 'Example Band', itemId: '', dungeon: '', boss: '', decidedBy: 'Council', note: '', recordedBy: '' })
  })
  it('trims leading and trailing spaces from every cell', () => {
    const sheet = read(CSV_HEADER, '  2026-12-09 ,  Jorren Ashvale  , Example Helm ,  900001 , Example Keep , First Boss , Roll ,  a note  , Mirelle Dunmore ')
    assert.deepEqual(sheet.rows[0].cells, { raidDate: '2026-12-09', character: 'Jorren Ashvale', item: 'Example Helm', itemId: '900001', dungeon: 'Example Keep', boss: 'First Boss', decidedBy: 'Roll', note: 'a note', recordedBy: 'Mirelle Dunmore' })
  })
  it('ignores blank rows, but counts them in the row numbers, as the spreadsheet does', () => {
    const sheet = read(CSV_HEADER, '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,', '', ',,,,,,,,', '  ,  ,', '2026-12-09,Mirelle Dunmore,Example Band,,,,Roll,,', '')
    assert.deepEqual(sheet.rows.map((row) => [row.rowNo, row.cells.character]), [[2, 'Jorren Ashvale'], [6, 'Mirelle Dunmore']])
  })
  it('numbers a row with a line break in a cell as one row', () => {
    const sheet = read(CSV_HEADER, '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,"two\nlines",', '2026-12-09,Mirelle Dunmore,Example Band,,,,Roll,,')
    assert.deepEqual(sheet.rows.map((row) => row.rowNo), [2, 3])
    assert.equal(sheet.rows[0].cells.note, 'two\nlines')
  })
  it('counts the blank lines before the header too', () => {
    const sheet = read('', CSV_HEADER, '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,')
    assert.equal(sheet.rows[0].rowNo, 3)
  })
  it('reads CRLF line endings', () => {
    const sheet = readSheet(`${CSV_HEADER}\r\n2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,\r\n`)
    assert.deepEqual(sheet.problems, [])
    assert.equal(sheet.rows.length, 1)
    assert.equal(sheet.rows[0].cells.recordedBy, '')
  })
  it('reads a sheet with only the required columns, the others blank', () => {
    const sheet = read('Raid date,Character,Item,Decided by', '2026-12-09,Jorren Ashvale,Example Helm,Roll')
    assert.deepEqual(sheet.problems, [])
    assert.equal(sheet.rows[0].cells.note, '')
  })
  it('reads a short row as blank cells, and marks a row with text past the last column', () => {
    const sheet = read(CSV_HEADER, '2026-12-09,Jorren Ashvale,Example Helm', '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,won,Mirelle Dunmore,barely', '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,,,')
    assert.deepEqual(sheet.rows.map((row) => row.extraCells), [false, true, false])
    assert.equal(sheet.rows[0].cells.decidedBy, '')
  })
  it('ignores a column with no header while it is empty', () => {
    const sheet = read(`${CSV_HEADER},`, '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,,')
    assert.deepEqual(sheet.problems, [])
  })
})

describe('what refuses the whole import', () => {
  it('names a missing required column, or several', () => {
    assert.deepEqual(read('Raid date,Character,Decided by', '2026-12-09,Jorren Ashvale,Roll').problems, ['Missing column: Item.'])
    assert.deepEqual(read('Character,Item', 'Jorren Ashvale,Example Helm').problems, ['Missing columns: Raid date, Decided by.'])
  })
  it('names an unknown column, or several', () => {
    assert.deepEqual(read(`${CSV_HEADER},Realm`, '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,,Example').problems, ['Unknown column: Realm.'])
    assert.deepEqual(read(`${CSV_HEADER},Realm, Class `, '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,,,').problems, ['Unknown columns: Realm, Class.'])
  })
  it('names a repeated column, however it is written', () => {
    assert.deepEqual(read(`${CSV_HEADER}, item `, '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,,').problems, ['Repeated column: Item.'])
  })
  it('lists every problem at once', () => {
    assert.deepEqual(read('Raid date,Character,Item,Item,Color', '2026-12-09,Jorren Ashvale,Example Helm,,').problems, ['Missing column: Decided by.', 'Unknown column: Color.', 'Repeated column: Item.'])
  })
  it('refuses a column with no header that holds text, naming its place', () => {
    assert.deepEqual(read(`${CSV_HEADER},`, '2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,,stray').problems, ['Column 10 has text but no header.'])
  })
  it('says the first row has to be the headers when it has none of them', () => {
    assert.deepEqual(read('2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,,').problems, [`The first row has to be the headers: ${HEADERS.join(', ')}.`])
  })
  it('says when there is nothing to read, or no rows under the headers', () => {
    assert.deepEqual(readSheet('').problems, ['There is nothing to import.'])
    assert.deepEqual(readSheet('﻿\n  \n').problems, ['There is nothing to import.'])
    assert.deepEqual(read(CSV_HEADER, '', ',,,').problems, ['There are no rows under the headers.'])
  })
})
