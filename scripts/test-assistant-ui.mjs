import assert from 'node:assert/strict'
import { existsSync, readFileSync, statSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'
import { runInNewContext } from 'node:vm'
import ts from 'typescript'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'

const require = createRequire(import.meta.url)
const root = fileURLToPath(new URL('../', import.meta.url))
let state
let controller
let evidenceQuery = { isFetching: false, isError: false, data: [], refetch() {} }
function resolveModule(path) {
  const candidates = [path, `${path}.ts`, `${path}.tsx`, `${path}/index.ts`, `${path}/index.tsx`]
  const resolved = candidates.find((candidate) => existsSync(candidate) && statSync(candidate).isFile())
  if (!resolved) throw new Error(`Unable to resolve test module: ${path}`)
  return resolved
}
function load(path) {
  const compiled = ts.transpileModule(readFileSync(path, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, jsx: ts.JsxEmit.ReactJSX },
  }).outputText.replaceAll('import.meta.env.DEV', 'false')
  const module = { exports: {} }
  runInNewContext(compiled, {
    exports: module.exports, module, Date, window: { localStorage: { getItem: () => null, setItem() {}, removeItem() {} } },
    require: (name) => {
      if (name === 'react') return { ...require(name), useEffect() {},
        useMemo: (factory) => { controller = factory(); return controller }, useRef: () => ({ current: null }),
        useSyncExternalStore: (_subscribe, get) => state ?? get() }
      if (name === '@tanstack/react-query') return { useQueryClient: () => ({}), useQuery: () => evidenceQuery }
      if (name.startsWith('.')) {
        return load(resolveModule(resolve(dirname(path), name)))
      }
      return require(name)
    },
  })
  return module.exports
}
const { SafetyAssistant } = load(resolve(root, 'src/features/ai/SafetyAssistant.tsx'))
const props = { client: {}, scope: { userId: 'user', organizationId: 'org' } }
const render = () => renderToStaticMarkup(createElement(SafetyAssistant, props))
let html = render()
const base = controller.getSnapshot()
assert(html.includes('New chat') && html.includes('Your conversations') && html.includes('Your question'))
assert(html.includes('Suggested prompts') && html.includes('Conversation tools') && html.includes('Conversation messages'))
assert(html.indexOf('Conversation messages') < html.indexOf('Conversation tools'), 'Conversation should precede tools on small screens')
assert(html.includes('Send question') && html.includes('Nothing is sent until'))
assert(html.includes('Approved, current QHSE knowledge documents'))
assert(html.includes('authorized sites') && !html.includes('Fixture Facility'))
assert(html.includes('maxLength="4000"') && html.includes('30 days after creation'))
state = { ...base, loading: true }
html = render()
assert(html.includes('Loading your private conversation') && html.includes('disabled=""'))
state = { ...base, error: 'Service unavailable (Request reference: test)', storageError: 'Storage unavailable' }
html = render()
assert(html.includes('role="alert"') && html.includes('Request reference: test') && html.includes('Storage unavailable'))
state = { ...base, messages: [
  { id: 1, role: 'user', content: '<script>untrusted</script>', status: 'failed' },
  { id: 2, role: 'assistant', content: 'Canonical observation\nAdvisory', status: 'succeeded' },
] }
html = render()
assert(html.includes('You') && html.includes('Safety Copilot · Advisory'))
assert(html.includes('&lt;script&gt;') && !html.includes('<script>'))
assert(html.includes('Request failed') && html.includes('Safety Copilot'))
state = { ...base, stopped: true, draft: 'Question' }
html = render()
assert.match(html, /<textarea[^>]*disabled=""/)
assert.match(html, /<button(?=[^>]*type="submit")(?=[^>]*disabled="")/)
state = { ...base, busy: true }
html = render()
assert(html.includes('Processing your request'))
console.log('Assistant UI rendering: welcome, composer, lifecycle, errors, advisory bubbles and safe text passed.')

const record = 'ab000000-0000-4000-8000-000000000101'
const { AnswerSections } = load(resolve(root, 'src/features/ai/AnswerEvidence.tsx'))
const evidence = {
  request_id: 'ab000000-0000-4000-8000-000000000900', sourceIds: [`incidents:${record}`], knowledgeSourceIds: [],
  asOf: '2026-10-06T12:00:00.000Z', visibility: 'personal', methodology: 'safety-intelligence-v1',
  presentation: { observations: [{ key: 'highRisk', value: '{"state":"available","reasons":[],"count":34,"openCount":27}' }],
    interpretation: '<script>not executable</script>', advice: 'Human review', limitations: 'Bounded', serverLimitations: ['No documents'] },
}
html = renderToStaticMarkup(createElement(AnswerSections, { ...props, evidence }))
assert(!html.includes('Observed facts at answer time') && !html.includes('34 high-risk; 27 still open'))
assert(html.includes('AI interpretation') && html.includes('Advisory recommendations') && !html.includes('Coverage and limitations'))
assert(!html.includes('No canonical metric selected for this answer.'))
assert(html.includes('&lt;script&gt;') && !html.includes('<script>'))
evidenceQuery = { ...evidenceQuery, data: [{
  chunkId: 'knowledge-chunk', documentTitle: 'Safe Work Procedure', versionNumber: 2,
  reference: '#knowledge?id=knowledge-chunk', documentType: 'Procedure', effectiveDate: '2026-01-01',
  location: { chunkOrder: 0 }, excerpt: 'Use the approved isolation procedure.',
}] }
html = renderToStaticMarkup(createElement(AnswerSections, {
  ...props, evidence: { ...evidence, knowledgeSourceIds: ['knowledge-chunk'] },
}))
assert(html.includes('Cited QHSE knowledge') && html.includes('Safe Work Procedure'))
assert(html.indexOf('AI interpretation') < html.indexOf('Advisory recommendations'))
assert(html.indexOf('Advisory recommendations') < html.indexOf('Cited QHSE knowledge'))
evidenceQuery = { ...evidenceQuery, data: [] }
html = renderToStaticMarkup(createElement(AnswerSections, { ...props, evidence: { ...evidence, presentation: null } }))
assert(!html.includes('Observed facts at answer time'))
assert(!html.includes('Coverage and limitations'))
assert(!html.includes('Validated supporting records'))
assert(!html.includes('No canonical metric selected for this answer.'))
assert(!html.includes('older answer'))
console.log('Evidence UI: allow-listed AI interpretation, recommendations and citations with safe text passed.')
