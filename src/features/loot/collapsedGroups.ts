import { useEffect, useMemo, useSyncExternalStore } from 'react'
import { closedIn, closingIn, enteringScope, readCollapsed, type CollapseState } from './collapse'

// The dungeon and boss headings someone closed on Loot priorities (UX-012). The list toolbar and the list are separate components, so both read
// this store. The choice is kept in this browser only (localStorage): it is never written to the guild's data, so nobody else sees it, and the
// person's other browsers keep their own. Two tabs of one browser follow each other. When the browser keeps nothing (private mode), the choice
// lasts until the page is reloaded.
//
// While the list is searched or filtered (collapseScope in collapse.ts), every heading starts open, and what is closed then is kept in memory for
// that search only; the saved choice is untouched and shows again once the search is cleared. The rules are the pure functions in collapse.ts.
const storageKey = 'intrepid-loot-collapsed'

function load(): readonly string[] {
  try {
    return readCollapsed(localStorage.getItem(storageKey))
  } catch {
    return []
  }
}

let state: CollapseState = { saved: load(), scope: '', during: [] }
const listeners = new Set<() => void>()

function update(next: CollapseState) {
  if (next === state) return
  const savedChanged = next.saved !== state.saved
  state = next
  if (savedChanged) save(state.saved)
  listeners.forEach((listener) => listener())
}

function save(saved: readonly string[]) {
  try {
    if (saved.length) localStorage.setItem(storageKey, JSON.stringify(saved))
    else localStorage.removeItem(storageKey)
  } catch {
    // Private mode or storage full: the choice lasts until the page is reloaded.
  }
}

if (typeof window !== 'undefined') {
  window.addEventListener('storage', (event) => {
    if (event.key !== storageKey && event.key !== null) return
    // Another tab of this browser changed the list: take it as it is, without writing it back.
    state = { ...state, saved: event.key === null ? [] : readCollapsed(event.newValue) }
    listeners.forEach((listener) => listener())
  })
}

/** Closes (or opens) the headings `keys` in the list as it is searched now (`scope`, from collapseScope; '' when it is not searched). */
export function setGroupsClosed(scope: string, keys: readonly string[], closed: boolean) {
  if (keys.length) update(closingIn(state, scope, keys, closed))
}

/** The keys of the headings closed in the list as it is searched now (`scope`, from collapseScope). A change of search starts it open. */
export function useClosedGroups(scope: string): ReadonlySet<string> {
  const current = useSyncExternalStore((listener) => { listeners.add(listener); return () => { listeners.delete(listener) } }, () => state)
  useEffect(() => update(enteringScope(state, scope)), [scope])
  return useMemo(() => new Set(closedIn(current, scope)), [current, scope])
}
