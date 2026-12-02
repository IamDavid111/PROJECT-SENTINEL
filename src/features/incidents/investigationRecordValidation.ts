export const fishboneHeadings = ['People', 'Process', 'Equipment', 'Environment', 'Management'] as const

export type RootCauseMethod = '5_whys' | 'fishbone' | 'fault_tree' | 'event_tree'
export type FishboneCause = { cause: string; is_root_cause: boolean }
export type FaultTreeCause = {
  cause: string
  gate: 'AND' | 'OR'
  is_root_cause: boolean
  children: FaultTreeCause[]
}
export type EventTreeBranch = {
  response: string
  next: EventTreeNode | null
  outcome: string
}
export type EventTreeNode = {
  id: string
  barrier_name: string
  barrier_description: string
  success: EventTreeBranch
  failure: EventTreeBranch
}
export type EventTreePathStep = {
  barrier: EventTreeNode
  result: 'success' | 'failure'
  response: string
}
export type EventTreePath = { steps: EventTreePathStep[]; outcome: string }

export type RootCauseBreakdown =
  | { method: '5_whys'; answers: string[] }
  | { method: 'fishbone'; categories: Record<(typeof fishboneHeadings)[number], FishboneCause[]> }
  | { method: 'fault_tree'; top_event: string; gate: 'AND' | 'OR'; causes: FaultTreeCause[] }
  | { method: 'event_tree'; initiating_event: string; root: EventTreeNode | null; narrative: string }

export const maxEventTreeNodes = 200

export function eventTreeNodeCount(root: EventTreeNode | null): number {
  if (!root) return 0
  return 1 + eventTreeNodeCount(root.success.next) + eventTreeNodeCount(root.failure.next)
}

export function eventTreePaths(root: EventTreeNode | null): EventTreePath[] {
  if (!root) return []
  const paths: EventTreePath[] = []
  const visit = (node: EventTreeNode, steps: EventTreePathStep[]) => {
    for (const result of ['success', 'failure'] as const) {
      const branch = node[result]
      const path = [...steps, { barrier: node, result, response: branch.response }]
      if (branch.next) visit(branch.next, path)
      else paths.push({ steps: path, outcome: branch.outcome })
    }
  }
  visit(root, [])
  return paths
}

export function reportFileError(file: Pick<File, 'name' | 'type' | 'size'> | null | undefined): string | null {
  if (!file) return 'Attach an investigation report before closing.'
  const extension = file.name.toLowerCase().split('.').pop()
  const allowedTypes = new Set([
    'application/pdf',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  ])
  const matchingType = extension === 'pdf' && file.type === 'application/pdf'
    || extension === 'doc' && file.type === 'application/msword'
    || extension === 'docx' && file.type === 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
    || file.name.toLowerCase() === 'evidence' && allowedTypes.has(file.type)
  if (!matchingType) {
    return 'The investigation report must be a PDF or Word document.'
  }
  if (file.size <= 0 || file.size > 10 * 1024 * 1024) return 'The investigation report must be smaller than 10 MB.'
  return null
}

export function rootCauseSummary(breakdown: RootCauseBreakdown): string {
  if (breakdown.method === '5_whys') {
    const answers = breakdown.answers.map((answer) => answer.trim())
    if (!answers.length || answers.length > 5 || answers.some((answer) => !answer)) {
      throw new Error('Complete each entered Why? answer (up to five).')
    }
    return answers[answers.length - 1]
  }
  if (breakdown.method === 'fishbone') {
    const causes = fishboneHeadings.flatMap((heading) => breakdown.categories[heading] || [])
      .filter((item) => item.is_root_cause && item.cause.trim())
      .map((item) => item.cause.trim())
    if (!causes.length) throw new Error('Mark at least one Fishbone cause as a root cause.')
    return causes.join('; ')
  }
  if (breakdown.method === 'event_tree') {
    if (!breakdown.initiating_event.trim() || breakdown.initiating_event.length > 2000) {
      throw new Error('Enter an Event Tree initiating event in 2,000 characters or fewer.')
    }
    if (breakdown.narrative.length > 10000) throw new Error('Event Tree notes must be 10,000 characters or fewer.')
    if (!breakdown.root) throw new Error('Add at least one Event Tree barrier.')

    const nodeIds = new Set<string>()
    let nodeCount = 0
    const outcomes: string[] = []
    const visit = (node: EventTreeNode) => {
      nodeCount += 1
      if (nodeCount > maxEventTreeNodes) throw new Error(`An Event Tree can have at most ${maxEventTreeNodes} barriers.`)
      if (!node.id.trim() || node.id.length > 200 || nodeIds.has(node.id)) {
        throw new Error('Event Tree barriers must have unique identifiers no longer than 200 characters.')
      }
      nodeIds.add(node.id)
      if (!node.barrier_name.trim()) throw new Error('Name each Event Tree barrier.')
      if (!node.barrier_description.trim()) throw new Error('Describe the function of each Event Tree barrier.')
      if (node.barrier_name.length > 200 || node.barrier_description.length > 10000) {
        throw new Error('Event Tree barrier names must be at most 200 characters and descriptions at most 10,000 characters.')
      }

      for (const result of ['success', 'failure'] as const) {
        const branch = node[result]
        if (!branch.response.trim() || branch.response.length > 10000) {
          throw new Error('Describe each Event Tree success and failure branch in 10,000 characters or fewer.')
        }
        if (branch.next) {
          if (branch.outcome.trim()) throw new Error('A continuing Event Tree branch cannot also have a final outcome.')
          visit(branch.next)
        } else {
          if (!branch.outcome.trim()) throw new Error('Document a final outcome for each Event Tree terminal branch.')
          if (branch.outcome.length > 10000) throw new Error('Event Tree outcomes must be 10,000 characters or fewer.')
          outcomes.push(branch.outcome.trim())
        }
      }
    }
    visit(breakdown.root)
    const summary = outcomes.join('; ')
    if (summary.length > 10000) throw new Error('Event Tree outcome summary must be 10,000 characters or fewer.')
    return summary
  }
  if (!breakdown.top_event.trim() || !breakdown.causes.length) {
    throw new Error('Add the Fault Tree top event and at least one cause.')
  }

  const rootCauses: string[] = []
  const visit = (causes: FaultTreeCause[]) => {
    for (const cause of causes) {
      if (!cause.cause.trim()) throw new Error('Complete every Fault Tree cause.')
      if (cause.children.length) {
        if (cause.is_root_cause) throw new Error('Only bottom-level Fault Tree causes can be root causes.')
        visit(cause.children)
      } else if (cause.is_root_cause) {
        rootCauses.push(cause.cause.trim())
      }
    }
  }
  visit(breakdown.causes)
  if (!rootCauses.length) throw new Error('Mark at least one bottom-level Fault Tree cause as a root cause.')
  return rootCauses.join('; ')
}

export function investigationCloseError(input: {
  immediateCauses: string
  breakdown: RootCauseBreakdown | null
  report: Pick<File, 'name' | 'type' | 'size'>
    | { name: string; mime_type: string; file_size: number }
    | { name: string; mimeType: string; fileSize: number }
    | null
}): string | null {
  if (!input.immediateCauses.trim()) return 'Immediate causes are required.'
  if (!input.breakdown) return 'Select and complete a root cause method.'
  try {
    rootCauseSummary(input.breakdown)
  } catch (error) {
    return error instanceof Error ? error.message : 'Complete the root cause analysis.'
  }

  if (!input.report) return 'Attach an investigation report before closing.'
  let file: Pick<File, 'name' | 'type' | 'size'>
  if ('mime_type' in input.report) {
    file = { name: input.report.name, type: input.report.mime_type, size: input.report.file_size }
  } else if ('mimeType' in input.report) {
    file = { name: input.report.name, type: input.report.mimeType, size: input.report.fileSize }
  } else {
    file = input.report
  }
  return reportFileError(file)
}
