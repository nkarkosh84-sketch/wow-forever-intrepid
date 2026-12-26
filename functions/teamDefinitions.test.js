import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { MAX_TEAMS_PER_SIZE, readExtraTeams, standingDefinitions } from './teamDefinitions.js'

const team = (size, number, overrides = {}) => ({
  key: `custom-${size}-${number.toString(16).padStart(32, '0')}`,
  size,
  name: `Team ${number}`,
  color: '#Ab12ef',
  ...overrides,
})

describe('extra standing team definitions', () => {
  test('preserves the existing fixed teams and accepts absent extra definitions', () => {
    assert.deepEqual(standingDefinitions.map(({ size, teams }) => [size, teams]), [
      [10, ['blue', 'yellow', 'red', 'white']], [20, ['green', 'pink']], [40, ['brown']],
    ])
    assert.deepEqual(readExtraTeams(undefined), [])
  })

  test('reads a valid team at each size without changing its identity or color', () => {
    const entries = [team(10, 1), team(20, 2), team(40, 3)]
    assert.deepEqual(readExtraTeams(entries), entries)
    assert.notEqual(readExtraTeams(entries)[0], entries[0])
  })

  for (const [size, existing] of [[10, 4], [20, 2], [40, 1]]) {
    test(`counts existing ${size}-player teams toward the limit`, () => {
      const entries = Array.from({ length: MAX_TEAMS_PER_SIZE - existing }, (_, index) => team(size, index))
      assert.equal(readExtraTeams(entries).length + existing, MAX_TEAMS_PER_SIZE)
      assert.throws(() => readExtraTeams([...entries, team(size, entries.length)]), /exceed the limit/)
    })
  }

  test('rejects malformed, duplicate, reserved, and size-mismatched identifiers', () => {
    const original = team(10, 1)
    for (const entry of [
      team(10, 2, { key: 'blue' }),
      team(10, 2, { key: 'custom-10-NOT-HEX' }),
      team(10, 2, { key: `custom-20-${'a'.repeat(32)}` }),
      team(10, 2, { size: 30 }),
    ]) assert.throws(() => readExtraTeams([entry]), /invalid or duplicate key/)
    assert.throws(() => readExtraTeams([original, original]), /invalid or duplicate key/)
  })

  test('rejects blank, untrimmed and overlong names and malformed colors', () => {
    for (const name of ['', ' ', ' Team', 'Team ', 'x'.repeat(41), null]) {
      assert.throws(() => readExtraTeams([team(10, 1, { name })]), /name must be trimmed/)
    }
    assert.equal(readExtraTeams([team(10, 1, { name: 'x'.repeat(40) })])[0].name.length, 40)
    for (const color of ['red', '#123', '#12345678', '#gggggg', null]) {
      assert.throws(() => readExtraTeams([team(10, 1, { color })]), /six-digit hex/)
    }
  })

  test('rejects unknown, missing and malformed fields rather than discarding them', () => {
    assert.throws(() => readExtraTeams(null), /must be an array/)
    assert.throws(() => readExtraTeams([null]), /invalid fields/)
    assert.throws(() => readExtraTeams(new Array(1)), /invalid fields/)
    assert.throws(() => readExtraTeams([team(10, 1, { extra: true })]), /invalid fields/)
    const { color: ignored, ...missing } = team(10, 1)
    assert.equal(ignored, '#Ab12ef')
    assert.throws(() => readExtraTeams([missing]), /invalid fields/)
  })
})
