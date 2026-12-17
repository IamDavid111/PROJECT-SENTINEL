import { useState } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQuery } from '@tanstack/react-query'

import { Alert, Badge, Card, DataTable, PageHeader, Pagination, buttonVariants } from '../../components/ui'
import type { DataTableColumn } from '../../components/ui'

const pageSize = 15

type LessonNotification = {
  id: string
  lesson_id: string
  notification_type: string
  message: string
  created_at: string
}

const typeLabels: Record<string, string> = {
  published: 'Published',
  bulk_approved: 'Approved',
  approved: 'Approved',
  rejected: 'Rejected',
  unpublish: 'Unpublished',
  unpublished: 'Unpublished',
}

export function LessonNotificationsPage({ client, userId }: { client: SupabaseClient; userId: string }) {
  const [page, setPage] = useState(1)
  const notifications = useQuery({
    queryKey: ['lesson-notifications', userId],
    queryFn: async () => {
      const { data, error } = await client
        .from('lessons_learned_notifications')
        .select('id, lesson_id, notification_type, message, created_at')
        .eq('user_id', userId)
        .order('created_at', { ascending: false })
        .limit(500)
      if (error) throw new Error(error.message)
      return (data || []) as LessonNotification[]
    },
    refetchOnWindowFocus: true,
  })

  const rows = notifications.data ?? []
  const totalPages = Math.max(1, Math.ceil(rows.length / pageSize))
  const currentPage = Math.min(page, totalPages)
  const pageRows = rows.slice((currentPage - 1) * pageSize, currentPage * pageSize)

  const columns: DataTableColumn<LessonNotification>[] = [
    {
      id: 'lesson',
      header: 'Lesson',
      cell: (row) => (
        <a
          href={`#lessons-learned/${row.lesson_id}`}
          className="block min-w-[260px] text-sm font-medium text-brand-dark underline underline-offset-4"
        >
          {row.message}
        </a>
      ),
    },
    {
      id: 'type',
      header: 'Type',
      cell: (row) => (
        <Badge tone={row.notification_type === 'published' || row.notification_type === 'bulk_approved' ? 'success' : 'neutral'}>
          {typeLabels[row.notification_type] ?? row.notification_type.replaceAll('_', ' ')}
        </Badge>
      ),
    },
    {
      id: 'date',
      header: 'Date',
      align: 'right',
      cell: (row) => (
        <span className="whitespace-nowrap font-mono text-xs tabular-nums text-muted">
          {new Date(row.created_at).toLocaleString()}
        </span>
      ),
    },
  ]

  return (
    <div className="grid gap-5">
      <PageHeader
        eyebrow="My workspace / Notifications"
        title="Lesson notifications"
        description="Updates on Lessons Learned you submitted or follow."
        actions={
          <a href="#my-workspace" className={buttonVariants({ variant: 'outline', size: 'sm' })}>
            Back to My Reports
          </a>
        }
      />

      {notifications.isError && (
        <Alert tone="danger">
          Unable to load your Lessons Learned notifications: {notifications.error.message}
        </Alert>
      )}

      <Card className="overflow-hidden p-0 shadow-none">
        <DataTable
          columns={columns}
          rows={pageRows}
          rowKey={(row) => row.id}
          loading={notifications.isPending}
          loadingRows={5}
          empty={
            <div className="grid justify-items-center gap-1 py-4">
              <strong className="text-sm font-semibold text-foreground">No lesson notifications yet</strong>
              <span className="text-sm text-muted">Updates about your Lessons Learned will appear here.</span>
            </div>
          }
          pagination={
            rows.length > pageSize ? (
              <div className="border-t border-line px-4 py-3">
                <Pagination
                  page={currentPage}
                  totalPages={totalPages}
                  total={rows.length}
                  itemLabel="notifications"
                  onPageChange={setPage}
                />
              </div>
            ) : undefined
          }
        />
      </Card>
    </div>
  )
}
