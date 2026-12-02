import { Button, Field, Textarea } from '../../components/ui'
import {
  eventTreeNodeCount,
  eventTreePaths,
  maxEventTreeNodes,
  type EventTreeBranch,
  type EventTreeNode,
  type EventTreePath,
  type RootCauseBreakdown,
} from '../incidents/investigationRecordValidation'

type EventTreeBreakdown = Extract<RootCauseBreakdown, { method: 'event_tree' }>
type BranchName = 'success' | 'failure'

function emptyBranch(): EventTreeBranch {
  return { response: '', next: null, outcome: '' }
}

function emptyNode(): EventTreeNode {
  return {
    id: crypto.randomUUID(),
    barrier_name: '',
    barrier_description: '',
    success: emptyBranch(),
    failure: emptyBranch(),
  }
}

function PathCard({ title, children }: { title: string; children: string }) {
  return (
    <div className="w-48 shrink-0 rounded-lg border border-line bg-surface p-3">
      <p className="text-xs font-semibold text-muted">{title}</p>
      <p className="mt-1 whitespace-pre-wrap break-words text-sm text-foreground">{children || 'Not recorded'}</p>
    </div>
  )
}

function EventTreePathDiagram({ initiatingEvent, paths }: {
  initiatingEvent: string
  paths: EventTreePath[]
}) {
  if (!paths.length) {
    return <p className="text-sm text-muted">Add a barrier to preview the Event Tree paths.</p>
  }

  return (
    <div className="overflow-x-auto rounded-lg border border-line p-3" aria-label="Event Tree visualization">
      <div className="flex min-w-max flex-col gap-3">
        {paths.map((path, pathIndex) => (
          <div key={pathIndex} className="flex items-center gap-2">
            <PathCard title="Initiating event">{initiatingEvent}</PathCard>
            {path.steps.map((step, index) => (
              <div key={`${step.barrier.id}-${step.result}`} className="flex items-center gap-2">
                <span aria-hidden="true" className="text-sm text-muted">→</span>
                <PathCard title={`Barrier ${index + 1} · ${step.result}`}>
                  {[step.barrier.barrier_name, step.barrier.barrier_description, step.response]
                    .filter(Boolean)
                    .join('\n')}
                </PathCard>
              </div>
            ))}
            <span aria-hidden="true" className="text-sm text-muted">→</span>
            <PathCard title="Final outcome">{path.outcome}</PathCard>
          </div>
        ))}
      </div>
    </div>
  )
}

function EventTreeNodeEditor({ node, depth, totalNodes, onChange, onRemove }: {
  node: EventTreeNode
  depth: number
  totalNodes: number
  onChange: (value: EventTreeNode) => void
  onRemove: () => void
}) {
  const updateBranch = (name: BranchName, patch: Partial<EventTreeBranch>) => {
    onChange({ ...node, [name]: { ...node[name], ...patch } })
  }
  return (
    <div className="grid gap-3 rounded-xl border border-line p-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h5 className="text-sm font-semibold text-foreground">Barrier {depth}</h5>
        <Button variant="ghost" size="sm" className="text-danger" onClick={onRemove}>Remove barrier</Button>
      </div>
      <Field label="Barrier name">
        <input
          value={node.barrier_name}
          maxLength={200}
          onChange={(event) => onChange({ ...node, barrier_name: event.target.value })}
          className="w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm text-foreground"
        />
      </Field>
      <Field label="Barrier function or description">
        <Textarea
          value={node.barrier_description}
          maxLength={10000}
          onChange={(event) => onChange({ ...node, barrier_description: event.target.value })}
          rows={2}
        />
      </Field>
      {(['success', 'failure'] as const).map((name) => {
        const branch = node[name]
        const title = name === 'success' ? 'Success' : 'Failure'
        return (
          <section key={name} className="grid gap-3 rounded-lg border border-line p-3">
            <h6 className="text-sm font-semibold text-foreground">{title} branch</h6>
            <Field label={`What happens when this barrier ${name === 'success' ? 'succeeds' : 'fails'}?`}>
              <Textarea
                value={branch.response}
                maxLength={10000}
                onChange={(event) => updateBranch(name, { response: event.target.value })}
                rows={2}
              />
            </Field>
            {branch.next ? (
              <EventTreeNodeEditor
                node={branch.next}
                depth={depth + 1}
                totalNodes={totalNodes}
                onChange={(next) => updateBranch(name, { next })}
                onRemove={() => updateBranch(name, { next: null, outcome: '' })}
              />
            ) : (
              <>
                <Field label={`Final outcome if this ${name} branch ends here`}>
                  <Textarea
                    value={branch.outcome}
                    maxLength={10000}
                    onChange={(event) => updateBranch(name, { outcome: event.target.value })}
                    rows={2}
                  />
                </Field>
                <Button
                  variant="outline"
                  size="sm"
                  disabled={totalNodes >= maxEventTreeNodes}
                  onClick={() => updateBranch(name, { next: emptyNode(), outcome: '' })}
                >
                  Continue with another barrier
                </Button>
                {totalNodes >= maxEventTreeNodes && (
                  <p className="text-xs text-muted">An Event Tree can have at most {maxEventTreeNodes} barriers.</p>
                )}
              </>
            )}
          </section>
        )
      })}
    </div>
  )
}

export function EventTreeAnalysis({ breakdown, onChange }: {
  breakdown: EventTreeBreakdown
  onChange: (value: EventTreeBreakdown) => void
}) {
  const paths = eventTreePaths(breakdown.root)
  const totalNodes = eventTreeNodeCount(breakdown.root)

  return (
    <div className="grid gap-4">
      <Field label="Initiating event (required)">
        <Textarea
          value={breakdown.initiating_event}
          maxLength={2000}
          onChange={(event) => onChange({ ...breakdown, initiating_event: event.target.value })}
          rows={2}
        />
      </Field>
      <div className="grid gap-3">
        <div>
          <h4 className="text-sm font-semibold text-foreground">Safety barriers and branch sequences</h4>
          <p className="text-xs text-muted">Each success or failure branch can end in an outcome or continue to its own next barrier.</p>
        </div>
        {breakdown.root ? (
          <EventTreeNodeEditor
            node={breakdown.root}
            depth={1}
            totalNodes={totalNodes}
            onChange={(root) => onChange({ ...breakdown, root })}
            onRemove={() => onChange({ ...breakdown, root: null })}
          />
        ) : (
          <Button variant="outline" size="sm" onClick={() => onChange({ ...breakdown, root: emptyNode() })}>
            Add first barrier
          </Button>
        )}
      </div>
      <Field label="Event Tree notes and assumptions (optional)">
        <Textarea
          value={breakdown.narrative}
          maxLength={10000}
          onChange={(event) => onChange({ ...breakdown, narrative: event.target.value })}
          rows={3}
        />
      </Field>
      <div className="grid gap-2">
        <h4 className="text-sm font-semibold text-foreground">Event Tree visualization</h4>
        <EventTreePathDiagram initiatingEvent={breakdown.initiating_event} paths={paths} />
      </div>
    </div>
  )
}
