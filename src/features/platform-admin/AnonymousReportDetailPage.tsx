import { useState } from 'react'
import type { ReactNode } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQuery } from '@tanstack/react-query'

import { Alert, Badge, Button, Card, PageHeader, Skeleton, buttonVariants } from '../../components/ui'
import type { AnonymousReportDetail, RevealedReporter } from './adminTypes'
import { errorText, formatDateTime, formatFileSize, functionErrorText, statusLabel } from './adminTypes'

function Row({ label, value }: { label: string; value: ReactNode }) {
  return (
    <div className="grid gap-0.5">
      <dt className="text-xs text-muted">{label}</dt>
      <dd className="whitespace-pre-wrap text-sm text-foreground">{value ?? '—'}</dd>
    </div>
  )
}

export function AnonymousReportDetailPage({
  client,
  organizationId,
  incidentId,
}: {
  client: SupabaseClient
  organizationId: string
  incidentId: string
}) {
  const [openingEvidenceId, setOpeningEvidenceId] = useState<string | null>(null)
  const [evidenceError, setEvidenceError] = useState('')
  const [revealing, setRevealing] = useState(false)
  const [revealError, setRevealError] = useState('')
  const [reporter, setReporter] = useState<RevealedReporter | null>(null)

  const detail = useQuery({
    queryKey: ['platform-anonymous-report', organizationId, incidentId],
    queryFn: async () => {
      const { data, error } = await client.rpc('platform_anonymous_report_detail', {
        p_organization_id: organizationId,
        p_incident_id: incidentId,
      })
      if (error) throw error
      return data as AnonymousReportDetail
    },
  })

  const openEvidence = async (evidenceId: string) => {
    setOpeningEvidenceId(evidenceId)
    setEvidenceError('')
    try {
      const { data, error } = await client.functions.invoke('platform-anonymous-evidence', {
        body: { organizationId, evidenceId },
      })
      if (error) throw new Error(await functionErrorText(error, 'Unable to open the attachment.'))
      const url = (data as { url?: string } | null)?.url
      if (!url) throw new Error('The attachment link could not be created.')
      window.open(url, '_blank', 'noopener,noreferrer')
    } catch (caught) {
      setEvidenceError(errorText(caught, 'Unable to open the attachment.'))
    } finally {
      setOpeningEvidenceId(null)
    }
  }

  const revealReporter = async () => {
    setRevealing(true)
    setRevealError('')
    try {
      const { data, error } = await client.rpc('platform_reveal_anonymous_reporter', {
        p_organization_id: organizationId,
        p_incident_id: incidentId,
      })
      if (error) throw error
      setReporter(data as RevealedReporter)
    } catch (caught) {
      setRevealError(errorText(caught, 'Unable to reveal the reporter identity.'))
    } finally {
      setRevealing(false)
    }
  }

  const incident = detail.data?.incident

  return (
    <div className="grid gap-5">
      <PageHeader
        eyebrow="Platform console / Anonymous report"
        title={incident?.reference_number || 'Anonymous report'}
        description="Visible only while company access is unlocked. Access and identity reveals are logged silently."
        actions={
          <a href={`#admin/companies/${organizationId}`} className={buttonVariants({ variant: 'outline', size: 'sm' })}>
            Back to company
          </a>
        }
      />
      {detail.isError && <Alert tone="danger">{errorText(detail.error, 'Unable to load this anonymous report.')}</Alert>}
      {detail.isPending && (
        <Card className="grid gap-3 p-5 shadow-none">
          <Skeleton className="h-6 w-48" />
          <Skeleton className="h-24 w-full" />
        </Card>
      )}
      {incident && (
        <>
          <Card className="grid gap-4 p-5 shadow-none">
            <div className="grid gap-1">
              <h2 className="font-display text-lg font-semibold text-foreground">{incident.title}</h2>
              <div className="flex flex-wrap items-center gap-2">
                <Badge tone="info">{statusLabel(incident.status)}</Badge>
                <Badge tone="neutral">{statusLabel(incident.report_type)}</Badge>
                <Badge tone="warning">{incident.effective_severity || 'Unspecified severity'}</Badge>
                {incident.incident_category && <Badge tone="neutral">{incident.incident_category}</Badge>}
              </div>
            </div>
            <dl className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
              <Row label="Occurred" value={formatDateTime(incident.occurred_at)} />
              <Row label="Reported" value={formatDateTime(incident.reported_at)} />
              <Row label="Site" value={incident.site_name || '—'} />
              <Row label="Department" value={incident.department || '—'} />
              <Row label="Shift" value={incident.shift || '—'} />
              <Row label="Location" value={incident.location || '—'} />
              <Row label="Actual severity" value={incident.severity || '—'} />
              <Row label="Potential severity" value={incident.potential_severity || '—'} />
              <Row label="Accuracy confirmed" value={incident.accuracy_confirmed ? 'Yes' : 'No'} />
            </dl>
            <div className="grid gap-3 border-t border-line pt-4">
              <Row label="Description" value={incident.description || '—'} />
              <Row label="Work activity context" value={incident.work_activity_context || '—'} />
              <Row label="People involved" value={incident.people_involved || '—'} />
              <Row label="Witnesses" value={incident.witnesses || '—'} />
              <Row label="Potential root cause" value={incident.potential_root_cause || '—'} />
              <Row label="Immediate correction" value={incident.immediate_correction || '—'} />
              <Row label="Equipment involved" value={incident.equipment_involved || '—'} />
              <Row label="Weather conditions" value={incident.weather_conditions || '—'} />
              <Row label="Contractor involved" value={incident.contractor_involved ? incident.contractor_organization || 'Yes' : 'No'} />
              <div className="flex flex-wrap gap-2 text-xs">
                {incident.environmental_impact && <Badge tone="warning">Environmental impact</Badge>}
                {incident.injury_or_illness && <Badge tone="danger">Injury or illness</Badge>}
                {incident.property_damage && <Badge tone="warning">Property damage</Badge>}
                {incident.work_related && <Badge tone="neutral">Work related</Badge>}
              </div>
            </div>
          </Card>

          <Card className="grid gap-3 p-5 shadow-none">
            <h2 className="font-display text-base font-semibold text-foreground">Attachments</h2>
            {evidenceError && <Alert tone="danger">{evidenceError}</Alert>}
            {detail.data && detail.data.evidence.length ? (
              <ul className="grid gap-2">
                {detail.data.evidence.map((evidence) => (
                  <li key={evidence.id} className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-line px-3 py-2">
                    <span className="grid gap-0.5">
                      <strong className="text-sm font-medium text-foreground">{evidence.file_name}</strong>
                      <span className="text-xs text-muted">{formatFileSize(evidence.file_size)} · {formatDateTime(evidence.created_at)}</span>
                    </span>
                    <Button
                      type="button"
                      variant="outline"
                      size="sm"
                      loading={openingEvidenceId === evidence.id}
                      onClick={() => void openEvidence(evidence.id)}
                    >
                      Open attachment
                    </Button>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="text-sm text-muted">No attachments were submitted with this report.</p>
            )}
          </Card>

          <Card className="grid gap-3 p-5 shadow-none">
            <h2 className="font-display text-base font-semibold text-foreground">Reporter identity</h2>
            <p className="text-sm text-muted">
              Anonymity is lifted only inside an unlocked company access window. Revealing the reporter is recorded silently.
            </p>
            {revealError && <Alert tone="danger">{revealError}</Alert>}
            {!reporter ? (
              <div>
                <Button type="button" variant="outline" size="sm" loading={revealing} onClick={() => void revealReporter()}>
                  Reveal reporter identity
                </Button>
              </div>
            ) : (
              <div className="grid gap-3 rounded-xl border border-line bg-surface-soft/50 p-4">
                <dl className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
                  <Row label="Full name" value={reporter.full_name} />
                  <Row label="Email" value={reporter.email || '—'} />
                  <Row label="Employee ID" value={reporter.employee_id || '—'} />
                  <Row label="Job title" value={reporter.job_title || '—'} />
                  <Row label="Department" value={reporter.department || '—'} />
                  <Row label="Account status" value={reporter.account_status ? statusLabel(reporter.account_status) : '—'} />
                </dl>
              </div>
            )}
          </Card>
        </>
      )}
    </div>
  )
}
