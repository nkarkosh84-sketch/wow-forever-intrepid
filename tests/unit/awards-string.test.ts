import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { describe, it } from 'node:test'
import { ExchangeReadError, readEnvelopes } from '../../src/shared/lib/exchangeString.ts'
import { awardProblems, checkAwards, pasteKind, readAwardsPaste, unreadableText } from '../../src/features/loot/awardsString.ts'
import { envelope } from '../../src/features/loot/nightString.ts'
import { readSheet, SHEET_COLUMNS } from '../../src/features/loot/sheetReader.ts'

// The addon's awards string as Import awards reads it (LOOT-005, docs/spec/exchange-v0.md sections 1 to 3 and 6.1, award-import.md section 8). The
// fixtures of docs/spec/fixtures/ are the authority (section 12): the Python reference reader and its content checks give these answers. Every name
// in them and here is invented.
const fixture = (name: string) => readFileSync(new URL(`../../docs/spec/fixtures/${name}`, import.meta.url), 'utf8')
const SAMPLE = readFileSync(new URL('../../docs/design/award-import-samples/awards-string.txt', import.meta.url), 'utf8')
type Case = { file: string; box: string; expect: string; layer?: 'content'; rowErrors?: string[]; sameAs?: string; envelopes?: number }
type Edit = ['set', (string | number)[], unknown] | ['delete', (string | number)[]] | ['append', (string | number)[], unknown]
type ContentCase = { box: string; name: string; edit: Edit[]; expect: 'OK' | 'E_PAYLOAD'; rowErrors?: string[] }

const codeOf = (run: () => unknown) => {
  try { run() } catch (error) { if (error instanceof ExchangeReadError) return error.code; throw error }
  return 'OK'
}
/** An awards string around a model, sealed as section 1 says, with non-ASCII escaped as section 3 says. */
const seal = (model: unknown) => envelope('awards', JSON.stringify(model).replace(/[\u007f-￿|]/g, (c) => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0')))

/** Section 12's edits: a path of keys and 1-based list positions; `append` takes the path of the list. */
function applyEdit(model: unknown, edit: Edit): void {
  const [op, path] = edit
  let target = model as Record<string | number, unknown>
  const step = (key: string | number) => (typeof key === 'number' ? key - 1 : key)
  for (const key of path.slice(0, -1)) target = target[step(key)] as Record<string | number, unknown>
  const last = step(path[path.length - 1] as string | number)
  if (op === 'append') (target[last] as unknown[]).push(edit[2])
  else if (op === 'set') target[last] = edit[2]
  else if (Array.isArray(target)) target.splice(last as number, 1)
  else delete target[last]
}

describe('the awards box and the spec cases (section 12)', () => {
  const cases = (JSON.parse(fixture('cases/cases.json')) as Case[]).filter((entry) => entry.box === 'awards')

  it('has the awards cases to run', () => assert.ok(cases.length >= 39))

  for (const entry of cases) {
    it(`${entry.file}: ${entry.expect}${entry.rowErrors ? ` with ${entry.rowErrors.join(', ')}` : ''}`, () => {
      const text = fixture(entry.file)
      assert.equal(codeOf(() => readEnvelopes(text, 'awards', checkAwards)), entry.expect)
      if (entry.expect !== 'OK') {
        const paste = readAwardsPaste(text)
        assert.equal(paste.ok, false)
        if (!paste.ok) assert.equal(paste.code, entry.expect)
        return
      }
      const found = readEnvelopes(text, 'awards', checkAwards)
      if (entry.envelopes !== undefined) assert.equal(found.length, entry.envelopes)
      assert.deepEqual(found.flatMap((one) => one.rowErrors).sort(), [...(entry.rowErrors ?? [])].sort())
      if (entry.sameAs) assert.deepEqual(found[0]?.model, JSON.parse(fixture(`${entry.sameAs}.model.json`)))
    })
  }

  it('reads the good fixture to its model with no row errors', () => {
    const [one] = readEnvelopes(fixture('awards-small.j.txt'), 'awards', checkAwards)
    assert.deepEqual(one?.model, JSON.parse(fixture('awards-small.model.json')))
    assert.deepEqual(one?.rowErrors, [])
  })
})

describe('the awards content check (section 6.1, fixtures/content-cases.json)', () => {
  const cases = (JSON.parse(fixture('content-cases.json')) as ContentCase[]).filter((entry) => entry.box === 'awards')

  it('has the awards content cases to run', () => assert.ok(cases.length >= 60))

  for (const entry of cases) {
    it(`${entry.name}: ${entry.expect}${entry.rowErrors ? ` with ${entry.rowErrors.join(', ')}` : ''}`, () => {
      const model = JSON.parse(fixture('awards-small.model.json')) as Record<string, unknown>
      for (const edit of entry.edit) applyEdit(model, edit)
      if (entry.expect === 'E_PAYLOAD') { assert.equal(codeOf(() => checkAwards(model)), 'E_PAYLOAD'); return }
      assert.deepEqual(checkAwards(model).sort(), [...(entry.rowErrors ?? [])].sort())
    })
  }

  it('names the fields that failed, for the preview', () => {
    const model = JSON.parse(fixture('awards-small.model.json')) as { awards: Record<string, unknown>[] }
    const award = { ...model.awards[0], item: ' ', decision: 'coin-flip' }
    assert.deepEqual(awardProblems(award), ['item', 'decision'])
    assert.deepEqual(awardProblems(model.awards[0]!), [])
    assert.deepEqual(awardProblems({ ...model.awards[0], label: 'x'.repeat(61) }), ['label'], 'a label is text of up to 60 (draft 5)')
    assert.deepEqual(awardProblems({ ...model.awards[0], label: 7 }), ['label'])
    assert.deepEqual(awardProblems({ ...model.awards[0], label: '🎉'.repeat(60) }), [], 'counted in code points')
    assert.deepEqual(awardProblems({ ...model.awards[0], label: '' }), [], 'blank is fine: it is not required')
  })

  it("checks an award's master as draft 9 has it: optional, and when there 1 to 60 code points, not blank, no NUL", () => {
    const model = JSON.parse(fixture('awards-small.model.json')) as { awards: Record<string, unknown>[] }
    // Without the master draft 9's fixtures give it, so the cases below hold before and after they land.
    const { master: _fixtureMaster, ...award } = model.awards[0]!
    for (const good of ['G', 'x'.repeat(60), '🎉'.repeat(60), ' Garrick Vole ', 'Zoë Ærinwald']) assert.deepEqual(awardProblems({ ...award, master: good }), [], good)
    for (const bad of ['x'.repeat(61), '🎉'.repeat(61), '', '  ', 7, true, ['Garrick Vole'], 'Garrick\u0000Vole']) assert.deepEqual(awardProblems({ ...award, master: bad }), ['master'], JSON.stringify(bad))
    assert.deepEqual(awardProblems({ ...award, master: 'x'.repeat(61), item: ' ' }), ['item', 'master'], 'in table order')
    const paste = readAwardsPaste(seal({ schema: 1, id: 'a-test-0001', at: 1796875200, by: 'IntrepidManager/test', awards: [{ master: ' Garrick Vole ', ...award }, { ...award, id: 's-two-aaaa-1' }] }))
    assert.equal(paste.ok, true)
    if (!paste.ok) return
    assert.deepEqual(paste.awards.map((read) => read.award?.master), [' Garrick Vole ', undefined], 'kept as written; left out when absent')
    assert.equal(unreadableText('item, decision'), "This award can't be read (item, decision). Tell the addon maintainers.")
  })

  it("checks an award's test as draft 10 has it: true or absent; any other value is a row error, and false is no test", () => {
    const model = JSON.parse(fixture('awards-small.model.json')) as { awards: Record<string, unknown>[] }
    const { master: _fixtureMaster, test: _fixtureTest, ...award } = model.awards[0]!
    assert.deepEqual(awardProblems({ ...award, test: true }), [])
    for (const bad of ['true', 1, 0, {}, [], 'yes']) assert.deepEqual(awardProblems({ ...award, test: bad }), ['test'], JSON.stringify(bad))
    const paste = readAwardsPaste(seal({ schema: 1, id: 'a-test-0001', at: 1796875200, by: 'IntrepidManager/test', awards: [
      { ...award, test: true }, { ...award, id: 's-two-aaaa-1', test: false }, { ...award, id: 's-two-aaaa-2' },
    ] }))
    assert.equal(paste.ok, true)
    if (!paste.ok) return
    assert.deepEqual(paste.awards.map((read) => read.award?.test), [true, undefined, undefined], 'false reads as no test (section 3)')
  })
})

describe('readAwardsPaste', () => {
  it('reads the design sample (the spec fixture) into its five awards, in order, with what the importer uses', () => {
    const paste = readAwardsPaste(SAMPLE)
    assert.equal(paste.ok, true)
    if (!paste.ok) return
    assert.equal(paste.strings, 1)
    assert.deepEqual(paste.awards.map((read) => [read.rowNo, read.award?.id]), [[1, 's-tpt2u0-q4tz-1'], [2, 's-tpt2u0-q4tz-2'], [3, 's-tpt55c-j7wd-1'], [4, 's-tpt55c-j7wd-2'], [5, 's-tpg4mo-k3p9-2']])
    assert.deepEqual(paste.awards[0]?.award, {
      id: 's-tpt2u0-q4tz-1', rev: 1796866530, date: '2026-12-09', phase: 1, raid: 'raid-1209', itemId: 900001, item: 'Blade of the Fixture', toId: 'AbCdEfGhIjKlMnOpQr02',
      to: 'Mirelle Dunmore', decision: 'council', priority: 'pr-blade', encounter: 'Grimtooth the Test Boss', removed: false,
    })
    assert.equal(paste.awards[1]?.award?.pseudo, 'disenchant')
    assert.equal(paste.awards[1]?.award?.decision, undefined)
    assert.equal(paste.awards[2]?.award?.to, 'Zoë Ærinwald')
    assert.equal(paste.awards[4]?.award?.removed, true)
    assert.equal(paste.awards[4]?.award?.label, 'Alt run', 'the name the loot master gave it (draft 5)')
    assert.equal(paste.awards[0]?.award && 'label' in paste.awards[0].award, false, 'left out when absent')
  })

  it('keeps a rejected award in its place, with the fields that failed and the item and name it had', () => {
    const paste = readAwardsPaste(fixture('cases/awards-ok-row-errors.txt'))
    assert.equal(paste.ok, true)
    if (!paste.ok) return
    const rejected = paste.awards.filter((read) => !read.award)
    assert.equal(rejected.length, 5)
    assert.ok(rejected.every((read) => typeof read.problem === 'string' && read.problem !== ''))
    assert.ok(rejected.some((read) => read.problem === 'an id used before in this string'))
    assert.ok(rejected.some((read) => read.item === "Matron's Ring of Visitors"))
    assert.ok(rejected.some((read) => read.problem === 'label'), 'a label over 60 characters (draft 5)')
  })

  it('numbers the awards of two strings pasted together on from the first', () => {
    const paste = readAwardsPaste(fixture('cases/awards-ok-two-strings.txt'))
    assert.equal(paste.ok, true)
    if (!paste.ok) return
    assert.equal(paste.strings, 2)
    assert.deepEqual(paste.awards.map((read) => read.rowNo), paste.awards.map((_, index) => index + 1))
  })

  it("answers a string that doesn't read with the spec's message, and imports nothing", () => {
    assert.deepEqual(readAwardsPaste(fixture('cases/awards-bad-altered.txt')), { ok: false, code: 'E_CHECKSUM', message: 'The string was changed after it was copied. Copy it again from the source.' })
    const truncated = readAwardsPaste(fixture('cases/awards-bad-truncated.txt'))
    assert.equal(truncated.ok === false && truncated.code, 'E_TRUNCATED')
    assert.match(truncated.ok ? '' : truncated.message, /^Only part of the string arrived \(\d+ of \d+ characters\)\. Copy it again, all of it\.$/)
  })

  it('names the kind of a string of another kind, and where it goes', () => {
    const drops = readAwardsPaste(fixture('drops-small.j.txt'))
    assert.deepEqual(drops, { ok: false, code: 'E_KIND', message: "This is a drops string; this box takes awards strings. Paste drops strings into the Raid Desk's drop list import." })
    const night = readAwardsPaste(fixture('night-small.j.txt'))
    assert.deepEqual(night, { ok: false, code: 'E_KIND', message: 'This is a night string; this box takes awards strings. Paste night strings into the addon.' })
  })

  it('fails the whole paste when any string in it is damaged', () => {
    const good = fixture('awards-small.j.txt')
    const paste = readAwardsPaste(`${good}\n${fixture('cases/awards-bad-altered.txt')}`)
    assert.equal(paste.ok === false && paste.code, 'E_CHECKSUM')
  })

  it('reads a string with no awards as an empty list', () => {
    const paste = readAwardsPaste(seal({ schema: 1, id: 'a-test-0001', at: 1796875200, by: 'IntrepidManager/test', awards: [] }))
    assert.deepEqual(paste, { ok: true, strings: 1, awards: [] })
  })
})

describe('telling an addon string from a spreadsheet (pasteKind)', () => {
  const header = SHEET_COLUMNS.map((column) => column.header)

  it('is a string when an envelope prefix is there, also wrapped by a chat window or after other words', () => {
    assert.equal(pasteKind(SAMPLE), 'string')
    assert.equal(pasteKind(`Here it is:\n${SAMPLE.slice(0, 40)}\n${SAMPLE.slice(40)}`), 'string')
    assert.equal(pasteKind(fixture('cases/awards-ok-wrapped.txt')), 'string')
  })

  it('is a string when the words before it hold a column\'s name: only a row with every required column is the sheet\'s header', () => {
    for (const words of ["Note, here's the string:", 'Boss, here it is', 'Item', 'Item\tlist', 'Raid date, Character, Item, then the string']) {
      const text = `${words}\n${SAMPLE}`
      assert.equal(pasteKind(text), 'string', words)
      assert.equal(readAwardsPaste(text).ok, true, words)
    }
  })

  it('is a string even when a note in it reads like a column header', () => {
    const text = envelope('awards', JSON.stringify({ schema: 1, id: 'a-test-0001', at: 1796875200, by: 'IntrepidManager/test', awards: [{ id: 's-a-1', note: 'Gave it, Item, Note' }] }))
    assert.equal(pasteKind(text), 'string')
  })

  it('is a string for a newer envelope, so the reader can say to update', () => {
    assert.equal(pasteKind('IM2:awards:j:2:{}:00000000'), 'string')
    const paste = readAwardsPaste('IM2:awards:j:2:{}:00000000')
    assert.equal(paste.ok === false && paste.code, 'E_VERSION')
  })

  it('is a string for another kind of string, which the reader then refuses', () => {
    assert.equal(pasteKind(fixture('drops-small.j.txt')), 'string')
    assert.equal(pasteKind(fixture('night-small.j.txt')), 'string')
  })

  it('is a sheet when its first row is the header, tab- or comma-separated, even with "IM1:" in a note', () => {
    assert.equal(pasteKind(`${header.join('\t')}\n2026-12-09\tJorren Ashvale\tExample Helm\t\t\t\tRoll\tIM1: see the string\t`), 'sheet')
    assert.equal(pasteKind(`﻿${header.join(',')}\n2026-12-09,Jorren Ashvale,Example Helm,,,,Roll,"IM1:awards",`), 'sheet')
    assert.equal(pasteKind(`"Raid date",Character\n`), 'sheet')
    const required = SHEET_COLUMNS.filter((column) => column.required).map((column) => column.header)
    assert.equal(pasteKind(`${required.join(', ')}\n2026-12-09, Jorren Ashvale, Example Helm IM1:, Roll`), 'sheet', 'the required columns alone')
    const quoted = `${required.map((name) => `"${name.toUpperCase()}"`).join('\t')}\n2026-12-09\tJorren Ashvale\tExample Helm\tRoll IM1:`
    assert.equal(pasteKind(quoted), 'sheet')
    assert.deepEqual(readSheet(quoted).problems, [], 'a header readSheet takes')
  })

  it('is a sheet when there is no envelope prefix, so text that is neither gets the sheet\'s own message', () => {
    assert.equal(pasteKind('just some words'), 'sheet')
    assert.equal(pasteKind(''), 'sheet')
    assert.equal(pasteKind('IM:awards'), 'sheet')
  })
})
