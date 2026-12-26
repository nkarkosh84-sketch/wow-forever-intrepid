// Which dungeon and boss headings of Loot priorities are closed (UX-012). No imports, so Node can run it in the unit tests.
//
// A heading is known by the same text as the encounter filter's choices (groupPriorities.ts): "d:" and the dungeon's key for a dungeon, "b:" and the
// dungeon's and boss's keys for a boss. A heading is open unless its key is in the list. The list is kept in this browser only (collapsedGroups.ts).

/** The most keys kept: the oldest go first, so a dungeon renamed long ago does not stay in the browser for ever. */
export const COLLAPSED_MAX = 300

export const dungeonCollapseKey = (groupKey: string) => `d:${groupKey}`
export const bossCollapseKey = (groupKey: string) => `b:${groupKey}`

/** The keys saved in this browser, oldest first; none when the text is missing or is not a list of keys. */
export function readCollapsed(text: string | null): string[] {
  if (!text) return []
  let value: unknown
  try { value = JSON.parse(text) } catch { return [] }
  if (!Array.isArray(value)) return []
  const keys = value.filter((key): key is string => typeof key === 'string' && /^[db]:/.test(key) && key.length <= 400)
  return [...new Set(keys)].slice(-COLLAPSED_MAX)
}

/** The list with `keys` closed (newest last) or opened, keeping the newest COLLAPSED_MAX. Never changes the list it is given. */
export function withCollapsed(collapsed: readonly string[], keys: readonly string[], closed: boolean): string[] {
  const changed = new Set(keys)
  const rest = collapsed.filter((key) => !changed.has(key))
  return (closed ? [...rest, ...changed] : rest).slice(-COLLAPSED_MAX)
}

/**
 * What the list is searched or filtered by, as one text, or '' when it is neither. While it is not '', every heading starts open, so every match
 * shows; what is closed during it lasts until it changes, and the saved choice comes back when it is cleared. Hide completed & unassigned is a
 * way of looking at the list, not a search, so it keeps the saved choice.
 */
export function collapseScope(query: string, filters: { encounter: string; player: string; slot: string }): string {
  const text = query.toLowerCase()
  if (!text && !filters.encounter && !filters.player && !filters.slot) return ''
  return JSON.stringify([text, filters.encounter, filters.player, filters.slot])
}

/**
 * The store's state (collapsedGroups.ts): `saved` is the browser's list; `during` is what was closed in the search `scope`, kept in memory only.
 * A new search (or leaving one) starts `during` empty, so a search typed again later starts open too.
 */
export type CollapseState = { saved: readonly string[]; scope: string; during: readonly string[] }

/** The keys closed in the list as it is searched now (`scope`, from collapseScope). */
export function closedIn(state: CollapseState, scope: string): readonly string[] {
  return scope ? (state.scope === scope ? state.during : []) : state.saved
}

/** The state once the list is searched by `scope` ('' when it is not): unchanged when that is already so, else with nothing closed for the search. */
export function enteringScope(state: CollapseState, scope: string): CollapseState {
  return state.scope === scope ? state : { ...state, scope, during: [] }
}

/** The state with `keys` closed (or opened) in the list as it is searched by `scope`. With no search it changes `saved`; during one, only `during`. */
export function closingIn(state: CollapseState, scope: string, keys: readonly string[], closed: boolean): CollapseState {
  if (!scope) return { ...state, saved: withCollapsed(state.saved, keys, closed) }
  return { ...state, scope, during: withCollapsed(closedIn(state, scope), keys, closed) }
}
