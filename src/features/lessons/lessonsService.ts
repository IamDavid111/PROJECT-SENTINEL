import type { SupabaseClient } from '@supabase/supabase-js'

export type LessonListItem = {
  id: string
  title: string
  published_at: string | null
  incident_date: string | null
  site_name: string | null
  department_id: string | null
  category: string | null
  severity: string | null
  is_read?: boolean
  total_count?: number
  created_at?: string
  facility?: string | null
  attachment_count?: number
  blank_key_fields?: number
}

export type LessonAttachment = {
  id: string
  file_name: string
  file_type: string | null
}

export type LessonDetail = {
  id: string
  organization_id: string
  investigation_id: string
  title: string
  status: 'pending_approval' | 'published' | 'rejected' | 'unpublished'
  category: string | null
  severity: string | null
  site_id: string | null
  site_name: string | null
  department_id: string | null
  department_name: string | null
  facility: string | null
  incident_date: string | null
  scope_summary: string | null
  conclusions: string | null
  immediate_causes: string | null
  recommendations: string | null
  lessons_learned_text: string | null
  what_happened: string | null
  what_went_wrong: string | null
  created_at: string
  published_at: string | null
  approved_by: string | null
  rejected_reason: string | null
  unpublished_reason: string | null
  attachments_hidden: boolean
}

export type LessonDetailResult = {
  lesson: LessonDetail
  attachments: LessonAttachment[]
  is_read: boolean
  read_at: string | null
  can_approve: boolean
}

export type LessonReaders = {
  read_count: number
  total_users: number | null
  scope_label: string | null
  users: Array<{ user_id: string; full_name: string; read_at: string }>
}

export type LessonFilters = {
  search: string
  siteId: string
  departmentId: string
  category: string
  severity: string
  dateFrom: string
  dateTo: string
  page: number
}

export type LessonAttachmentUrl = {
  signedUrl: string
  expiresIn: number
  fileName: string
}

export type BulkLessonResult = {
  processed: number
  skipped: number
  failed: number
  next_lesson_id: string | null
  has_more: boolean
}

export type BulkLessonPreview = {
  count: number
  attachment_count: number
  lessons_with_attachments: number
  blank_key_fields: number
}

export async function listPublishedLessons(
  client: SupabaseClient,
  organizationId: string,
  filters: LessonFilters,
) {
  const { data, error } = await client.rpc('list_published_lessons', {
    p_organization_id: organizationId,
    p_search: filters.search.trim() || null,
    p_site_id: filters.siteId || null,
    p_department_id: filters.departmentId || null,
    p_category: filters.category || null,
    p_severity: filters.severity || null,
    p_date_from: filters.dateFrom || null,
    p_date_to: filters.dateTo || null,
    p_page: filters.page,
    p_page_size: 20,
  })
  if (error) throw new Error('Unable to load published lessons.')
  const rows = (data || []) as LessonListItem[]
  return { rows, total: Number(rows[0]?.total_count || 0) }
}

export async function listPendingLessons(
  client: SupabaseClient,
  organizationId: string,
  filters: LessonFilters,
) {
  const { data, error } = await client.rpc('list_pending_lessons', {
    p_organization_id: organizationId,
    p_search: filters.search.trim() || null,
    p_page: filters.page,
    p_page_size: 20,
    p_site_id: filters.siteId || null,
    p_department_id: filters.departmentId || null,
    p_category: filters.category || null,
    p_severity: filters.severity || null,
    p_date_from: filters.dateFrom || null,
    p_date_to: filters.dateTo || null,
  })
  if (error) throw new Error('Unable to load lessons awaiting approval.')
  const rows = (data || []) as LessonListItem[]
  return { rows, total: Number(rows[0]?.total_count || 0) }
}

export async function getLessonDetail(client: SupabaseClient, lessonId: string) {
  const { data, error } = await client.rpc('get_lesson_detail', {
    p_lesson_id: lessonId,
  })
  if (error || !data) throw new Error('This lesson is unavailable.')
  return data as LessonDetailResult
}

export async function getLessonReaders(client: SupabaseClient, lessonId: string) {
  const { data, error } = await client.rpc('get_lesson_readers', {
    p_lesson_id: lessonId,
  })
  if (error || !data) throw new Error('Unable to load lesson readers.')
  return data as LessonReaders
}

export async function touchLessonsVisit(client: SupabaseClient) {
  const { error } = await client.rpc('touch_lessons_learned_visit')
  if (error) throw new Error('Unable to update the Lessons Learned visit time.')
}

export async function getLessonAttachmentUrl(client: SupabaseClient, attachmentId: string) {
  const { data, error } = await client.functions.invoke<LessonAttachmentUrl>(
    'get_lesson_attachment_url',
    { body: { attachmentId } },
  )
  if (error || !data?.signedUrl) throw new Error('Unable to access this attachment.')
  return data
}

export async function downloadLessonAttachment(
  client: SupabaseClient,
  attachment: LessonAttachment,
) {
  const result = await getLessonAttachmentUrl(client, attachment.id)
  const response = await fetch(result.signedUrl)
  if (!response.ok) throw new Error('Unable to download this attachment.')
  const blob = await response.blob()
  const url = URL.createObjectURL(blob)
  const anchor = document.createElement('a')
  anchor.href = url
  anchor.download = result.fileName || attachment.file_name
  anchor.click()
  window.setTimeout(() => URL.revokeObjectURL(url), 0)
}

export async function editLesson(
  client: SupabaseClient,
  lessonId: string,
  fields: Partial<LessonDetail>,
) {
  const allowedFields = [
    'title', 'category', 'severity', 'site_id', 'department_id',
    'facility', 'incident_date', 'scope_summary', 'conclusions',
    'immediate_causes', 'recommendations', 'lessons_learned_text',
    'what_happened', 'what_went_wrong',
  ] as const
  const payload = Object.fromEntries(
    allowedFields.map((key) => [key, fields[key] ?? null]),
  )
  const { error } = await client.rpc('edit_lesson', {
    p_lesson_id: lessonId,
    p_fields: payload,
  })
  if (error) throw new Error('Unable to save this lesson.')
}

export async function approveLesson(
  client: SupabaseClient,
  lessonId: string,
  attachmentsReviewed: boolean,
) {
  const { error } = await client.rpc('approve_lesson', {
    p_lesson_id: lessonId,
    p_attachments_reviewed: attachmentsReviewed,
  })
  if (error) throw new Error('Unable to approve this lesson.')
}

export async function rejectLesson(client: SupabaseClient, lessonId: string, reason: string) {
  const { error } = await client.rpc('reject_lesson', {
    p_lesson_id: lessonId,
    p_reason: reason,
  })
  if (error) throw new Error('Unable to reject this lesson.')
}

export async function unpublishLesson(client: SupabaseClient, lessonId: string, reason: string) {
  const { error } = await client.rpc('unpublish_lesson', {
    p_lesson_id: lessonId,
    p_reason: reason,
  })
  if (error) throw new Error('Unable to unpublish this lesson.')
}

export async function removeLessonAttachment(
  client: SupabaseClient,
  lessonId: string,
  attachmentId: string,
) {
  const { error } = await client.rpc('remove_attachment_from_lesson', {
    p_lesson_id: lessonId,
    p_attachment_id: attachmentId,
  })
  if (error) throw new Error('Unable to unlink this attachment.')
}

export async function markLessonRead(client: SupabaseClient, lessonId: string) {
  const { error } = await client.rpc('mark_lesson_read', {
    p_lesson_id: lessonId,
  })
  if (error) throw new Error('Unable to save the read confirmation.')
}

function selectionFilter(filters: LessonFilters) {
  return {
    search: filters.search.trim(),
    siteId: filters.siteId,
    departmentId: filters.departmentId,
    category: filters.category,
    severity: filters.severity,
    dateFrom: filters.dateFrom,
    dateTo: filters.dateTo,
  }
}

export async function previewBulkLessons(
  client: SupabaseClient,
  organizationId: string,
  lessonIds: string[],
  filter: LessonFilters | null,
) {
  const { data, error } = await client.rpc('get_bulk_pending_lesson_selection', {
    p_organization_id: organizationId,
    p_lesson_ids: lessonIds.length ? lessonIds : null,
    p_filter: filter ? selectionFilter(filter) : null,
  })
  if (error || !data) throw new Error('Unable to prepare the selected lessons.')
  return data as BulkLessonPreview
}

export async function bulkApproveLessons(
  client: SupabaseClient,
  organizationId: string,
  lessonIds: string[],
  filter: LessonFilters | null,
  hideAttachments: boolean,
  onProgress: (completed: number) => void,
) {
  let completed = 0
  const totals = { processed: 0, skipped: 0, failed: 0 }
  for (let index = 0; index < lessonIds.length; index += 200) {
    const { data, error } = await client.rpc('bulk_approve_lessons', {
      p_organization_id: organizationId,
      p_lesson_ids: lessonIds.slice(index, index + 200),
      p_filter: null,
      p_after_lesson_id: null,
      p_attachments_reviewed: true,
      p_publish_without_attachments: hideAttachments,
    })
    if (error || !data) throw new Error('Unable to approve the selected lessons.')
    const result = data as BulkLessonResult
    totals.processed += result.processed
    totals.skipped += result.skipped
    totals.failed += result.failed
    completed += result.processed + result.skipped + result.failed
    onProgress(completed)
  }
  if (filter) {
    let after: string | null = null
    let hasMore = true
    while (hasMore) {
      const { data, error } = await client.rpc('bulk_approve_lessons', {
        p_organization_id: organizationId,
        p_lesson_ids: null,
        p_filter: selectionFilter(filter),
        p_after_lesson_id: after,
        p_attachments_reviewed: true,
        p_publish_without_attachments: hideAttachments,
      })
      if (error || !data) throw new Error('Unable to approve all matching lessons.')
      const result = data as BulkLessonResult
      totals.processed += result.processed
      totals.skipped += result.skipped
      totals.failed += result.failed
      completed += result.processed + result.skipped + result.failed
      onProgress(completed)
      after = result.next_lesson_id
      hasMore = result.has_more
    }
  }
  return totals
}

export async function bulkRejectLessons(
  client: SupabaseClient,
  organizationId: string,
  lessonIds: string[],
  filter: LessonFilters | null,
  reason: string,
  onProgress: (completed: number) => void,
) {
  let completed = 0
  const totals = { processed: 0, skipped: 0, failed: 0 }
  for (let index = 0; index < lessonIds.length; index += 200) {
    const { data, error } = await client.rpc('bulk_reject_lessons', {
      p_organization_id: organizationId,
      p_reason: reason,
      p_lesson_ids: lessonIds.slice(index, index + 200),
      p_filter: null,
      p_after_lesson_id: null,
    })
    if (error || !data) throw new Error('Unable to reject the selected lessons.')
    const result = data as BulkLessonResult
    totals.processed += result.processed
    totals.skipped += result.skipped
    totals.failed += result.failed
    completed += result.processed + result.skipped + result.failed
    onProgress(completed)
  }
  if (filter) {
    let after: string | null = null
    let hasMore = true
    while (hasMore) {
      const { data, error } = await client.rpc('bulk_reject_lessons', {
        p_organization_id: organizationId,
        p_reason: reason,
        p_lesson_ids: null,
        p_filter: selectionFilter(filter),
        p_after_lesson_id: after,
      })
      if (error || !data) throw new Error('Unable to reject all matching lessons.')
      const result = data as BulkLessonResult
      totals.processed += result.processed
      totals.skipped += result.skipped
      totals.failed += result.failed
      completed += result.processed + result.skipped + result.failed
      onProgress(completed)
      after = result.next_lesson_id
      hasMore = result.has_more
    }
  }
  return totals
}

export async function publishLessonAttachments(client: SupabaseClient, lessonId: string) {
  const { error } = await client.rpc('set_lesson_attachments_hidden', {
    p_lesson_id: lessonId,
    p_hidden: false,
  })
  if (error) throw new Error('Unable to publish this lesson’s attachments.')
}
