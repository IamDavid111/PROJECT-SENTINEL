import assert from 'node:assert/strict'
import test from 'node:test'

import {
  eventTreePaths,
  investigationCloseError,
  reportFileError,
  rootCauseSummary,
  type RootCauseBreakdown,
} from './investigationRecordValidation.ts'

type EventTreeBreakdown = Extract<RootCauseBreakdown, { method: 'event_tree' }>

test('5 Whys uses the last investigator-entered answer as the root cause', () => {
  const record: RootCauseBreakdown = {
    method: '5_whys',
    answers: ['Why 1', 'Why 2'],
  }
  assert.equal(rootCauseSummary(record), 'Why 2')
})

test('Fishbone saves only investigator-marked root causes', () => {
  const record: RootCauseBreakdown = {
    method: 'fishbone',
    categories: {
      People: [{ cause: 'Fatigue', is_root_cause: true }],
      Process: [],
      Equipment: [],
      Environment: [],
      Management: [],
    },
  }
  assert.equal(rootCauseSummary(record), 'Fatigue')
})

test('Fault Tree saves marked bottom-level causes', () => {
  const record: RootCauseBreakdown = {
    method: 'fault_tree',
    top_event: 'Top event',
    gate: 'OR',
    causes: [{
      cause: 'Branch',
      gate: 'AND',
      is_root_cause: false,
      children: [{ cause: 'Failed control', gate: 'OR', is_root_cause: true, children: [] }],
    }],
  }
  assert.equal(rootCauseSummary(record), 'Failed control')
})

function validEventTree(): EventTreeBreakdown {
  return {
    method: 'event_tree',
    initiating_event: 'Loss of electrical power',
    narrative: 'Assume the backup supply is available.',
    root: {
      id: 'barrier-detection',
      barrier_name: 'Gas detection',
      barrier_description: 'Detects a flammable gas release.',
      success: {
        response: 'Alarm activates.',
        outcome: '',
        next: {
          id: 'barrier-isolation',
          barrier_name: 'Automatic isolation',
          barrier_description: 'Stops the gas supply.',
          success: { response: 'Valve closes.', outcome: 'Release is isolated.', next: null },
          failure: { response: 'Valve remains open.', outcome: 'Release continues.', next: null },
        },
      },
      failure: { response: 'Alarm does not activate.', outcome: 'Release remains undetected.', next: null },
    },
  }
}

test('Event Tree returns distinct terminal outcomes in branch order', () => {
  const breakdown = validEventTree()
  assert.equal(rootCauseSummary(breakdown), 'Release is isolated.; Release continues.; Release remains undetected.')
  assert.deepEqual(eventTreePaths(breakdown.root).map((path) => path.outcome), [
    'Release is isolated.',
    'Release continues.',
    'Release remains undetected.',
  ])
})

test('Event Tree rejects any terminal branch without an outcome', () => {
  const breakdown = validEventTree()
  if (breakdown.method !== 'event_tree' || !breakdown.root?.success.next) {
    throw new Error('Expected the Event Tree fixture to include a nested barrier.')
  }
  breakdown.root.success.next.failure.outcome = '  '
  assert.throws(() => rootCauseSummary(breakdown), /final outcome for each Event Tree terminal branch/)
})

test('Event Tree enforces the global barrier limit', () => {
  const breakdown = validEventTree()
  if (breakdown.method !== 'event_tree') throw new Error('Expected an Event Tree fixture.')
  let next = breakdown.root
  for (let index = 0; index < 200; index += 1) {
    if (!next) throw new Error('Expected a root barrier.')
    const child = {
      id: `barrier-${index}`,
      barrier_name: 'Nested barrier',
      barrier_description: 'Checks a subsequent control.',
      success: { response: 'Control succeeds.', outcome: 'Contained.', next: null },
      failure: { response: 'Control fails.', outcome: 'Not contained.', next: null },
    }
    next.success = { response: 'Continue.', outcome: '', next: child }
    next = child
  }
  assert.throws(() => rootCauseSummary(breakdown), /at most 200 barriers/)
})

test('closing requires immediate causes, completed root cause, and report', () => {
  const empty = { immediateCauses: '', breakdown: null, report: null }
  assert.equal(investigationCloseError(empty), 'Immediate causes are required.')
})

test('closing rejects missing root cause and missing report', () => {
  const breakdown: RootCauseBreakdown = { method: '5_whys', answers: ['Cause'] }
  assert.equal(investigationCloseError({
    immediateCauses: 'Immediate cause',
    breakdown: null,
    report: { name: 'report.pdf', type: 'application/pdf', size: 12 },
  }), 'Select and complete a root cause method.')
  assert.equal(investigationCloseError({
    immediateCauses: 'Immediate cause',
    breakdown,
    report: null,
  }), 'Attach an investigation report before closing.')
})

test('investigation reports must be PDF or Word documents', () => {
  assert.equal(reportFileError({ name: 'report.pdf', type: 'application/pdf', size: 12 }), null)
  assert.equal(reportFileError({ name: 'report.exe', type: 'application/octet-stream', size: 12 }), 'The investigation report must be a PDF or Word document.')
  assert.equal(reportFileError({ name: 'report.pdf', type: 'application/msword', size: 12 }), 'The investigation report must be a PDF or Word document.')
  assert.equal(investigationCloseError({
    immediateCauses: 'Immediate cause',
    breakdown: { method: '5_whys', answers: ['Root cause'] },
    report: { name: 'report.pdf', type: 'text/plain', size: 12 },
  }), 'The investigation report must be a PDF or Word document.')
})
