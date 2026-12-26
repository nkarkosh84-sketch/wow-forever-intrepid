import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { buildNight, copyForAddon, newNightId, NIGHT_STRING_MAX, type NightInput } from '../../src/features/loot/copyForAddon.ts'

// Every name here is invented: this repository is public.
const roster = [
  { id: 'PlayerTessAAAAAAAAA1', name: 'Tess', surname: 'Marrowind', className: 'Warrior', role: 'Tank' as const },
  { id: 'PlayerOrrinAAAAAAAA2', name: 'Orrin', surname: 'Vale', className: 'Priest', role: 'Healer' as const },
  { id: 'PlayerOrrinAltAAAAA3', name: 'Quill', surname: 'Vale', className: 'Rogue', role: 'Melee' as const, mainId: 'PlayerOrrinAAAAAAAA2' },
  { id: 'PlayerZoeAAAAAAAAAA4', name: 'Zoë', className: 'Mage', role: 'Ranged' as const },
]
const priority = (id: string, item: string, rankedPlayers: string[], rankedIds: string[] | undefined, extra: Record<string, unknown> = {}) => ({ id, item, encounter: 'Test Hold · Grimjaw', rankedPlayers, rankedIds, councilNote: '', phaseNo: 1, ...extra })
const blade = priority('pr-blade', 'Blade of Testing', ['Tess', 'Orrin', 'any warlock', 'Tess', 'done note'], ['PlayerTessAAAAAAAAA1', 'PlayerOrrinAAAAAAAA2', '', 'PlayerTessAAAAAAAAA1', '!'], { itemId: 900001, zoneId: 991, npcId: 990001, councilNote: 'Tanks "first", then |DPS|' })
// Names only (from before roster ids): Quill is a roster name, Garrick is not.
const cloak = priority('pr-cloak', 'Cloak of Commas', ['Quill', 'Garrick Vole', 'Zoë'], undefined, { itemId: 900002, zoneId: 992 })
const award = (recipientId: string, recipient: string, extra: Record<string, unknown> = {}) => ({ id: `a-${recipient}`, priorityId: 'pr-blade', item: 'Blade of Testing', recipient, recipientId, awardedAt: '2026-12-02', phaseNo: 1, ...extra })

const base = (): NightInput => ({
  id: 'n-testnight01',
  at: 1796862600,
  by: 'RaidDesk/test',
  phase: 1,
  roster,
  priorities: [
    blade,
    cloak,
    priority('pr-hidden', 'Hidden Helm', ['Tess'], undefined, { hidden: true }),
    priority('pr-old', 'Old Gloves', ['Tess'], undefined, { phaseNo: 0 }),
    priority('pr-typed', 'Typed Ring', ['Orrin'], undefined, { encounter: '' }),
  ],
  awards: [award('PlayerTessAAAAAAAAA1', 'Tess')],
  raid: { id: 'raid-1209', date: '2026-12-09', name: 'Wednesday Test Night', size: 20 },
  locked: ['PlayerTessAAAAAAAAA1', 'PlayerOrrinAAAAAAAA2'],
  tables: [
    { zoneId: 991, name: 'Test Hold', sources: [{ npcId: 990001, name: 'Grimjaw' }, { npcId: 990002, name: 'Second Boss' }] },
    { zoneId: 993, name: 'Elsewhere Keep', sources: [{ npcId: 990009, name: 'Elsewhere' }] },
  ],
})

describe('buildNight', () => {
  it('sends the whole roster, numbered from 1, with surnames, classes, mains and the locked roster', () => {
    const { model } = buildNight(base())
    assert.deepEqual(model.roster, [
      { k: 1, id: 'PlayerTessAAAAAAAAA1', name: 'Tess', surname: 'Marrowind', class: 'Warrior', role: 'Tank', main: undefined, locked: true },
      { k: 2, id: 'PlayerOrrinAAAAAAAA2', name: 'Orrin', surname: 'Vale', class: 'Priest', role: 'Healer', main: undefined, locked: true },
      { k: 3, id: 'PlayerOrrinAltAAAAA3', name: 'Quill', surname: 'Vale', class: 'Rogue', role: 'Melee', main: 2, locked: undefined },
      { k: 4, id: 'PlayerZoeAAAAAAAAAA4', name: 'Zoë', surname: undefined, class: 'Mage', role: 'Ranged', main: undefined, locked: undefined },
    ])
  })

  it('warns about a roster entry with no surname, which matches no game character', () => {
    const { warnings } = buildNight(base())
    assert.ok(warnings.some((warning) => warning.startsWith('Zoë has no surname')))
  })

  it('warns once, with the count, about entries of one name with no surname', () => {
    const input = base()
    const extra = ['PlayerZoeBBBBBBBBBB5', 'PlayerZoeCCCCCCCCCC6'].map((id) => ({ id, name: 'Zoë', className: 'Mage', role: 'Ranged' as const }))
    const { warnings } = buildNight({ ...input, roster: [...input.roster, ...extra, { id: 'PlayerZoeDDDDDDDDDD7', name: 'Zoë', surname: 'Ashfall', className: 'Mage', role: 'Ranged' as const }] })
    const surnames = warnings.filter((warning) => warning.includes('no surname'))
    assert.deepEqual(surnames, ['3 characters named Zoë have no surname, so the addon matches none of them to a game character.'])
  })

  it('sends only the priorities of the phase that are not hidden', () => {
    assert.deepEqual(buildNight(base()).model.priorities.map((p) => p.id), ['pr-blade', 'pr-cloak', 'pr-typed'])
    assert.deepEqual(buildNight({ ...base(), phase: 0 }).model.priorities.map((p) => p.id), ['pr-old'])
  })

  it('narrows by zone, keeping priorities that have no zone', () => {
    assert.deepEqual(buildNight({ ...base(), zones: [992] }).model.priorities.map((p) => p.id), ['pr-cloak', 'pr-typed'])
  })

  it('says what the copy covers: the whole phase, or the zones it was narrowed to, sorted', () => {
    assert.deepEqual(buildNight(base()).model.scope, {})
    assert.deepEqual(buildNight({ ...base(), zones: [993, 991, 0] }).model.scope, { zones: [991, 993] })
  })

  it("sends each priority's revision, and none for one from before the Log or with a revision the addon would refuse", () => {
    const priorities = [{ ...blade, rev: 4 }, { ...cloak, rev: 0 }, priority('pr-typed', 'Typed Ring', ['Orrin'], undefined, { rev: 2.5 })]
    assert.deepEqual(buildNight({ ...base(), priorities }).model.priorities.map((p) => p.rev), [4, undefined, undefined])
  })

  it('writes character lines, name-only lines and notes, with the awarded marks', () => {
    const { model } = buildNight(base())
    const [first, second, third] = model.priorities
    assert.deepEqual(first, {
      id: 'pr-blade', rev: undefined, item: 'Blade of Testing', itemId: 900001, encounter: 'Test Hold · Grimjaw', npcId: 990001, zoneId: 991, note: 'Tanks "first", then |DPS|',
      lines: [{ k: 1, awarded: true, awardedAt: '2026-12-02' }, { k: 2, awarded: undefined }, { text: 'any warlock', done: undefined }, { k: 1, awarded: undefined }, { text: 'done note', done: true }],
    })
    // A name the roster has becomes its character; one it does not have stays a name.
    assert.deepEqual(second?.lines, [{ k: 3, awarded: undefined }, { name: 'Garrick Vole', awarded: undefined }, { k: 4, awarded: undefined }])
    assert.equal(third?.encounter, undefined)
    assert.equal(third?.note, undefined)
  })

  it('marks as the award dialog does: two awards mark both listings, a removed one and an alt\'s award mark nothing', () => {
    const twice = buildNight({ ...base(), awards: [award('PlayerTessAAAAAAAAA1', 'Tess'), award('PlayerTessAAAAAAAAA1', 'Tess', { id: 'a2', awardedAt: '2026-12-09' })] })
    assert.deepEqual(twice.model.priorities[0]?.lines.filter((line) => 'k' in line).map((line) => 'awarded' in line && line.awarded === true), [true, false, true])
    const removed = buildNight({ ...base(), awards: [award('PlayerTessAAAAAAAAA1', 'Tess', { status: 'removed' })] })
    assert.ok(removed.model.priorities[0]?.lines.every((line) => !('awarded' in line) || line.awarded === undefined))
    const alt = buildNight({ ...base(), awards: [award('PlayerOrrinAltAAAAA3', 'Quill')] })
    assert.ok(alt.model.priorities[0]?.lines.every((line) => !('awarded' in line) || line.awarded === undefined))
  })

  it('marks a name-only line from an award to that name, and counts an award made in an earlier phase on a carried-over priority', () => {
    const named = buildNight({ ...base(), awards: [{ item: 'Cloak of Commas', recipient: 'Garrick Vole', phaseNo: 1 }] })
    assert.deepEqual(named.model.priorities[1]?.lines[1], { name: 'Garrick Vole', awarded: true })
    const carried = { ...base(), priorities: [priority('pr-blade-0', 'Blade of Testing', ['Tess'], ['PlayerTessAAAAAAAAA1'], { phaseNo: 0, hidden: true }), { ...blade, carriedFrom: 'pr-blade-0' }], awards: [award('PlayerTessAAAAAAAAA1', 'Tess', { priorityId: 'pr-blade-0', phaseNo: 0 })] }
    assert.deepEqual(buildNight(carried).model.priorities[0]?.lines[0], { k: 1, awarded: true, awardedAt: '2026-12-02' })
  })

  it('writes on each received line the date of the award it stands on (draft 8), and on no other line', () => {
    const { model } = buildNight({ ...base(), awards: [award('PlayerTessAAAAAAAAA1', 'Tess', { awardedAt: '2026-11-28' }), { item: 'Cloak of Commas', recipient: 'Garrick Vole', awardedAt: '2025-12-03', phaseNo: 1 }] })
    assert.deepEqual(model.priorities[0]?.lines[0], { k: 1, awarded: true, awardedAt: '2026-11-28' })
    assert.deepEqual(model.priorities[1]?.lines[1], { name: 'Garrick Vole', awarded: true, awardedAt: '2025-12-03' })
    const dated = model.priorities.flatMap((priority) => priority.lines).filter((line) => 'awardedAt' in line)
    assert.equal(dated.length, 2)
    const result = copyForAddon({ ...base(), awards: [award('PlayerTessAAAAAAAAA1', 'Tess', { awardedAt: '2026-11-28' })] })
    assert.ok(result.ok && result.text.includes('"lines":[{"k":1,"awarded":true,"awardedAt":"2026-11-28"},{"k":2},'))
  })

  it('writes no date when the award has none or one that is not a day on the calendar; the line stays awarded', () => {
    for (const awardedAt of [undefined, '', '2026-02-30', '2026-13-01', '2026-12-2', '12/02/2026', ' 2026-12-02', '2026-12-02T20:00', 20261202, null]) {
      const { model } = buildNight({ ...base(), awards: [award('PlayerTessAAAAAAAAA1', 'Tess', { awardedAt })] })
      assert.deepEqual(model.priorities[0]?.lines[0], { k: 1, awarded: true }, `awardedAt ${JSON.stringify(awardedAt)}`)
    }
    // a leap day is a day on the calendar
    assert.deepEqual(buildNight({ ...base(), awards: [award('PlayerTessAAAAAAAAA1', 'Tess', { awardedAt: '2024-02-29' })] }).model.priorities[0]?.lines[0], { k: 1, awarded: true, awardedAt: '2024-02-29' })
  })

  it("dates each received line from its own award: a player listed twice and received once has the date on the first listing only", () => {
    // Tess is lines 1 and 4 of the blade, Orrin line 2: each received line gets the date of the award it stands on, never another player's
    const once = buildNight({ ...base(), awards: [award('PlayerOrrinAAAAAAAA2', 'Orrin', { id: 'a-orrin', awardedAt: '2026-11-25' }), award('PlayerTessAAAAAAAAA1', 'Tess', { awardedAt: '2026-12-09' })] })
    assert.deepEqual(once.model.priorities[0]?.lines.filter((line) => 'k' in line), [{ k: 1, awarded: true, awardedAt: '2026-12-09' }, { k: 2, awarded: true, awardedAt: '2026-11-25' }, { k: 1, awarded: undefined }])
    // received twice: the oldest award is the first listing's, whatever order the awards come in
    const twice = buildNight({ ...base(), awards: [award('PlayerTessAAAAAAAAA1', 'Tess', { id: 'a-late', awardedAt: '2026-12-09' }), award('PlayerTessAAAAAAAAA1', 'Tess', { id: 'a-early', awardedAt: '2026-11-25' })] })
    assert.deepEqual(twice.model.priorities[0]?.lines.filter((line) => 'k' in line && line.k === 1), [{ k: 1, awarded: true, awardedAt: '2026-11-25' }, { k: 1, awarded: true, awardedAt: '2026-12-09' }])
  })

  it('gives a removed award no date: the line takes the date of an award that still counts, or stays open', () => {
    const removed = award('PlayerTessAAAAAAAAA1', 'Tess', { id: 'a-removed', awardedAt: '2026-11-25', status: 'removed' })
    const replaced = buildNight({ ...base(), awards: [removed, award('PlayerTessAAAAAAAAA1', 'Tess', { id: 'a-again', awardedAt: '2026-12-09' })] })
    assert.deepEqual(replaced.model.priorities[0]?.lines[0], { k: 1, awarded: true, awardedAt: '2026-12-09' })
    assert.deepEqual(replaced.model.priorities[0]?.lines[3], { k: 1, awarded: undefined })
    assert.deepEqual(buildNight({ ...base(), awards: [removed] }).model.priorities[0]?.lines[0], { k: 1, awarded: undefined })
  })

  it('turns a line whose character left the roster into a name-only line with its stored name', () => {
    const gone = priority('pr-gone', 'Gone Belt', ['Hesper Quillon'], ['PlayerGoneAAAAAAAAA9'])
    assert.deepEqual(buildNight({ ...base(), priorities: [gone] }).model.priorities[0]?.lines, [{ name: 'Hesper Quillon', awarded: undefined }])
  })

  it('leaves out a note with no text, which would make the addon skip the priority', () => {
    const blank = priority('pr-blank', 'Blank Note Bracers', ['Tess', '  '], ['PlayerTessAAAAAAAAA1', ''])
    assert.deepEqual(buildNight({ ...base(), priorities: [blank] }).model.priorities[0]?.lines, [{ k: 1, awarded: undefined }])
  })

  it('lists the addon awards of the phase, removed ones included, once each at their highest revision', () => {
    const addon = (sourceId: string, sourceRev: number, extra: Record<string, unknown> = {}) => ({ id: `addon-${sourceId}-${sourceRev}`, priorityId: '', item: 'Cloak of Commas', recipient: 'Quill', recipientId: 'PlayerOrrinAltAAAAA3', phaseNo: 1, sourceKind: 'addon', sourceId, sourceRev, ...extra })
    const { model, warnings } = buildNight({ ...base(), awards: [addon('s-tpt2u0-q4tz-1', 1796866530), addon('s-tpt2u0-q4tz-2', 1796866600, { status: 'removed' }), addon('s-tpt2u0-q4tz-1', 1796866900), addon('s-old-1', 5, { phaseNo: 0 }), { ...award('PlayerTessAAAAAAAAA1', 'Tess'), sourceKind: 'sheet', sourceId: 'sheet-1' }, addon('bad id', 3)] })
    assert.deepEqual(model.known, [{ id: 's-tpt2u0-q4tz-1', rev: 1796866900 }, { id: 's-tpt2u0-q4tz-2', rev: 1796866600 }])
    assert.ok(warnings.some((warning) => warning.includes('no usable source id')))
    assert.equal(buildNight(base()).model.known, undefined)
  })

  it('names the bosses of the zones the priorities are in', () => {
    assert.deepEqual(buildNight(base()).model.bosses, [{ npcId: 990001, name: 'Grimjaw', zoneId: 991 }, { npcId: 990002, name: 'Second Boss', zoneId: 991 }])
    assert.equal(buildNight({ ...base(), tables: [] }).model.bosses, undefined)
  })

  it('names the zones of the priorities and bosses that the drop tables name, and no other', () => {
    // 991 is in the tables; 992 (the cloak's) is not; 993 is in the tables but no priority is in it
    assert.deepEqual(buildNight(base()).model.zones, [{ zoneId: 991, name: 'Test Hold' }])
    assert.equal(buildNight({ ...base(), tables: [] }).model.zones, undefined)
    assert.equal(buildNight({ ...base(), tables: base().tables?.map((table) => ({ zoneId: table.zoneId, sources: table.sources })) }).model.zones, undefined)
    // narrowed to zone 992, which the tables cannot name: no entry, and no field
    assert.equal(buildNight({ ...base(), zones: [992] }).model.zones, undefined)
  })

  it('lists the zone names A to Z, the first table of a zone winning, trimmed and cut to 80 code points without splitting a character', () => {
    const cloakIn993 = { ...cloak, zoneId: 993 }
    const long = `${'Z'.repeat(79)}\u{1F409}\u{1F409}`
    const zones = buildNight({
      ...base(),
      priorities: [blade, cloakIn993, priority('pr-far', 'Far Boots', ['Tess'], undefined, { zoneId: 994 }), priority('pr-nul', 'Nul Gloves', ['Tess'], undefined, { zoneId: 995 })],
      tables: [
        { zoneId: 993, name: '  Amber Test Vault ', sources: [] },
        { zoneId: 991, name: long, sources: [] },
        { zoneId: 993, name: 'A Later Table', sources: [] },
        { zoneId: 994, name: '   ', sources: [] },
        { zoneId: 995, name: 'Nul\u0000Keep', sources: [] },
      ],
    }).model.zones
    assert.deepEqual(zones, [{ zoneId: 993, name: 'Amber Test Vault' }, { zoneId: 991, name: `${'Z'.repeat(79)}\u{1F409}` }])
    assert.equal([...(zones?.[1]?.name ?? '')].length, 80)
  })

  it('names the raid, and leaves out one the addon could not read', () => {
    assert.deepEqual(buildNight(base()).model.raid, { id: 'raid-1209', date: '2026-12-09', name: 'Wednesday Test Night', size: 20 })
    const bad = buildNight({ ...base(), raid: { id: 'raid.1209', date: '2026-12-09', name: 'Dotted', size: 20 } })
    assert.equal(bad.model.raid, undefined)
    assert.ok(bad.warnings.some((warning) => warning.includes('names no raid')))
    assert.equal(buildNight({ ...base(), raid: undefined }).model.raid, undefined)
  })

  it('warns about texts over the spec\'s limits, counted in code points', () => {
    const long = priority('pr-long', 'Long Note Shield', [], [], { councilNote: '\u{1F409}'.repeat(500) })
    assert.deepEqual(buildNight({ ...base(), priorities: [long] }).warnings.filter((w) => w.includes('council note')), [])
    const longer = priority('pr-long', 'Long Note Shield', [], [], { councilNote: 'é'.repeat(501) })
    assert.ok(buildNight({ ...base(), priorities: [longer] }).warnings.some((w) => w.includes('council note is longer than 500')))
    const name = buildNight({ ...base(), roster: [{ ...roster[0]!, name: 'N'.repeat(61) }] })
    assert.ok(name.warnings.some((w) => w.includes('name is longer than 60')))
    const lines = priority('pr-many', 'Many Lines Ring', Array(61).fill('Tess'), Array(61).fill('PlayerTessAAAAAAAAA1'))
    assert.ok(buildNight({ ...base(), priorities: [lines] }).warnings.some((w) => w.includes('more than 60 lines')))
  })
})

describe('copyForAddon', () => {
  it('makes a night string in printable ASCII without |, with names and notes that hold quotes, backslashes and accents', () => {
    const input = { ...base(), roster: [...roster, { id: 'PlayerOddAAAAAAAAAA5', name: 'O"Brae\\n', surname: 'Ærinwald|x', className: 'Druid' }] }
    const result = copyForAddon(input)
    assert.equal(result.ok, true)
    if (!result.ok) return
    assert.match(result.text, /^IM1:night:j:\d+:\{.*\}:[0-9a-f]{8}$/)
    assert.match(result.text, /^[\x20-\x7b\x7d\x7e]*$/)
    const payload = result.text.slice(result.text.indexOf('{'), result.text.lastIndexOf(':'))
    assert.deepEqual(JSON.parse(payload).roster[4], { k: 5, id: 'PlayerOddAAAAAAAAAA5', name: 'O"Brae\\n', surname: 'Ærinwald|x', class: 'Druid' })
    assert.equal(JSON.parse(payload).priorities[0].note, 'Tanks "first", then |DPS|')
    assert.deepEqual(JSON.parse(payload).zones, [{ zoneId: 991, name: 'Test Hold' }])
    assert.ok(result.text.includes('"zoneId":991}],"zones":[{"zoneId":991,"name":"Test Hold"}],"priorities":['))
  })

  it('makes an empty night when the phase has no priorities and there is no roster', () => {
    const result = copyForAddon({ id: 'n-empty00001', at: 1796862600, by: 'RaidDesk/2026.12.09', phase: 0, roster: [], priorities: [], awards: [] })
    assert.equal(result.ok && result.text, 'IM1:night:j:124:{"schema":1,"id":"n-empty00001","at":1796862600,"by":"RaidDesk/2026.12.09","phase":0,"scope":{},"roster":[],"priorities":[]}:de57cbab')
  })

  it('refuses a string over 100,000 characters and asks to narrow the zones', () => {
    const many = Array.from({ length: 400 }, (_, index) => priority(`pr-${index}`, `Item ${index} of a Long Night`, Array(8).fill('Tess'), Array(8).fill('PlayerTessAAAAAAAAA1'), { councilNote: 'x'.repeat(200) }))
    const result = copyForAddon({ ...base(), priorities: many })
    assert.equal(result.ok, false)
    assert.ok(!result.ok && result.error.includes('Narrow the zones'))
    assert.ok(!result.ok && result.error.includes(NIGHT_STRING_MAX.toLocaleString('en-US')))
  })

  it('checks the 100,000-character limit on the string with its received dates in it', () => {
    // 30 priorities of 8 lines, each line Tess's and received: 240 dates. Council notes (over their limit: only a warning) fill the string to just
    // under the limit without the dates.
    const priorities = Array.from({ length: 30 }, (_, index) => priority(`pr-${index}`, `Item ${index}`, Array(8).fill('Tess'), Array(8).fill('PlayerTessAAAAAAAAA1')))
    const awards = (awardedAt: string) => priorities.flatMap((p) => Array.from({ length: 8 }, (_, n) => award('PlayerTessAAAAAAAAA1', 'Tess', { id: `a-${p.id}-${n}`, priorityId: p.id, item: p.item, awardedAt })))
    const night = (awardedAt: string, notes: string[]) => ({ ...base(), priorities: priorities.map((p, index) => ({ ...p, councilNote: notes[index] ?? '' })), awards: awards(awardedAt) })
    const bare = copyForAddon(night('not a date', []))
    assert.ok(bare.ok)
    let room = NIGHT_STRING_MAX - 100 - bare.text.length - priorities.length * ',"note":""'.length
    const notes = priorities.map(() => { const take = Math.min(room, 4000); room -= take; return 'x'.repeat(take) })
    assert.equal(room, 0)
    const undated = copyForAddon(night('not a date', notes))
    assert.ok(undated.ok && undated.text.length > NIGHT_STRING_MAX - 200 && undated.text.length <= NIGHT_STRING_MAX)
    const dated = copyForAddon(night('2026-12-02', notes))
    assert.equal(dated.ok, false)
    assert.ok(!dated.ok && dated.error.includes('Narrow the zones'))
  })

  it('refuses a night id, producer or phase the addon would refuse as a whole', () => {
    assert.equal(copyForAddon({ ...base(), id: 'n.bad' }).ok, false)
    assert.equal(copyForAddon({ ...base(), by: '   ' }).ok, false)
    assert.equal(copyForAddon({ ...base(), by: 'R'.repeat(61) }).ok, false)
    assert.equal(copyForAddon({ ...base(), phase: -1 }).ok, false)
    assert.equal(copyForAddon({ ...base(), at: 1.5 }).ok, false)
  })
})

describe('newNightId', () => {
  it('makes a valid id, new each time', () => {
    const one = newNightId()
    assert.match(one, /^n-[A-Za-z0-9]{12}$/)
    assert.notEqual(newNightId(), one)
    assert.equal(newNightId((bytes) => bytes.fill(0)), 'n-aaaaaaaaaaaa')
  })
})
