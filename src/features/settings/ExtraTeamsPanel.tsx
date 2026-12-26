import { useState, type FormEvent } from 'react'
import { addRaidTeam, type RaidSize } from '../../guildApi'
import type { TabContext } from '../../shared/tabs/types'
import { ColorSelect } from '../../shared/ui/ColorSelect'

export function ExtraTeamsPanel({ ctx }: { ctx: TabContext }) {
  const [size, setSize] = useState<RaidSize>(10)
  const [name, setName] = useState('')
  const [color, setColor] = useState('#805ad5')
  const count = (size === 10 ? 4 : size === 20 ? 2 : 1) + ctx.data.extraTeams.filter((team) => team.size === size).length
  const disabled = ctx.feedback.busy || ctx.identity.isPreviewing || !ctx.identity.canEditRoster
  async function create(event: FormEvent) {
    event.preventDefault()
    if (disabled) return
    ctx.feedback.setBusy(true)
    try {
      await addRaidTeam(size, name, color)
      setName('')
      ctx.feedback.setMutationError('')
      ctx.feedback.setNotice('Raid team added to upcoming scheduled rosters. Existing placements are unchanged.')
    } catch (error) {
      ctx.feedback.setMutationError(error instanceof Error ? error.message : 'Could not add the raid team.')
    } finally {
      ctx.feedback.setBusy(false)
    }
  }
  if (ctx.data.dataError) return <p role="alert">Could not load raid teams: {ctx.data.dataError}</p>
  if (!ctx.data.raidPlanningLoaded) return <p role="status">Loading raid teams...</p>
  return <section className="settings-section">
    <header><h3>Additional raid teams</h3><p>Create up to 10 teams per size, including the existing teams. New teams are added to upcoming scheduled rosters without changing existing placements. Teams cannot be deleted.</p></header>
    <form className="settings-team-group" onSubmit={create}>
      <label className="settings-field">Raid size<select value={size} onChange={(event) => setSize(Number(event.target.value) as RaidSize)} disabled={disabled}>{([10, 20, 40] as const).map((value) => <option key={value} value={value}>{value} players</option>)}</select></label>
      <label className="settings-field">New team name<input value={name} onChange={(event) => setName(event.target.value)} maxLength={40} disabled={disabled} /></label>
      <div className="settings-field"><span>Team color</span><ColorSelect label="New team color" value={color} onChange={setColor} disabled={disabled} /></div>
      <p>{count} of 10 {size}-player teams</p>
      <button className="button button-primary" disabled={disabled || !name.trim() || count >= 10}>Add raid team</button>
    </form>
  </section>
}
