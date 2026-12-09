import { lazy, Suspense, useMemo, useState } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQuery, useQueryClient } from '@tanstack/react-query'

import {
  Alert,
  Button,
  Card,
  Checkbox,
  ConfirmDialog,
  Dialog,
  Field,
  Input,
  PageHeader,
  Select,
  Skeleton,
  Textarea,
} from '../../components/ui'
import type { DocumentViewerFile } from '../../components/ui/document-viewer-dialog'
import {
  approveLesson,
  downloadLessonAttachment,
  editLesson,
  getLessonAttachmentUrl,
  getLessonDetail,
  getLessonReaders,
  markLessonRead,
  publishLessonAttachments,
  rejectLesson,
  removeLessonAttachment,
  unpublishLesson,
  type LessonAttachment,
  type LessonDetail,
} from './lessonsService'
import { useLessonFilters, useTouchLessonsVisit } from './useLessons'

const DocumentViewerDialog = lazy(() => import('../../components/ui/document-viewer-dialog'))

const editableFields = [
  'title', 'what_happened', 'what_went_wrong', 'scope_summary', 'conclusions',
  'immediate_causes', 'recommendations', 'lessons_learned_text',
] as const

function TextSection({ title, value }: { title: string; value: string | null }) {
  if (!value?.trim()) return null
  return (
    <section className="grid gap-2">
      <h2 className="font-display text-lg font-semibold text-foreground">{title}</h2>
      <p className="whitespace-pre-wrap text-sm leading-6 text-muted">{value}</p>
    </section>
  )
}

function LessonEditDialog({ lesson, open, onClose, client, organizationId, onSaved }: {
  lesson: LessonDetail
  open: boolean
  onClose: () => void
  client: SupabaseClient
  organizationId: string
  onSaved: () => Promise<void>
}) {
  const [draft, setDraft] = useState<Partial<LessonDetail>>(lesson)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState('')
  const options = useLessonFilters(client, organizationId)
  const update = (field: keyof LessonDetail, value: string | null) => {
    setDraft((current) => ({ ...current, [field]: value }))
  }
  const save = async () => {
    setSaving(true)
    setError('')
    try {
      await editLesson(client, lesson.id, draft)
      await onSaved()
      onClose()
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : 'Unable to save this lesson.')
    } finally {
      setSaving(false)
    }
  }
  return (
    <Dialog
      open={open}
      onClose={onClose}
      title="Edit Lessons Learned"
      description="Keep it short and no-blame: a few lines, focused on systems and controls. Remove names of people."
      className="max-w-4xl"
      footer={
        <>
          <Button variant="outline" size="sm" onClick={onClose} disabled={saving}>Cancel</Button>
          <Button size="sm" onClick={() => void save()} loading={saving}>Save changes</Button>
        </>
      }
    >
      <div className="grid max-h-[70vh] gap-4 overflow-y-auto pr-1">
        {error && <Alert tone="danger">{error}</Alert>}
        <Field label="Title" required>
          <Input value={draft.title || ''} onChange={(event) => update('title', event.target.value)} />
        </Field>
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Category">
            <Select value={draft.category || ''} onChange={(event) => update('category', event.target.value || null)}>
              <option value="">Not set</option>
              {options.categories.map((item) => <option key={item} value={item}>{item}</option>)}
            </Select>
          </Field>
          <Field label="Severity">
            <Select value={draft.severity || ''} onChange={(event) => update('severity', event.target.value || null)}>
              <option value="">Not set</option>
              {options.severities.map((item) => <option key={item} value={item}>{item}</option>)}
            </Select>
          </Field>
          <Field label="Site">
            <Select value={draft.site_id || ''} onChange={(event) => update('site_id', event.target.value || null)}>
              <option value="">Not set</option>
              {options.sites.map((site) => <option key={site.id} value={site.id}>{site.name}</option>)}
            </Select>
          </Field>
          <Field label="Department">
            <Select value={draft.department_id || ''} onChange={(event) => update('department_id', event.target.value || null)}>
              <option value="">Not set</option>
              {options.departments.map((department) => <option key={department.id} value={department.id}>{department.name}</option>)}
            </Select>
          </Field>
        </div>
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Facility / area">
            <Input value={draft.facility || ''} onChange={(event) => update('facility', event.target.value)} />
          </Field>
          <Field label="Incident date">
            <Input type="date" value={draft.incident_date?.slice(0, 10) || ''} onChange={(event) => update('incident_date', event.target.value ? `${event.target.value}T00:00:00.000Z` : null)} />
          </Field>
        </div>
        {editableFields.filter((field) => field !== 'title').map((field) => (
          <Field key={field} label={{
            what_happened: 'What happened',
            what_went_wrong: 'What went wrong',
            scope_summary: 'Scope and summary',
            conclusions: 'Conclusions',
            immediate_causes: 'Immediate causes',
            recommendations: 'Practical recommendations',
            lessons_learned_text: 'Key lessons',
          }[field]}>
            <Textarea
              rows={4}
              value={String(draft[field] || '')}
              onChange={(event) => update(field, event.target.value)}
            />
          </Field>
        ))}
      </div>
    </Dialog>
  )
}

export function LessonDetailPage({ client, lessonId, organizationId, canApprove, canManage }: {
  client: SupabaseClient
  lessonId: string
  organizationId: string
  canApprove: boolean
  canManage: boolean
}) {
  const queryClient = useQueryClient()
  const [preview, setPreview] = useState<DocumentViewerFile | null>(null)
  const [viewerLoading, setViewerLoading] = useState(false)
  const [openingAttachmentId, setOpeningAttachmentId] = useState<string | null>(null)
  const [editing, setEditing] = useState(false)
  const [approveOpen, setApproveOpen] = useState(false)
  const [attachmentsReviewed, setAttachmentsReviewed] = useState(false)
  const [reasonAction, setReasonAction] = useState<'reject' | 'unpublish' | null>(null)
  const [reason, setReason] = useState('')
  const [removeAttachment, setRemoveAttachment] = useState<LessonAttachment | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  useTouchLessonsVisit(client, organizationId)

  const detail = useQuery({
    queryKey: ['lesson-detail', lessonId],
    queryFn: () => getLessonDetail(client, lessonId),
    enabled: Boolean(lessonId),
    staleTime: 60_000,
    refetchOnWindowFocus: true,
  })
  const readers = useQuery({
    queryKey: ['lesson-readers', lessonId],
    queryFn: () => getLessonReaders(client, lessonId),
    enabled: Boolean(lessonId && (canApprove || canManage) && detail.data),
    staleTime: 60_000,
    refetchOnWindowFocus: true,
  })

  const refresh = async () => {
    await Promise.all([
      queryClient.invalidateQueries({ queryKey: ['lesson-detail', lessonId] }),
      queryClient.invalidateQueries({ queryKey: ['lesson-readers', lessonId] }),
      queryClient.invalidateQueries({ queryKey: ['lessons-learned'] }),
      queryClient.invalidateQueries({ queryKey: ['legal-compliance-summary'] }),
    ])
  }

  const viewAttachment = async (attachment: LessonAttachment) => {
    setPreview({
      url: '',
      filename: attachment.file_name,
      mimeType: attachment.file_type,
    })
    setViewerLoading(true)
    setOpeningAttachmentId(attachment.id)
    setError('')
    try {
      const signed = await getLessonAttachmentUrl(client, attachment.id)
      setPreview({
        url: signed.signedUrl,
        filename: signed.fileName || attachment.file_name,
        mimeType: attachment.file_type,
      })
      setViewerLoading(false)
    } catch (caught) {
      setPreview(null)
      setViewerLoading(false)
      setError(caught instanceof Error ? caught.message : 'Unable to open this attachment.')
    } finally {
      setOpeningAttachmentId(null)
    }
  }

  const downloadAttachment = async (attachment: LessonAttachment) => {
    setOpeningAttachmentId(attachment.id)
    setError('')
    try {
      await downloadLessonAttachment(client, attachment)
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : 'Unable to download this attachment.')
    } finally {
      setOpeningAttachmentId(null)
    }
  }

  const runWorkflow = async (action: () => Promise<void>, onSuccess: () => void) => {
    setBusy(true)
    setError('')
    try {
      await action()
      await refresh()
      onSuccess()
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : 'Unable to update this lesson.')
    } finally {
      setBusy(false)
    }
  }

  const incidentDetails = useMemo(() => detail.data ? [
    { label: 'Incident date', value: detail.data.lesson.incident_date ? new Date(detail.data.lesson.incident_date).toLocaleDateString() : null },
    { label: 'Category', value: detail.data.lesson.category },
    { label: 'Severity', value: detail.data.lesson.severity },
    { label: 'Site', value: detail.data.lesson.site_name },
    { label: 'Department', value: detail.data.lesson.department_name },
    { label: 'Facility / area', value: detail.data.lesson.facility },
  ].filter((item) => item.value) : [], [detail.data])

  if (detail.isPending) {
    return <div className="grid gap-4"><Skeleton className="h-24 rounded-card" /><Skeleton className="h-64 rounded-card" /><Skeleton className="h-40 rounded-card" /></div>
  }
  if (detail.isError || !detail.data) {
    return <Alert tone="danger">This lesson is unavailable. Return to the Lessons Learned register and try again.</Alert>
  }

  const { lesson, attachments } = detail.data
  const canApproveLesson = canApprove && detail.data.can_approve
  const isPending = lesson.status === 'pending_approval' || lesson.status === 'rejected' || lesson.status === 'unpublished'

  return (
    <div className="grid gap-5">
      <PageHeader
        eyebrow="Lessons Learned"
        title={lesson.title}
        description={lesson.published_at ? `Published ${new Date(lesson.published_at).toLocaleDateString()}` : lesson.status.replaceAll('_', ' ')}
        actions={
          <div className="flex flex-wrap gap-2">
            <Button variant="outline" size="sm" onClick={() => {
              window.location.hash = canApprove && isPending ? '#lessons-learned?tab=pending' : '#lessons-learned'
            }}>Back</Button>
            {canApproveLesson && <Button variant="outline" size="sm" onClick={() => setEditing(true)}>Edit</Button>}
            {canApproveLesson && isPending && <Button size="sm" onClick={() => setApproveOpen(true)}>Approve</Button>}
            {canApproveLesson && lesson.status === 'pending_approval' && (
              <Button variant="outline" size="sm" onClick={() => setReasonAction('reject')}>Reject</Button>
            )}
            {canApproveLesson && lesson.status === 'published' && (
              <Button variant="outline" size="sm" onClick={() => setReasonAction('unpublish')}>Unpublish</Button>
            )}
            {canApproveLesson && lesson.status === 'published' && lesson.attachments_hidden && (
              <Button
                variant="outline"
                size="sm"
                loading={busy}
                onClick={() => void runWorkflow(
                  () => publishLessonAttachments(client, lesson.id),
                  () => {},
                )}
              >
                Publish attachments
              </Button>
            )}
          </div>
        }
      />
      {error && <Alert tone="danger">{error}</Alert>}
      {lesson.status !== 'published' && (
        <Alert tone={lesson.status === 'rejected' ? 'warning' : 'info'}>
          <strong className="font-medium">{lesson.status === 'rejected' ? 'Returned for revision' : lesson.status === 'unpublished' ? 'Unpublished' : 'Awaiting approval'}</strong>
          {lesson.rejected_reason && <p className="mt-1">{lesson.rejected_reason}</p>}
          {lesson.unpublished_reason && <p className="mt-1">{lesson.unpublished_reason}</p>}
        </Alert>
      )}

      <Card className="grid gap-6 p-5 shadow-none sm:p-6">
        {incidentDetails.length > 0 && (
          <section className="grid gap-3">
            <h2 className="font-display text-lg font-semibold text-foreground">Incident details</h2>
            <dl className="grid gap-3 text-sm sm:grid-cols-2 lg:grid-cols-3">
              {incidentDetails.map((item) => (
                <div key={item.label}>
                  <dt className="text-xs text-muted">{item.label}</dt>
                  <dd className="mt-0.5 text-foreground">{item.value}</dd>
                </div>
              ))}
            </dl>
          </section>
        )}
        <TextSection title="What happened" value={lesson.what_happened} />
        <TextSection title="What went wrong" value={lesson.what_went_wrong} />
        <TextSection title="Scope and summary" value={lesson.scope_summary} />
        <TextSection title="Conclusions" value={lesson.conclusions} />
        <TextSection title="Immediate causes" value={lesson.immediate_causes} />
        <TextSection title="Practical recommendations" value={lesson.recommendations} />
        <TextSection title="Key lessons" value={lesson.lessons_learned_text} />
      </Card>

      {attachments.length > 0 && (
        <Card className="grid gap-3 p-5 shadow-none sm:p-6">
          <h2 className="font-display text-lg font-semibold text-foreground">Attachments</h2>
          <div className="grid gap-3">
            {attachments.map((attachment) => (
              <div key={attachment.id} className="flex flex-col gap-3 rounded-xl border border-line p-4 sm:flex-row sm:items-center sm:justify-between">
                <div className="min-w-0">
                  <p className="truncate text-sm font-medium text-foreground">{attachment.file_name}</p>
                  <p className="text-xs text-muted">{attachment.file_type || 'Document'}</p>
                </div>
                <div className="flex flex-wrap gap-2">
                  <Button
                    variant="outline"
                    size="sm"
                    loading={openingAttachmentId === attachment.id}
                    onClick={() => void viewAttachment(attachment)}
                  >View</Button>
                  <Button
                    variant="outline"
                    size="sm"
                    disabled={openingAttachmentId === attachment.id}
                    onClick={() => void downloadAttachment(attachment)}
                  >Download</Button>
                  {canApproveLesson && (
                    <Button variant="ghost" size="sm" onClick={() => setRemoveAttachment(attachment)}>
                      Remove from lesson
                    </Button>
                  )}
                </div>
              </div>
            ))}
          </div>
        </Card>
      )}

      {(canApprove || canManage) && (
        <Card className="grid gap-3 p-5 shadow-none sm:p-6">
          <h2 className="font-display text-lg font-semibold text-foreground">Read by</h2>
          {readers.isPending ? <Skeleton className="h-20" /> : readers.isError ? (
            <p className="text-sm text-muted">Reader information is temporarily unavailable.</p>
          ) : (
            <>
              <p className="text-sm text-muted">
                {readers.data.read_count} read
                {readers.data.total_users !== null
                  ? ` of ${readers.data.total_users}${readers.data.scope_label ? ` in ${readers.data.scope_label}` : ''}`
                  : ''}
              </p>
              {readers.data.users.length > 0 && (
                <ul className="grid gap-2 text-sm sm:grid-cols-2">
                  {readers.data.users.map((reader) => (
                    <li key={reader.user_id} className="flex justify-between gap-3 border-b border-line pb-2">
                      <span>{reader.full_name}</span>
                      <span className="text-xs text-muted">{new Date(reader.read_at).toLocaleDateString()}</span>
                    </li>
                  ))}
                </ul>
              )}
            </>
          )}
        </Card>
      )}

      <Card className="p-5 shadow-none sm:p-6">
        <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
          <div>
            <h2 className="font-display text-lg font-semibold text-foreground">Read and understood</h2>
            <p className="mt-1 text-sm text-muted">Confirm after reviewing this lesson.</p>
          </div>
          {detail.data.is_read ? (
            <div className="flex items-center gap-2 text-sm font-medium text-success">
              <span aria-hidden="true">✓</span>
              Read{detail.data.read_at ? ` · ${new Date(detail.data.read_at).toLocaleDateString()}` : ''}
            </div>
          ) : (
            <Button
              size="sm"
              onClick={() => void runWorkflow(() => markLessonRead(client, lesson.id), () => {})}
              loading={busy}
            >Mark as read and understood</Button>
          )}
        </div>
      </Card>

      {editing && (
        <LessonEditDialog
          lesson={lesson}
          open
          onClose={() => setEditing(false)}
          client={client}
          organizationId={organizationId}
          onSaved={refresh}
        />
      )}

      <Dialog
        open={approveOpen}
        onClose={() => {
          setApproveOpen(false)
          setAttachmentsReviewed(false)
        }}
        title="Approve and publish lesson"
        description="This makes the lesson visible to everyone in the organization."
        footer={
          <>
            <Button variant="outline" size="sm" onClick={() => {
              setApproveOpen(false)
              setAttachmentsReviewed(false)
            }}>Cancel</Button>
            <Button
              size="sm"
              disabled={!attachmentsReviewed}
              loading={busy}
              onClick={() => void runWorkflow(
                () => approveLesson(client, lesson.id, attachmentsReviewed),
                () => {
                  setApproveOpen(false)
                  setAttachmentsReviewed(false)
                  window.location.hash = '#lessons-learned'
                },
              )}
            >Approve and publish</Button>
          </>
        }
      >
        <Checkbox
          checked={attachmentsReviewed}
          onChange={setAttachmentsReviewed}
          label="I have reviewed the attached documents and removed or checked them for personal names."
        />
      </Dialog>

      <Dialog
        open={Boolean(reasonAction)}
        onClose={() => {
          setReasonAction(null)
          setReason('')
        }}
        title={reasonAction === 'reject' ? 'Reject lesson' : 'Unpublish lesson'}
        description="A reason is required."
        footer={
          <>
            <Button variant="outline" size="sm" onClick={() => {
              setReasonAction(null)
              setReason('')
            }}>Cancel</Button>
            <Button
              size="sm"
              variant="danger"
              disabled={!reason.trim()}
              loading={busy}
              onClick={() => void runWorkflow(
                () => reasonAction === 'reject'
                  ? rejectLesson(client, lesson.id, reason)
                  : unpublishLesson(client, lesson.id, reason),
                () => {
                  setReasonAction(null)
                  setReason('')
                },
              )}
            >{reasonAction === 'reject' ? 'Reject' : 'Unpublish'}</Button>
          </>
        }
      >
        <Field label="Reason" required>
          <Textarea rows={4} value={reason} onChange={(event) => setReason(event.target.value)} />
        </Field>
      </Dialog>

      <ConfirmDialog
        open={Boolean(removeAttachment)}
        onClose={() => setRemoveAttachment(null)}
        onConfirm={() => removeAttachment && void runWorkflow(
          () => removeLessonAttachment(client, lesson.id, removeAttachment.id),
          () => setRemoveAttachment(null),
        )}
        title="Remove attachment from lesson"
        description="This only unlinks the attachment from Lessons Learned. The original investigation file will not be deleted."
        confirmLabel="Remove link"
        loading={busy}
      />

      {preview && (
        <Suspense fallback={null}>
          <DocumentViewerDialog
            file={preview}
            loading={viewerLoading}
            onClose={() => {
              setPreview(null)
              setViewerLoading(false)
            }}
            description="Lessons Learned attachment"
          />
        </Suspense>
      )}
    </div>
  )
}
