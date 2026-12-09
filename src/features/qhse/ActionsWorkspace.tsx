import { lazy, Suspense, useCallback, useEffect, useRef, useState } from 'react'
import type { FormEvent, ReactNode } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQueryClient } from '@tanstack/react-query'

import { Alert, Button, Dialog, Field, FileUpload, FilterBar, Icon, PageHeader, Pagination, SegmentedControl, Select, Textarea, buttonVariants } from '../../components/ui'
import type { FileUploadItem } from '../../components/ui'
import { createAction, getActionProofAttachments, getActionsWorkspace, loadQhseFile, resolveAction, reassignAction, validateQhseFile } from './inspectionActionService'
import type { ActionProofAttachment, ActionRecord, ActionType, EligibleIncident, QhsePerson, QhseSite } from './inspectionActionService'
import { ActionCreateForm } from './ActionCreateForm'
import { ActionRegister } from './ActionRegister'
import { ActionSuccessModal } from './ActionSuccessModal'
import { companySettingsEventMatchesOrganization, companySettingsUpdatedEvent } from '../../lib/companySettingsSync'
import type { DocumentViewerFile } from '../../components/ui/document-viewer-dialog'

const DocumentViewerDialog = lazy(() => import('../../components/ui/document-viewer-dialog'))

function localDateTime() {
  const date = new Date(Date.now() + 24 * 60 * 60 * 1000)
  date.setMinutes(date.getMinutes() - date.getTimezoneOffset())
  return date.toISOString().slice(0, 16)
}

function FilterField({ label, children }: { label: string; children: ReactNode }) {
  return (
    <label className="grid min-w-[180px] gap-1 text-[11px] font-medium text-muted">
      {label}
      {children}
    </label>
  )
}

function SummaryStat({ label, value, tone }: { label: string; value: string; tone?: 'danger' }) {
  return (
    <div className="grid gap-1 border-line sm:border-l sm:pl-5 sm:first:border-l-0 sm:first:pl-0">
      <span className="text-[10px] font-semibold uppercase tracking-[0.14em] text-muted">{label}</span>
      <span className={`font-display text-2xl font-semibold tabular-nums tracking-tight ${tone === 'danger' ? 'text-danger' : 'text-foreground'}`}>{value}</span>
    </div>
  )
}

type ActionPrefill = {
  token: string
  incidentId: string
  incidentReference: string
  incidentTitle: string | null
  description: string
  type: ActionType
}

function readActionPrefill(): ActionPrefill | null {
  const token = new URLSearchParams(window.location.hash.split('?')[1] || '').get('prefill')
  if (!token || !/^[\da-f-]{36}$/i.test(token)) return null
  const raw = sessionStorage.getItem(`investigation-action:${token}`)
  if (!raw) return null
  try {
    const value = JSON.parse(raw) as Record<string, unknown>
    if (!/^[\da-f-]{36}$/i.test(String(value.incidentId || '')) || typeof value.description !== 'string') return null
    const type = value.type === 'preventive' ? 'preventive' : 'corrective'
    return {
      token,
      incidentId: String(value.incidentId),
      incidentReference: typeof value.incidentReference === 'string' ? value.incidentReference : '',
      incidentTitle: typeof value.incidentTitle === 'string' ? value.incidentTitle : null,
      description: value.description,
      type,
    }
  } catch {
    return null
  }
}

export function ActionsWorkspace({ supabase, canManage, assignedOnly = false, showInspectionBack = false, canViewAllAssignedActions = false }: { supabase: SupabaseClient; canManage: boolean; assignedOnly?: boolean; showInspectionBack?: boolean; canViewAllAssignedActions?: boolean }) {
  const queryClient = useQueryClient()
  const [actionPrefill] = useState(readActionPrefill)
  const [actions, setActions] = useState<ActionRecord[]>([])
  const [totalActions, setTotalActions] = useState(0)
  const [actionCounts, setActionCounts] = useState({ total: 0, open: 0, overdue: 0, closed: 0 })
  const [sites, setSites] = useState<QhseSite[]>([])
  const [activeSites, setActiveSites] = useState<QhseSite[]>([])
  const [people, setPeople] = useState<QhsePerson[]>([])
  const [eligibleIncidents, setEligibleIncidents] = useState<EligibleIncident[]>([])
  const [totalEligibleIncidents, setTotalEligibleIncidents] = useState(0)
  const [incidentPage, setIncidentPage] = useState(1)
  const [linkedIncidents, setLinkedIncidents] = useState<EligibleIncident[]>([])
  const [organizationId, setOrganizationId] = useState('')
  const [currentUserId, setCurrentUserId] = useState('')
  const [type, setType] = useState<ActionType>(() => actionPrefill?.type || 'corrective')
  const [incidentId, setIncidentId] = useState(() => actionPrefill?.incidentId || '')
  const [description, setDescription] = useState(() => actionPrefill?.description || '')
  const [siteId, setSiteId] = useState('')
  const [assigneeId, setAssigneeId] = useState('')
  const [dueAt, setDueAt] = useState(localDateTime)
  const [resolutionAction, setResolutionAction] = useState<string | null>(null)
  const [proofAction, setProofAction] = useState<ActionRecord | null>(null)
  const [proofAttachments, setProofAttachments] = useState<ActionProofAttachment[]>([])
  const [proofDocument, setProofDocument] = useState<DocumentViewerFile | null>(null)
  const [openingAttachmentId, setOpeningAttachmentId] = useState<string | null>(null)
  const [resolutionNotes, setResolutionNotes] = useState('')
  const [proofFile, setProofFile] = useState<File | null>(null)
  const [loading, setLoading] = useState(true)
  const [busy, setBusy] = useState(false)
  const [currentTime, setCurrentTime] = useState(() => Date.now())
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')
  const [organizationActionsView, setOrganizationActionsView] = useState(false)
  const [loadedOrganizationActionsView, setLoadedOrganizationActionsView] = useState(false)
  const [actionTypeFilter, setActionTypeFilter] = useState<'all' | ActionType>('all')
  const [actionStatusFilter, setActionStatusFilter] = useState<'all' | 'open' | 'overdue' | 'closed'>('all')
  const [page, setPage] = useState(1)
  const [successModalOpen, setSuccessModalOpen] = useState(false)
  const [createdActionId, setCreatedActionId] = useState<string | null>(null)
  const submitInProgress = useRef(false)

  useEffect(() => {
    if (actionPrefill) sessionStorage.removeItem(`investigation-action:${actionPrefill.token}`)
  }, [actionPrefill])

  useEffect(() => () => {
    if (proofDocument) URL.revokeObjectURL(proofDocument.url)
  }, [proofDocument])

  const refresh = useCallback(async () => {
    const data = await getActionsWorkspace(supabase, assignedOnly, assignedOnly && organizationActionsView, page, 20, actionTypeFilter, actionStatusFilter, incidentPage)
    setOrganizationId(data.organizationId)
    setCurrentUserId(data.userId)
    setActions(data.actions)
    setTotalActions(data.total)
    setActionCounts(data.counts)
    setSites(data.sites)
    setActiveSites(data.activeSites)
    setPeople(data.people)
    setEligibleIncidents(data.eligibleIncidents)
    setTotalEligibleIncidents(data.totalEligibleIncidents)
    setLinkedIncidents(data.linkedIncidents)
    setLoadedOrganizationActionsView(organizationActionsView)
    setSiteId((current) => current || data.activeSites[0]?.id || '')
    setAssigneeId((current) => current || data.people[0]?.id || '')
  }, [supabase, assignedOnly, organizationActionsView, page, actionTypeFilter, actionStatusFilter, incidentPage])

  useEffect(() => {
    let active = true
    void getActionsWorkspace(supabase, assignedOnly, assignedOnly && organizationActionsView, page, 20, actionTypeFilter, actionStatusFilter, incidentPage).then((data) => {
      if (!active) return
      setError('')
      setOrganizationId(data.organizationId)
      setCurrentUserId(data.userId)
      setActions(data.actions)
      setTotalActions(data.total)
      setActionCounts(data.counts)
      setSites(data.sites)
      setActiveSites(data.activeSites)
      setPeople(data.people)
      setEligibleIncidents(data.eligibleIncidents)
      setTotalEligibleIncidents(data.totalEligibleIncidents)
      setLinkedIncidents(data.linkedIncidents)
      setLoadedOrganizationActionsView(organizationActionsView)
      setSiteId(data.activeSites[0]?.id || '')
      setAssigneeId(data.people[0]?.id || '')
    }).catch((loadError: unknown) => {
      if (active) {
        setLoadedOrganizationActionsView(organizationActionsView)
        setError(loadError instanceof Error ? loadError.message : 'Unable to load actions.')
      }
    }).finally(() => { if (active) setLoading(false) })
    return () => { active = false }
  }, [assignedOnly, organizationActionsView, page, actionTypeFilter, actionStatusFilter, incidentPage, supabase])

  useEffect(() => {
    if (!organizationId) return
    const handleSettingsUpdated = (event: Event) => {
      if (!companySettingsEventMatchesOrganization(event, organizationId)) return
      void refresh().catch((loadError: unknown) => {
        setError(loadError instanceof Error ? loadError.message : 'Unable to refresh actions.')
      })
    }
    window.addEventListener(companySettingsUpdatedEvent, handleSettingsUpdated)
    return () => window.removeEventListener(companySettingsUpdatedEvent, handleSettingsUpdated)
  }, [organizationId, refresh])

  useEffect(() => {
    const timer = window.setInterval(() => setCurrentTime(Date.now()), 60_000)
    return () => window.clearInterval(timer)
  }, [])

  const visibleProofAttachments: ActionProofAttachment[] = proofAction
    ? proofAttachments.length
      ? proofAttachments
      : proofAction.proof_storage_path && proofAction.proof_file_name
        ? [{
            id: `legacy:${proofAction.id}`,
            storage_path: proofAction.proof_storage_path,
            original_filename: proofAction.proof_file_name,
            mime_type: proofAction.proof_file_type || '',
            storage_bucket: 'incident-evidence',
          }]
        : []
    : []

  const openProof = (action: ActionRecord) => {
    setProofAction(action)
    setProofAttachments([])
    setProofDocument(null)
    void getActionProofAttachments(supabase, action.id)
      .then(setProofAttachments)
      .catch((caught: unknown) => {
        console.warn('Unable to load action proof attachments.', caught)
      })
  }

  const viewProofAttachment = async (attachment: ActionProofAttachment) => {
    setOpeningAttachmentId(attachment.id)
    setError('')
    try {
      const blob = await loadQhseFile(supabase, attachment.storage_bucket, attachment.storage_path)
      setProofDocument({
        url: URL.createObjectURL(blob),
        filename: attachment.original_filename,
        mimeType: attachment.mime_type || blob.type || null,
      })
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : 'Unable to open the attachment.')
    } finally {
      setOpeningAttachmentId(null)
    }
  }

  const finishMutation = async (successMessage: string) => {
    await refresh()
    if (organizationId) {
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['dashboard', organizationId] }),
        queryClient.invalidateQueries({ queryKey: ['incidents'] }),
        queryClient.invalidateQueries({ queryKey: ['investigation-register'] }),
        queryClient.invalidateQueries({ queryKey: ['incident-workflow-notifications'] }),
      ])
    }
    if (assignedOnly && organizationId && currentUserId) {
      await queryClient.invalidateQueries({ queryKey: ['assigned-action-count', organizationId, currentUserId] })
    }
    setMessage(successMessage)
  }

  const submit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    if (submitInProgress.current) return
    submitInProgress.current = true
    setBusy(true)
    setError('')
    setMessage('')
    try {
      const result = await createAction(supabase, { type, description, siteId, assigneeId, dueAt, incidentId: incidentId || null })
      await finishMutation(result.notificationWarning || 'Action created and assigned.')
      setCreatedActionId(result.actionId)
      setSuccessModalOpen(true)
      setDescription('')
      setIncidentId('')
      setDueAt(localDateTime())
    } catch (submitError) {
      setError(submitError instanceof Error ? submitError.message : 'Unable to create the action.')
    } finally {
      submitInProgress.current = false
      setBusy(false)
    }
  }

  const reassign = async (action: ActionRecord, nextAssigneeId: string) => {
    setBusy(true)
    setError('')
    try {
      const result = await reassignAction(supabase, action.id, nextAssigneeId)
      await finishMutation(result.notificationWarning || 'Action reassigned.')
    } catch (assignError) {
      setError(assignError instanceof Error ? assignError.message : 'Unable to reassign the action.')
    } finally {
      setBusy(false)
    }
  }

  const resolve = async (action: ActionRecord) => {
    setBusy(true)
    setError('')
    try {
      validateQhseFile(proofFile)
      await resolveAction(supabase, action, resolutionNotes, proofFile)
      const resolvedAt = new Date().toISOString()
      setActions((current) => current.map((item) => item.id === action.id ? {
        ...item,
        status: 'resolved',
        resolved_at: resolvedAt,
        resolved_by: currentUserId,
        resolution_notes: resolutionNotes.trim(),
      } : item))
      setResolutionAction(null)
      setResolutionNotes('')
      setProofFile(null)
      setMessage('Action resolved.')
      // Refresh the register and dependent pages without making the user wait.
      void finishMutation('Action resolved.').catch((refreshError: unknown) => {
        setError(refreshError instanceof Error ? refreshError.message : 'Action resolved, but the register could not be refreshed.')
      })
    } catch (resolveError) {
      setError(resolveError instanceof Error ? resolveError.message : 'Unable to resolve the action.')
    } finally {
      setBusy(false)
    }
  }

  const closeResolution = () => {
    if (busy) return
    setResolutionAction(null)
    setResolutionNotes('')
    setProofFile(null)
    setError('')
  }
  const resolutionTarget = resolutionAction ? actions.find((action) => action.id === resolutionAction) || null : null
  const proofFiles: FileUploadItem[] = proofFile
    ? [{ id: 'action-proof', name: proofFile.name, size: proofFile.size, type: proofFile.type }]
    : []

  const workspaceLoading = loading || (assignedOnly && canViewAllAssignedActions && loadedOrganizationActionsView !== organizationActionsView)
  const requestedActionId = new URLSearchParams(window.location.hash.split('?')[1] || '').get('action')
  const filteredActions = actions
  useEffect(() => {
    if (workspaceLoading && assignedOnly) return
    if (requestedActionId && actions.some((action) => action.id === requestedActionId)) {
      document.getElementById(`action-${requestedActionId}`)?.scrollIntoView({ behavior: 'smooth', block: 'center' })
    }
  }, [actions, assignedOnly, requestedActionId, workspaceLoading])
  const returnToInspection = () => {
    const returnKey = new URLSearchParams(window.location.hash.split('?')[1] || '').get('return')
    const storageKey = returnKey && /^[\da-f-]{36}$/i.test(returnKey) ? `actions-return:${returnKey}` : ''
    if (storageKey && sessionStorage.getItem(storageKey) === 'inspections') {
      sessionStorage.removeItem(storageKey)
      window.history.back()
      return
    }
    const url = new URL(window.location.href)
    url.hash = '#inspections'
    window.location.replace(url.toString())
  }

  const openCount = actionCounts.open
  const overdueCount = actionCounts.overdue
  const closedCount = actionCounts.closed

  return (
    <div className="grid gap-5">
      <PageHeader
        eyebrow="Operations & QHSE"
        title={assignedOnly ? 'Assigned actions' : 'Actions'}
        description={assignedOnly ? 'Actions assigned to your account.' : 'Create, assign, and track organization actions.'}
        actions={
          <>
            {showInspectionBack && (
              <Button variant="outline" size="sm" onClick={returnToInspection}>
                <Icon name="arrowLeft" size={15} />Back
              </Button>
            )}
            {canManage && !assignedOnly && (
              <a href="#assigned-actions" className={buttonVariants({ variant: 'outline', size: 'sm' })}>
                Assigned actions
              </a>
            )}
          </>
        }
      />

      {error && <Alert tone="danger">{error}</Alert>}
      {message && !successModalOpen && <Alert tone="success">{message}</Alert>}

      <section className="border-y border-line">
        <div className="grid grid-cols-2 gap-4 py-4 sm:grid-cols-4">
          <SummaryStat label="Actions" value={String(actionCounts.total)} />
          <SummaryStat label="Open" value={String(openCount)} />
          <SummaryStat label="Overdue" value={String(overdueCount)} tone={overdueCount ? 'danger' : undefined} />
          <SummaryStat label="Closed" value={String(closedCount)} />
        </div>
      </section>

      {canManage && !assignedOnly && (
        <ActionCreateForm
          type={type}
          onTypeChange={(nextType) => { setType(nextType); setIncidentId('') }}
          siteId={siteId}
          onSiteChange={setSiteId}
          assigneeId={assigneeId}
          onAssigneeChange={setAssigneeId}
          dueAt={dueAt}
          onDueAtChange={setDueAt}
          incidentId={incidentId}
          onIncidentChange={setIncidentId}
          description={description}
          onDescriptionChange={setDescription}
          sites={activeSites}
          people={people}
          eligibleIncidents={eligibleIncidents}
          prefillIncident={actionPrefill ? {
            id: actionPrefill.incidentId,
            reference_number: actionPrefill.incidentReference,
            title: actionPrefill.incidentTitle || 'Linked investigation incident',
          } : null}
          incidentPage={incidentPage}
          totalEligibleIncidents={totalEligibleIncidents}
          onIncidentPageChange={setIncidentPage}
          busy={busy}
          loading={loading}
          onSubmit={(event) => void submit(event)}
        />
      )}

      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h2 className="font-display text-lg font-semibold tracking-tight text-foreground">{assignedOnly ? 'My assigned actions' : 'Action register'}</h2>
          <p className="text-sm text-muted">{filteredActions.length} of {totalActions} matching actions</p>
        </div>
        {assignedOnly && canViewAllAssignedActions && (
          <SegmentedControl
            label="Assigned action view"
            value={organizationActionsView ? 'organization' : 'mine'}
            onChange={(value) => {
              setPage(1)
              setOrganizationActionsView(value === 'organization')
              setResolutionAction(null)
            }}
            options={[{ value: 'mine', label: 'My assigned' }, { value: 'organization', label: 'Organization assigned' }]}
          />
        )}
      </div>

      <FilterBar
        actions={<Button variant="ghost" size="sm" onClick={() => { setPage(1); setActionTypeFilter('all'); setActionStatusFilter('all') }}>Reset filters</Button>}
      >
        <FilterField label="Action type">
          <Select value={actionTypeFilter} onChange={(event) => { setPage(1); setActionTypeFilter(event.target.value as 'all' | ActionType) }}>
            <option value="all">All action types</option>
            <option value="corrective">Corrective actions</option>
            <option value="preventive">Preventive actions</option>
            <option value="investigation">Investigations</option>
          </Select>
        </FilterField>
        <FilterField label="Action status">
          <Select value={actionStatusFilter} onChange={(event) => { setPage(1); setActionStatusFilter(event.target.value as 'all' | 'open' | 'overdue' | 'closed') }}>
            <option value="all">All statuses</option>
            <option value="open">Open actions</option>
            <option value="overdue">Overdue actions</option>
            <option value="closed">Closed actions</option>
          </Select>
        </FilterField>
      </FilterBar>

      <ActionRegister
        filteredActions={filteredActions}
        workspaceLoading={workspaceLoading}
        currentTime={currentTime}
        currentUserId={currentUserId}
        canManage={canManage}
        assignedOnly={assignedOnly}
        busy={busy}
        sites={sites}
        people={people}
        linkedIncidents={linkedIncidents}
        onToggleResolve={(action) => {
          setResolutionAction(action.id)
          setResolutionNotes('')
          setProofFile(null)
          setError('')
        }}
        onReassign={(action, nextAssigneeId) => void reassign(action, nextAssigneeId)}
        onViewProof={openProof}
      />
      <Pagination
        page={page}
        totalPages={Math.max(1, Math.ceil(totalActions / 20))}
        total={totalActions}
        itemLabel="actions"
        onPageChange={setPage}
      />

      <Dialog
        open={Boolean(proofAction)}
        onClose={() => {
          setProofAction(null)
          setProofDocument(null)
        }}
        title="Resolution proof"
        description={proofAction?.description}
        className="sm:max-w-xl"
      >
        {proofAction && <div className="grid gap-4">
          <div className="grid gap-1">
            <span className="text-xs font-semibold uppercase tracking-wide text-muted">Resolution details</span>
            <p className="whitespace-pre-wrap text-sm text-foreground">{proofAction.resolution_notes || 'No resolution details were recorded.'}</p>
          </div>
          <dl className="grid gap-3 rounded-xl border border-line p-3 text-sm sm:grid-cols-2">
            <div className="grid gap-0.5">
              <dt className="text-xs text-muted">Resolved by</dt>
              <dd className="text-foreground">{people.find((person) => person.id === proofAction.resolved_by)?.full_name || 'Unknown user'}</dd>
            </div>
            <div className="grid gap-0.5">
              <dt className="text-xs text-muted">Resolved at</dt>
              <dd className="text-foreground">{proofAction.resolved_at ? new Date(proofAction.resolved_at).toLocaleString() : 'Not recorded'}</dd>
            </div>
            <div className="grid gap-0.5 sm:col-span-2">
              <dt className="text-xs text-muted">Attachments</dt>
              <dd className="grid gap-2 text-foreground">
                {visibleProofAttachments.length
                  ? visibleProofAttachments.map((attachment) => (
                      <div key={attachment.id} className="flex items-center justify-between gap-3">
                        <span className="min-w-0 truncate text-sm">{attachment.original_filename}</span>
                        <Button
                          type="button"
                          size="sm"
                          variant="ghost"
                          loading={openingAttachmentId === attachment.id}
                          onClick={() => void viewProofAttachment(attachment)}
                        >
                          View
                        </Button>
                      </div>
                    ))
                  : <span className="text-muted">No attachment</span>}
              </dd>
            </div>
          </dl>
          <div className="flex flex-wrap justify-end gap-2 border-t border-line pt-4">
            <Button type="button" variant="outline" size="sm" onClick={() => {
              setProofAction(null)
              setProofDocument(null)
            }}>Close</Button>
            <Button
              type="button"
              size="sm"
              disabled={!visibleProofAttachments[0]}
              loading={Boolean(visibleProofAttachments[0] && openingAttachmentId === visibleProofAttachments[0].id)}
              onClick={() => visibleProofAttachments[0] && void viewProofAttachment(visibleProofAttachments[0])}
            >
              View attachment
            </Button>
          </div>
        </div>}
      </Dialog>

      {proofDocument && (
        <Suspense fallback={null}>
          <DocumentViewerDialog
            file={proofDocument}
            onClose={() => setProofDocument(null)}
            description="Action resolution attachment"
          />
        </Suspense>
      )}

      <Dialog
        open={Boolean(resolutionTarget)}
        onClose={closeResolution}
        closeOnBackdrop={!busy}
        closeOnEscape={!busy}
        title="Resolve action"
        description={resolutionTarget?.description}
        className="sm:max-w-xl"
      >
        {resolutionTarget && <div className="grid gap-4">
          {linkedIncidents.find((incident) => incident.id === resolutionTarget.incident_id)?.is_anonymous && (
            <Alert tone="warning">Do not include names or details that could identify you.</Alert>
          )}
          <Field label="Resolution details" htmlFor="action-resolution-notes" required>
            <Textarea
              id="action-resolution-notes"
              rows={4}
              value={resolutionNotes}
              onChange={(event) => setResolutionNotes(event.target.value)}
              disabled={busy}
              placeholder="What was done to resolve this action?"
            />
          </Field>
          <Field label="Photo or document evidence" required hint="JPG, PNG, WebP, or PDF up to 10 MB.">
            <FileUpload
              files={proofFiles}
              onFilesSelected={(files) => setProofFile(files[0] || null)}
              onRemove={() => setProofFile(null)}
              accept="image/jpeg,image/png,image/webp,application/pdf"
              maxSizeMb={10}
              variant="dropzone"
              label="Upload resolution proof"
              disabled={busy}
            />
          </Field>
          {error && <Alert tone="danger">{error}</Alert>}
          <div className="flex flex-wrap justify-end gap-2 border-t border-line pt-4">
            <Button type="button" variant="outline" size="sm" onClick={closeResolution} disabled={busy}>Cancel</Button>
            <Button
              type="button"
              size="sm"
              loading={busy}
              disabled={!resolutionNotes.trim() || !proofFile}
              onClick={() => void resolve(resolutionTarget)}
            >
              Confirm resolution
            </Button>
          </div>
        </div>}
      </Dialog>

      <ActionSuccessModal
        open={successModalOpen}
        onClose={() => {
          setSuccessModalOpen(false)
          setCreatedActionId(null)
        }}
        onViewInRegister={() => {
          if (createdActionId) {
            setSuccessModalOpen(false)
            setCreatedActionId(null)
            window.location.hash = `#corrective-actions?action=${createdActionId}`
          }
        }}
      />
    </div>
  )
}
