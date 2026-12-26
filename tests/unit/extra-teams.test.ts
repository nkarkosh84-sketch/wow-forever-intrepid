import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { isTeamKey, readExtraTeams } from '../../src/shared/game/extraTeams.ts'
import { defaultGuildSettings } from '../../src/shared/game/settings.ts'
import { standingTeamOptions, standingTeamSize } from '../../src/shared/game/teams.ts'

describe('extra team client model', () => {
  const teams = [
    { key: `custom-10-${'a'.repeat(32)}`, size: 10, name: 'Fifth', color: '#aabbcc' },
    { key: `custom-20-${'b'.repeat(32)}`, size: 20, name: 'Third', color: '#123456' },
    { key: `custom-40-${'c'.repeat(32)}`, size: 40, name: 'Second', color: '#654321' },
  ]
  test('supports each size with stable identity and chosen color', () => {
    const extra = readExtraTeams(teams)
    for (const team of extra) {
      const options = standingTeamOptions(team.size, defaultGuildSettings.teamNames, defaultGuildSettings.groupNames, extra)
      assert.equal(options.at(-1)?.key, team.key)
      assert.equal(options.at(-1)?.color, team.color)
      assert.equal(standingTeamSize(team.key), team.size)
      assert.ok(isTeamKey(team.key, team.size))
    }
  })
  test('rejects malformed definitions, duplicate keys and more than ten teams', () => {
    assert.throws(() => readExtraTeams(null))
    assert.throws(() => readExtraTeams(new Array(1)))
    assert.throws(() => readExtraTeams([teams[0], teams[0]]))
    assert.throws(() => readExtraTeams([{ ...teams[0], size: 20 }]))
    assert.throws(() => readExtraTeams([{ ...teams[0], color: 'red' }]))
    assert.throws(() => readExtraTeams(Array.from({ length: 7 }, (_, index) => ({ ...teams[0], key: `custom-10-${index.toString(16).padStart(32, '0')}` }))))
  })
})
