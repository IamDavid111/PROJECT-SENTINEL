import { useMemo, useState } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQuery, useQueryClient } from '@tanstack/react-query'

import {
  Alert,
  Badge,
  Button,
  Card,
  Checkbox,
  DataTable,
  Dialog,
  EmptyState,
  Field,
  Input,
  PageHeader,
  Pagination,
  SearchField,
  Select,
  Skeleton,
  Tabs,
  Textarea,
  type DataTableColumn,
} from '../../components/ui'
import { useLessonFilters, useTouchLessonsVisit } from './useLessons'
import {
  bulkApproveLessons,
  bulkRejectLessons,
  listPendingLessons,
  listPublishedLessons,
  previewBulkLessons,
  type BulkLessonPreview,
  type LessonFilters,
  type LessonListItem,
} from './lessonsService'

const initialFilters: LessonFilters = {
  search: '',
  siteId: '',
  departmentId: '',
  category: '',
  severity: '',
  dateFrom: '',
  dateTo: '',
  page: 1,
}

function formatDate(value: string | null | undefined) {
  if (!value) return '—'
  const parsed = new Date(value)
  return Number.isNaN(parsed.getTime()) ? '—' : parsed.toLocaleDateString()
}

function filterKey(filters: LessonFilters) {
  return JSON.stringify({
    search: filters.search,
    siteId: filters.siteId,
    departmentId: filters.departmentId,
    category: filters.category,
    severity: filters.severity,
    dateFrom: filters.dateFrom,
    dateTo: filters.dateTo,
  })
}

export function LessonsLearnedPage({ client, organizationId, canApprove }: {
  client: SupabaseClient
  organizationId: string
  canApprove: boolean
}) {
  const queryClient = useQueryClient()
  const [activeTab, setActiveTab] = useState<'published' | 'pending'>(() =>
    canApprove && new URLSearchParams(window.location.hash.split('?')[1] || '').get('tab') === 'pending'
      ? 'pending'
      : 'published')
  const [filters, setFilters] = useState(initialFilters)
  const [pendingFilters, setPendingFilters] = useState(initialFilters)
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set())
  const [excludedScopeIds, setExcludedScopeIds] = useState<Set<string>>(new Set())
  const [selectionScope, setSelectionScope] = useState<{ filters: LessonFilters; key: string; total: number } | null>(null)
  const [bulkAction, setBulkAction] = useState<'approve' | 'reject' | null>(null)
  const [bulkPreview, setBulkPreview] = useState<BulkLessonPreview | null>(null)
  const [bulkPreviewLoading, setBulkPreviewLoading] = useState(false)
  const [attachmentsReviewed, setAttachmentsReviewed] = useState(false)
  const [publishWithoutAttachments, setPublishWithoutAttachments] = useState(false)
  const [bulkReason, setBulkReason] = useState('')
  const [bulkBusy, setBulkBusy] = useState(false)
  const [bulkProgress, setBulkProgress] = useState(0)
  const [bulkMessage, setBulkMessage] = useState('')
  const [bulkError, setBulkError] = useState('')
  const filterOptions = useLessonFilters(client, organizationId)
  useTouchLessonsVisit(client, organizationId)

  const published = useQuery({
    queryKey: ['lessons-learned', 'published', organizationId, filters],
    queryFn: () => listPublishedLessons(client, organizationId, filters),
    enabled: activeTab === 'published' && Boolean(organizationId),
    staleTime: 60_000,
    refetchOnWindowFocus: true,
  })
  const pending = useQuery({
    queryKey: ['lessons-learned', 'pending', organizationId, pendingFilters],
    queryFn: () => listPendingLessons(client, organizationId, pendingFilters),
    enabled: activeTab === 'pending' && canApprove && Boolean(organizationId),
    staleTime: 30_000,
    refetchOnWindowFocus: true,
  })

  const updateFilter = (
    setter: typeof setFilters,
    key: keyof LessonFilters,
    value: string | number,
  ) => setter((current) => ({
    ...current,
    [key]: value,
    page: key === 'page' ? Number(value) : 1,
  }))

  const currentPendingFilterKey = filterKey(pendingFilters)
  const currentScopeActive = selectionScope?.key === currentPendingFilterKey
  const selectedCount = Math.max(
    0,
    (selectionScope?.total || 0) - excludedScopeIds.size + selectedIds.size,
  )

  const isSelected = (lessonId: string) =>
    currentScopeActive
      ? !excludedScopeIds.has(lessonId)
      : selectedIds.has(lessonId)

  const toggleSelected = (lessonId: string) => {
    setBulkMessage('')
    if (currentScopeActive) {
      setExcludedScopeIds((current) => {
        const next = new Set(current)
        if (next.has(lessonId)) next.delete(lessonId)
        else next.add(lessonId)
        return next
      })
      return
    }
    setSelectedIds((current) => {
      const next = new Set(current)
      if (next.has(lessonId)) next.delete(lessonId)
      else next.add(lessonId)
      return next
    })
  }

  const clearSelection = () => {
    setSelectedIds(new Set())
    setExcludedScopeIds(new Set())
    setSelectionScope(null)
  }

  const pendingRows = pending.data?.rows || []
  const pageFullySelected = Boolean(pendingRows.length)
    && pendingRows.every((row) => isSelected(row.id))
  const selectPage = () => {
    if (!pendingRows.length) return
    if (currentScopeActive) {
      setExcludedScopeIds((current) => {
        const next = new Set(current)
        for (const row of pendingRows) {
          if (pageFullySelected) next.add(row.id)
          else next.delete(row.id)
        }
        return next
      })
      return
    }
    setSelectedIds((current) => {
      const next = new Set(current)
      for (const row of pendingRows) {
        if (pageFullySelected) next.delete(row.id)
        else next.add(row.id)
      }
      return next
    })
  }

  const selectAllMatching = () => {
    if (!pending.data?.total) return
    setSelectedIds(new Set())
    setExcludedScopeIds(new Set())
    setSelectionScope({
      filters: { ...pendingFilters },
      key: currentPendingFilterKey,
      total: pending.data.total,
    })
  }

  const openBulkDialog = async (action: 'approve' | 'reject') => {
    if (!selectedCount) return
    setBulkAction(action)
    setBulkError('')
    setBulkMessage('')
    setBulkPreviewLoading(true)
    setAttachmentsReviewed(false)
    setBulkReason('')
    try {
      const preview = await previewBulkLessons(
        client,
        organizationId,
        [...selectedIds],
        selectionScope?.filters || null,
      )
      setBulkPreview(preview)
      setPublishWithoutAttachments(preview.lessons_with_attachments > 0)
    } catch (caught) {
      setBulkError(caught instanceof Error ? caught.message : 'Unable to prepare the selected lessons.')
    } finally {
      setBulkPreviewLoading(false)
    }
  }

  const runBulkAction = async () => {
    if (!bulkAction || !bulkPreview || bulkBusy) return
    setBulkBusy(true)
    setBulkError('')
    setBulkProgress(0)
    try {
      const actionIds = [...selectedIds]
      const result = bulkAction === 'approve'
        ? await bulkApproveLessons(
          client,
          organizationId,
          actionIds,
          selectionScope?.filters || null,
          publishWithoutAttachments,
          setBulkProgress,
        )
        : await bulkRejectLessons(
          client,
          organizationId,
          actionIds,
          selectionScope?.filters || null,
          bulkReason,
          setBulkProgress,
        )
      setBulkMessage(
        `${result.processed} ${result.processed === 1 ? 'lesson' : 'lessons'} ${bulkAction === 'approve' ? 'approved' : 'rejected'}.`
        + (result.skipped ? ` ${result.skipped} skipped because they changed status.` : '')
        + (result.failed ? ` ${result.failed} could not be completed.` : ''),
      )
      clearSelection()
      setBulkAction(null)
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['lessons-learned', 'pending', organizationId] }),
        queryClient.invalidateQueries({ queryKey: ['lesson-counts', organizationId] }),
      ])
    } catch (caught) {
      setBulkError(caught instanceof Error ? caught.message : 'Unable to complete the bulk action.')
    } finally {
      setBulkBusy(false)
    }
  }

  const columns = useMemo<DataTableColumn<LessonListItem>[]>(() => [
    {
      id: 'title',
      header: 'Lesson',
      cell: (row) => (
        <a href={`#lessons-learned/${row.id}`} className="grid min-w-[220px] gap-1 text-left hover:text-brand-dark">
          <strong className="font-medium text-foreground">{row.title}</strong>
          <span className="text-xs text-muted">
            {row.is_read === false ? <Badge tone="info">Unread</Badge> : row.is_read ? 'Read' : 'Awaiting approval'}
          </span>
        </a>
      ),
    },
    {
      id: 'date',
      header: 'Date',
      cell: (row) => <span className="text-sm">{formatDate(row.incident_date || row.published_at)}</span>,
    },
    {
      id: 'site',
      header: 'Site / department',
      cell: (row) => (
        <div className="grid min-w-[150px] gap-0.5">
          <span className="text-sm">{row.site_name || 'Organization-wide'}</span>
          <span className="text-xs text-muted">{row.department_id || '—'}</span>
        </div>
      ),
    },
    { id: 'category', header: 'Category', cell: (row) => <span className="text-sm">{row.category || '—'}</span> },
    { id: 'severity', header: 'Severity', cell: (row) => <span className="text-sm">{row.severity || '—'}</span> },
  ], [])

  const pendingColumns: DataTableColumn<LessonListItem>[] = [
    {
      id: 'select',
      header: (
        <Checkbox
          checked={pageFullySelected}
          onChange={selectPage}
          label={<span className="sr-only">Select all lessons on this page</span>}
        />
      ),
      cell: (row) => (
        <Checkbox
          checked={isSelected(row.id)}
          onChange={() => toggleSelected(row.id)}
          label={<span className="sr-only">Select {row.title}</span>}
        />
      ),
    },
    ...columns,
  ]

  const renderList = (
    query: typeof published | typeof pending,
    total: number,
    page: number,
    onPageChange: (page: number) => void,
    pendingList = false,
  ) => {
    if (query.isPending) return <Skeleton className="h-64 rounded-card" />
    if (query.isError) return <Alert tone="danger">Unable to load Lessons Learned. Please refresh and try again.</Alert>
    if (!query.data?.rows.length) {
      return (
        <EmptyState
          icon="knowledge"
          title={pendingList ? 'No lessons awaiting approval' : 'No lessons published yet'}
          description={pendingList
            ? 'New completed investigations will appear here for review.'
            : 'Approved learning will appear here for your organization.'}
        />
      )
    }
    return (
      <DataTable
        columns={pendingList ? pendingColumns : columns}
        rows={query.data.rows}
        rowKey={(row) => row.id}
        pagination={
          <div className="border-t border-line px-4 py-3">
            <Pagination
              page={page}
              totalPages={Math.max(1, Math.ceil(total / 20))}
              total={total}
              itemLabel="lessons"
              onPageChange={onPageChange}
            />
          </div>
        }
      />
    )
  }

  const filterControls = (values: LessonFilters, setter: typeof setFilters) => (
    <Card className="grid gap-3 p-4 shadow-none">
      <SearchField
        value={values.search}
        onChange={(value) => updateFilter(setter, 'search', value)}
        placeholder="Search lesson title"
        label="Search lessons"
        debounceMs={300}
      />
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
        <Select aria-label="Filter by site" value={values.siteId} onChange={(event) => updateFilter(setter, 'siteId', event.target.value)}>
          <option value="">All sites</option>
          {filterOptions.sites.map((site) => <option key={site.id} value={site.id}>{site.name}</option>)}
        </Select>
        <Select aria-label="Filter by department" value={values.departmentId} onChange={(event) => updateFilter(setter, 'departmentId', event.target.value)}>
          <option value="">All departments</option>
          {filterOptions.departments.map((department) => <option key={department.id} value={department.id}>{department.name}</option>)}
        </Select>
        <Select aria-label="Filter by category" value={values.category} onChange={(event) => updateFilter(setter, 'category', event.target.value)}>
          <option value="">All categories</option>
          {filterOptions.categories.map((category) => <option key={category} value={category}>{category}</option>)}
        </Select>
        <Select aria-label="Filter by severity" value={values.severity} onChange={(event) => updateFilter(setter, 'severity', event.target.value)}>
          <option value="">All severities</option>
          {filterOptions.severities.map((severity) => <option key={severity} value={severity}>{severity}</option>)}
        </Select>
        <Input type="date" aria-label="Date from" value={values.dateFrom} onChange={(event) => updateFilter(setter, 'dateFrom', event.target.value)} />
        <Input type="date" aria-label="Date to" value={values.dateTo} onChange={(event) => updateFilter(setter, 'dateTo', event.target.value)} />
      </div>
      {filterOptions.error && <Alert tone="warning">{filterOptions.error}</Alert>}
    </Card>
  )

  const items = [
    {
      id: 'published',
      label: 'Published',
      content: activeTab !== 'published' ? null : (
        <div className="grid gap-4">
          {filterControls(filters, setFilters)}
          {renderList(published, published.data?.total || 0, filters.page, (page) => updateFilter(setFilters, 'page', page))}
        </div>
      ),
    },
    ...(canApprove ? [{
      id: 'pending',
      label: 'Pending approval',
      content: activeTab !== 'pending' ? null : (
        <div className="grid gap-4">
          {filterControls(pendingFilters, setPendingFilters)}
          {pageFullySelected && !selectionScope && (
            <button
              type="button"
              className="w-fit text-sm font-medium text-brand-dark underline underline-offset-4"
              onClick={selectAllMatching}
            >
              Select all {pending.data?.total || 0} matching the current filters
            </button>
          )}
          {selectionScope && (
            <p className="text-xs text-muted">
              All {selectionScope.total} lessons matching the saved filter are selected across pages.
            </p>
          )}
          {renderList(
            pending,
            pending.data?.total || 0,
            pendingFilters.page,
            (page) => updateFilter(setPendingFilters, 'page', page),
            true,
          )}
        </div>
      ),
    }] : []),
  ]

  return (
    <div className="grid gap-5 pb-24">
      <PageHeader
        eyebrow="Shared learning"
        title="Lessons Learned"
        description="Approved learning from investigations across your organization."
      />
      {bulkMessage && <Alert tone="success">{bulkMessage}</Alert>}
      {bulkError && !bulkAction && <Alert tone="danger">{bulkError}</Alert>}
      <Tabs
        items={items}
        value={activeTab}
        onChange={(tab) => {
          if (tab === 'pending' && !canApprove) return
          setActiveTab(tab as 'published' | 'pending')
          window.location.hash = tab === 'pending' ? '#lessons-learned?tab=pending' : '#lessons-learned'
        }}
      />

      {selectedCount > 0 && activeTab === 'pending' && (
        <div className="fixed inset-x-3 bottom-3 z-40 flex flex-col gap-3 rounded-card border border-line bg-surface p-4 shadow-card sm:left-auto sm:right-5 sm:w-[420px] sm:flex-row sm:items-center sm:justify-between">
          <strong className="text-sm text-foreground">{selectedCount} selected</strong>
          <div className="flex flex-wrap gap-2">
            <Button size="sm" onClick={() => void openBulkDialog('approve')}>Approve</Button>
            <Button variant="outline" size="sm" onClick={() => void openBulkDialog('reject')}>Reject</Button>
            <Button variant="ghost" size="sm" onClick={clearSelection}>Clear</Button>
          </div>
        </div>
      )}

      <Dialog
        open={bulkAction === 'approve'}
        onClose={() => !bulkBusy && setBulkAction(null)}
        closeOnBackdrop={!bulkBusy}
        closeOnEscape={!bulkBusy}
        title="Bulk approve lessons"
        description="Review the selection before publishing."
        footer={
          <>
            <Button variant="outline" size="sm" disabled={bulkBusy} onClick={() => setBulkAction(null)}>Cancel</Button>
            <Button
              size="sm"
              disabled={!attachmentsReviewed || bulkPreviewLoading || !bulkPreview?.count}
              loading={bulkBusy}
              onClick={() => void runBulkAction()}
            >
              {bulkBusy ? `${bulkProgress} of ${bulkPreview?.count || selectedCount}` : 'Approve selected'}
            </Button>
          </>
        }
      >
        <div className="grid gap-4">
          {bulkPreviewLoading ? <Skeleton className="h-24" /> : bulkPreview && (
            <>
              <dl className="grid grid-cols-3 gap-3 rounded-xl bg-surface-soft p-3 text-center text-sm">
                <div><dt className="text-xs text-muted">Selected</dt><dd className="font-semibold">{bulkPreview.count}</dd></div>
                <div><dt className="text-xs text-muted">With attachments</dt><dd className="font-semibold">{bulkPreview.lessons_with_attachments}</dd></div>
                <div><dt className="text-xs text-muted">Blank key fields</dt><dd className="font-semibold">{bulkPreview.blank_key_fields}</dd></div>
              </dl>
              <Checkbox
                checked={attachmentsReviewed}
                onChange={setAttachmentsReviewed}
                label="I have reviewed the lessons and their attached documents and removed or checked them for personal names."
              />
              {bulkPreview.attachment_count > 0 && (
                <Checkbox
                  checked={publishWithoutAttachments}
                  onChange={setPublishWithoutAttachments}
                  label="Publish without attachments"
                />
              )}
              <p className="text-xs text-muted">
                Attachments remain linked and visible to approvers. They are hidden from normal users until published individually.
              </p>
            </>
          )}
          {bulkError && <Alert tone="danger">{bulkError}</Alert>}
        </div>
      </Dialog>

      <Dialog
        open={bulkAction === 'reject'}
        onClose={() => !bulkBusy && setBulkAction(null)}
        closeOnBackdrop={!bulkBusy}
        closeOnEscape={!bulkBusy}
        title="Bulk reject lessons"
        description="One reason will be stored on every selected lesson."
        footer={
          <>
            <Button variant="outline" size="sm" disabled={bulkBusy} onClick={() => setBulkAction(null)}>Cancel</Button>
            <Button
              variant="danger"
              size="sm"
              disabled={!bulkReason.trim() || bulkPreviewLoading || !bulkPreview?.count}
              loading={bulkBusy}
              onClick={() => void runBulkAction()}
            >
              {bulkBusy ? `${bulkProgress} of ${bulkPreview?.count || selectedCount}` : 'Reject selected'}
            </Button>
          </>
        }
      >
        <div className="grid gap-4">
          {bulkPreviewLoading ? <Skeleton className="h-16" /> : bulkPreview && (
            <p className="text-sm text-muted">{bulkPreview.count} lessons selected.</p>
          )}
          <Field label="Reason" required>
            <Textarea rows={4} value={bulkReason} onChange={(event) => setBulkReason(event.target.value)} />
          </Field>
          {bulkError && <Alert tone="danger">{bulkError}</Alert>}
        </div>
      </Dialog>
    </div>
  )
}
