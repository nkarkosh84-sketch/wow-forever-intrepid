import { Plus } from 'lucide-react'
import type { TabContext } from '../../shared/tabs/types'
import { rosterDeletionEnabled } from './deletion'
import { PlayerModal } from './PlayerModal'
import { RosterDeletionLogModal } from './RosterDeletionLogModal'

export function RosterHeadingActions({ ctx }: { ctx: TabContext }) {
  return <>{ctx.identity.canEditRoster && <button className="button button-primary" onClick={() => ctx.openModal(({ close, live }) => <PlayerModal close={close} live={live} />)}><Plus size={16} /> Add member</button>}{rosterDeletionEnabled && ctx.identity.canEditRoster && !ctx.identity.isPreviewing && <button type="button" className="button button-secondary" onClick={() => ctx.openModal(({ close, live }) => <RosterDeletionLogModal close={close} live={live} />)}>Deletion history</button>}</>
}
