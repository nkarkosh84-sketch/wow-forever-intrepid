import { useRef, useState, type FormEvent } from 'react'
import { editRaidTeam, saveGuildSettings, type CouncilStatus, type GuildSettings, type FixedRaidGroup, type StatusTone, type FixedTenManTeam } from '../../guildApi'
import { SETTINGS_LABEL_MAX, councilStatuses, defaultGuildSettings, statusTones } from '../../shared/game/settings'
import { group40, groups20, tenManTeams } from '../../shared/game/teams'
import type { TabContext } from '../../shared/tabs/types'
import { PhasesPanel } from './PhasesPanel'
import { ZoneImagesPanel } from './ZoneImagesPanel'
import { ZonesPanel } from './ZonesPanel'
import { RaidAbsenceSync } from './RaidAbsenceSync'
import { ExtraTeamsPanel } from './ExtraTeamsPanel'
import '../../shared/ui/spacing.css'
import './SettingsTab.css'

const allGroups = [...groups20, group40]

const sameSettings = (a: GuildSettings, b: GuildSettings) => JSON.stringify(a) === JSON.stringify(b)

function trimmed(settings: GuildSettings): GuildSettings {
  return {
    ...settings,
    currentPhase: settings.currentPhase.trim(),
    nextPhase: settings.nextPhase.trim(),
    currentStatusLabel: settings.currentStatusLabel.trim(),
    nextStatusLabel: settings.nextStatusLabel.trim(),
    teamNames: Object.fromEntries(tenManTeams.map((team) => [team.key, settings.teamNames[team.key].trim()])) as Record<FixedTenManTeam, string>,
    groupNames: Object.fromEntries(allGroups.map((group) => [group.key, settings.groupNames[group.key].trim()])) as Record<FixedRaidGroup, string>,
  }
}

function hasBlank(settings: GuildSettings) {
  return [settings.currentPhase, settings.nextPhase, settings.currentStatusLabel, settings.nextStatusLabel, ...tenManTeams.map((team) => settings.teamNames[team.key]), ...allGroups.map((group) => settings.groupNames[group.key])].some((value) => !value)
}

export function SettingsTab({ ctx }: { ctx: TabContext }) {
  const saved = ctx.data.settings
  // Restart the draft from what is stored whenever the stored settings change (after a save, or an edit by another leader).
  return <><SettingsForm key={JSON.stringify(saved)} saved={saved} ctx={ctx} /><ExtraTeamsPanel ctx={ctx} /><PhasesPanel ctx={ctx} /><ZonesPanel ctx={ctx} /><ZoneImagesPanel ctx={ctx} /><RaidAbsenceSync ctx={ctx} /></>
}

function SettingsForm({ saved, ctx }: { saved: GuildSettings; ctx: TabContext }) {
  const { busy, setBusy, setMutationError, setNotice } = ctx.feedback
  const [draft, setDraft] = useState<GuildSettings>(saved)
  const [extraNames, setExtraNames] = useState<Record<string, string>>({})
  const saving = useRef(false)
  const extraDrafts = ctx.data.extraTeams.map((team) => ({ ...team, name: (extraNames[team.key] ?? team.name).trim() }))
  const changedTeams = extraDrafts.filter((team) => team.name !== ctx.data.extraTeams.find((savedTeam) => savedTeam.key === team.key)?.name)
  const disabled = busy || ctx.identity.isPreviewing || !ctx.identity.canEditRoster
  const teamsUnavailable = !ctx.data.raidPlanningLoaded || !!ctx.data.dataError
  const cleaned = trimmed(draft)
  const blank = hasBlank(cleaned) || extraDrafts.some((team) => !team.name)
  const generalChanged = !sameSettings(cleaned, saved)
  const changed = generalChanged || changedTeams.length > 0
  const set = <K extends keyof GuildSettings>(key: K, value: GuildSettings[K]) => setDraft((current) => ({ ...current, [key]: value }))

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (disabled || teamsUnavailable || blank || !changed || saving.current) return
    saving.current = true
    setBusy(true)
    setNotice('')
    try {
      for (const team of changedTeams) await editRaidTeam(team.key, team.name, team.color)
      if (generalChanged) await saveGuildSettings(cleaned)
      setMutationError('')
      setNotice('Settings saved.')
    } catch (error) {
      setMutationError(`Could not save all settings. Some changes may already be saved; review the fields and retry. ${error instanceof Error ? error.message : 'Please try again.'}`)
    } finally {
      saving.current = false
      setBusy(false)
    }
  }

  const text = (label: string, key: 'currentPhase' | 'nextPhase' | 'currentStatusLabel' | 'nextStatusLabel') => (
    <label className="settings-field">{label}<input value={draft[key]} maxLength={SETTINGS_LABEL_MAX} onChange={(event) => set(key, event.target.value)} disabled={busy} /></label>
  )

  const tone = (label: string, key: 'currentStatusTone' | 'nextStatusTone') => (
    <label className="settings-field">{label}<select value={draft[key]} onChange={(event) => set(key, event.target.value as StatusTone)} disabled={busy}>{statusTones.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}</select></label>
  )

  const teamField = (key: string, fallbackName: string, value: string, onChange: (value: string) => void) => (
    <label className="settings-field settings-team-field" key={key}><span className={`team-color-mark mark-${key}`} aria-hidden="true" /><input aria-label={`${fallbackName} team name`} value={value} maxLength={SETTINGS_LABEL_MAX} onChange={(event) => onChange(event.target.value)} disabled={busy} /></label>
  )
  const extraTeams = (size: 10 | 20 | 40) => ctx.data.dataError
    ? <p role="alert">Could not load additional raid teams: {ctx.data.dataError}</p>
    : !ctx.data.raidPlanningLoaded
    ? <p role="status">Loading additional raid teams...</p>
    : ctx.data.extraTeams.filter((team) => team.size === size).map((team) => <label className="settings-field settings-team-field" key={team.key}>
      <span className="team-color-mark" style={{ background: team.color }} aria-hidden="true" />
      <input aria-label={`${team.name} team name`} value={extraNames[team.key] ?? team.name} maxLength={40} onChange={(event) => setExtraNames((current) => ({ ...current, [team.key]: event.target.value }))} disabled={disabled} />
    </label>)

  return <form className="settings-form" onSubmit={save}>
    <section className="settings-section">
      <header><h3>Phase</h3><p>Shown in the bottom left of the sidebar for every member. Each phase has its own status indicator beside it.</p></header>
      <div className="settings-grid">{text('Current phase', 'currentPhase')}{text('Current phase status label', 'currentStatusLabel')}{tone('Current phase indicator color', 'currentStatusTone')}</div>
      <div className="settings-grid">{text('Next phase', 'nextPhase')}{text('Next phase status label', 'nextStatusLabel')}{tone('Next phase indicator color', 'nextStatusTone')}</div>
    </section>
    <section className="settings-section">
      <header><h3>Council status</h3><p>Tells members whether loot priorities are still being discussed or are set. It is informational and does not block awards.</p></header>
      <div className="settings-choice" role="radiogroup" aria-label="Council status">
        {councilStatuses.map((status) => <label key={status.value} className={`settings-choice-option${draft.councilStatus === status.value ? ' is-selected' : ''}`}><input type="radio" name="council-status" value={status.value} checked={draft.councilStatus === status.value} onChange={() => set('councilStatus', status.value as CouncilStatus)} disabled={busy} /><strong>{status.label}</strong><small>{status.hint}</small></label>)}
      </div>
    </section>
    <section className="settings-section">
      <header><h3>Raid team names</h3><p>Rename the independent standing teams. Each size has its own assignments; 20- and 40-player teams do not combine smaller teams.</p></header>
      <div className="settings-team-group">
        <h4>10-player teams</h4>
        <div className="settings-grid settings-grid-four">{tenManTeams.map((team) => teamField(team.key, defaultGuildSettings.teamNames[team.key], draft.teamNames[team.key], (value) => setDraft((current) => ({ ...current, teamNames: { ...current.teamNames, [team.key]: value } }))))}</div>
        {extraTeams(10)}
      </div>
      <div className="settings-team-group">
        <h4>20-player teams</h4>
        <div className="settings-grid settings-grid-two">{groups20.map((group) => teamField(group.key, defaultGuildSettings.groupNames[group.key], draft.groupNames[group.key], (value) => setDraft((current) => ({ ...current, groupNames: { ...current.groupNames, [group.key]: value } }))))}</div>
        {extraTeams(20)}
      </div>
      <div className="settings-team-group">
        <h4>40-player teams</h4>
        <div className="settings-grid settings-grid-two">{teamField(group40.key, defaultGuildSettings.groupNames[group40.key], draft.groupNames[group40.key], (value) => setDraft((current) => ({ ...current, groupNames: { ...current.groupNames, [group40.key]: value } })))}</div>
        {extraTeams(40)}
      </div>
    </section>
    {blank && <p className="settings-error" role="alert">Every field needs a value.</p>}
    <div className="settings-actions">
      <button type="button" className="button button-secondary" onClick={() => { setDraft(saved); setExtraNames({}) }} disabled={disabled || !changed}>Reset</button>
      <button type="submit" className="button button-primary" disabled={disabled || teamsUnavailable || blank || !changed}>Save settings</button>
    </div>
  </form>
}
