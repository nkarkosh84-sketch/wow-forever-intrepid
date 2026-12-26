import { ChevronsDownUp, ChevronsUpDown, ClipboardCopy } from 'lucide-react'
import { makeWho } from '../../shared/game/candidates'
import { localDateKey } from '../../shared/lib/dates'
import type { TabContext } from '../../shared/tabs/types'
import { bossCollapseKey, collapseScope, dungeonCollapseKey } from './collapse'
import { setGroupsClosed, useClosedGroups } from './collapsedGroups'
import { CopyForAddonModal } from './CopyForAddonModal'
import { filterOptions, visiblePriorities } from './filters'
import { encounterOptions, groupPriorities } from './groupPriorities'
import { clearPriorityFilters, filtersActive, setPriorityFilters, usePriorityFilters } from './priorityFilters'
import { slotChoices } from './slots'
import { useBossOrder } from './useDropTables'
import { usePhaseView } from './usePhaseView'
import { useSlotOf } from './useSlotOf'
import './LootFilters.css'

// The indent of a boss under its dungeon in the encounter list.
const indent = '\u00a0\u00a0\u00a0\u00a0'

export function PrioritiesToolbar({ ctx }: { ctx: TabContext }) {
  const filters = usePriorityFilters()
  const { view, priorities, canAward, lookup } = usePhaseView(ctx)
  const slotOf = useSlotOf()
  const bossOrder = useBossOrder(ctx.data.lootTables, view.no)
  const who = makeWho(ctx.data.roster)
  const options = filterOptions(priorities, filters, who)
  // Each dungeon, then its bosses below it. The current choice is always offered, so it can be cleared if its priorities are gone.
  const encounters = encounterOptions(priorities, bossOrder)
  if (filters.encounter && !encounters.some((option) => option.value === filters.encounter)) encounters.push({ value: filters.encounter, label: filters.encounter.slice(2).replace('|', ' \u00b7 '), level: 0 })
  // Collapse all closes every boss, so the dungeons stay open and list their bosses' names; Expand all opens every dungeon and boss (UX-012).
  // Both act on the headings on screen (the list as it is searched and filtered now, collapsedGroups.ts). A button with nothing to do says so
  // with aria-disabled rather than disabled, so the keyboard focus stays on it after it is used.
  const scope = collapseScope(ctx.query, filters)
  const closed = useClosedGroups(scope)
  const groups = groupPriorities(visiblePriorities(priorities, ctx.data.awards, ctx.query, filters, slotOf, lookup, who))
  const bossKeys = groups.flatMap((group) => group.bosses.map((boss) => bossCollapseKey(boss.key)))
  const allKeys = [...groups.map((group) => dungeonCollapseKey(group.key)), ...bossKeys]
  const allClosed = bossKeys.every((key) => closed.has(key))
  const noneClosed = !allKeys.some((key) => closed.has(key))
  // Copy for addon (ADDON-002) shows on the same terms as Record loot (canAward: a Guild or Raid Leader looking at the current phase; the VIEW AS
  // preview takes the role away). It only hides the control: the dialog reads what is already loaded and writes nothing but the clipboard.
  function openCopyForAddon() {
    const today = localDateKey(new Date())
    ctx.openModal(({ close, live }) => <CopyForAddonModal phase={view} today={today} close={close} live={live} />)
  }
  return <div className="loot-filters">
    <div className="segmented-control" role="group" aria-label="Loot list view">
      <button className={filters.hideCompleted ? 'segment' : 'segment selected'} onClick={() => setPriorityFilters({ hideCompleted: false })} aria-pressed={!filters.hideCompleted}>All items</button>
      <button className={filters.hideCompleted ? 'segment selected' : 'segment'} onClick={() => setPriorityFilters({ hideCompleted: true })} aria-pressed={filters.hideCompleted}>Hide completed & unassigned</button>
    </div>
    <div className="segmented-control" role="group" aria-label="Loot list layout">
      <button className={filters.grouped ? 'segment selected' : 'segment'} onClick={() => setPriorityFilters({ grouped: true })} aria-pressed={filters.grouped}>By boss</button>
      <button className={filters.grouped ? 'segment' : 'segment selected'} onClick={() => setPriorityFilters({ grouped: false })} aria-pressed={!filters.grouped}>One list</button>
    </div>
    {filters.grouped && groups.length > 0 && <div className="segmented-control loot-collapse" role="group" aria-label="Collapse or expand the bosses">
      <button type="button" className="segment" onClick={() => { if (!allClosed) setGroupsClosed(scope, bossKeys, true) }} aria-disabled={allClosed}><ChevronsDownUp size={12} aria-hidden="true" /> Collapse all</button>
      <button type="button" className="segment" onClick={() => { if (!noneClosed) setGroupsClosed(scope, allKeys, false) }} aria-disabled={noneClosed}><ChevronsUpDown size={12} aria-hidden="true" /> Expand all</button>
    </div>}
    <select className="loot-filter-select" aria-label="Filter by dungeon or boss" value={filters.encounter} onChange={(event) => setPriorityFilters({ encounter: event.target.value })}>
      <option value="">All encounters</option>
      {encounters.map((option) => <option key={option.value} value={option.value}>{option.level === 1 ? indent : ''}{option.label}</option>)}
    </select>
    <select className="loot-filter-select" aria-label="Filter by item slot" value={filters.slot} onChange={(event) => setPriorityFilters({ slot: event.target.value })}>
      <option value="">All slots</option>
      {slotChoices.map((slot) => <option key={slot} value={slot}>{slot}</option>)}
    </select>
    <select className="loot-filter-select" aria-label="Filter by player" value={filters.player} onChange={(event) => setPriorityFilters({ player: event.target.value })}>
      <option value="">All players</option>
      {options.players.map((player) => <option key={player.key} value={player.key}>{player.name}</option>)}
    </select>
    {filtersActive(filters) && <button className="loot-filter-clear" onClick={clearPriorityFilters}>Clear filters</button>}
    {canAward && <button type="button" className="button button-secondary loot-filter-copy" onClick={openCopyForAddon}><ClipboardCopy size={14} /> Copy for addon</button>}
  </div>
}
