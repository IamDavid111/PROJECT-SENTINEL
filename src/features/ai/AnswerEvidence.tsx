import { useQuery } from '@tanstack/react-query'
import type { SupabaseClient } from '@supabase/supabase-js'
import type { SafetyScope } from '../../../supabase/functions/_shared/safetyIntelligenceContracts'
import type { MessageEvidence } from '../../../supabase/functions/_shared/aiEvidence'
import { resolveCitations } from '../../../supabase/functions/knowledge-search/citations'

// Saved knowledge citations are only chunk IDs; details are re-resolved with the user's session,
// so documents they can no longer read (or that are no longer current) are never displayed.
function KnowledgeEvidence({ client, scope, evidence }: {
  client: SupabaseClient; scope: SafetyScope; evidence: MessageEvidence
}) {
  const ids = evidence.knowledgeSourceIds
  const citations = useQuery({
    queryKey: ['ai-evidence', scope.userId, scope.organizationId, evidence.request_id, 'knowledge', ids],
    queryFn: () => resolveCitations(client, ids),
    enabled: ids.length > 0, staleTime: 0, gcTime: 0, retry: false, refetchOnMount: 'always',
  })
  if (!ids.length || (!citations.isFetching && !citations.isError && !citations.data?.length)) return null
  return <>
    <h5 className="mt-2 text-xs font-semibold uppercase tracking-wide text-muted">Cited QHSE knowledge</h5>
    {citations.isFetching ? <p className="text-xs text-muted" role="status">Rechecking document permissions...</p>
      : citations.isError ? <p className="text-xs text-danger" role="alert">Unable to verify cited documents. Their details are hidden.</p>
        : citations.data?.length ? <ul className="grid gap-3">{[...citations.data].sort((a, b) => a.documentTitle.localeCompare(b.documentTitle) || a.location.chunkOrder - b.location.chunkOrder).map((item) => <li key={item.chunkId} className="text-sm">
          {/* "Excerpt N" = stored chunk position; the source has no stored section/page numbers. */}
          <a className="font-medium text-brand hover:underline" href={item.reference}>{item.documentTitle} (v{item.versionNumber}) · Excerpt {item.location.chunkOrder + 1}</a>
          <small className="text-xs text-muted"> · {item.documentType} · Effective: {item.effectiveDate ?? 'Not recorded'}</small>
          <blockquote className="mt-2 border-l-2 border-line pl-3 text-xs text-muted">{item.excerpt.length > 300 ? `${item.excerpt.slice(0, 300)}…` : item.excerpt}</blockquote>
        </li>)}</ul> : null}
    {citations.data && citations.data.length < ids.length
      && <p className="text-xs text-muted">Some cited documents are no longer current or accessible. Their details are hidden.</p>}
  </>
}

const answerSectionAllowList = ['interpretation', 'advice', 'knowledge'] as const

export function AnswerSections({ client, scope, evidence }: {
  client: SupabaseClient; scope: SafetyScope; evidence: MessageEvidence
}) {
  const sections = evidence.presentation
  return <div className="mt-3 grid gap-3">
    {answerSectionAllowList.map((section) => {
      if (section === 'interpretation' && sections?.interpretation.trim()) {
        return <section key={section} className="border-t border-line pt-3 first:border-t-0 first:pt-0">
          <h5 className="text-xs font-semibold uppercase tracking-wide text-muted">AI interpretation — advisory</h5>
          <p className="text-sm text-foreground">{sections.interpretation}</p>
        </section>
      }
      if (section === 'advice' && sections?.advice.trim()) {
        return <section key={section} className="border-t border-line pt-3">
          <h5 className="text-xs font-semibold uppercase tracking-wide text-muted">Advisory recommendations</h5>
          <p className="text-sm text-foreground">{sections.advice}</p>
        </section>
      }
      if (section === 'knowledge') {
        return <KnowledgeEvidence key={section} client={client} scope={scope} evidence={evidence} />
      }
      return null
    })}
  </div>
}
