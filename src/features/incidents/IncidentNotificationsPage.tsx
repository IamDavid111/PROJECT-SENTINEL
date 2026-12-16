import { useState } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQuery } from '@tanstack/react-query'
import { z } from 'zod'

import { Alert, Badge, Card, DataTable, PageHeader, Pagination, buttonVariants } from '../../components/ui'
import type { DataTableColumn } from '../../components/ui'

const pageSize = 15

const notificationSchema = z.object({
  id: z.union([z.number(), z.string()]),
  incident_id: z.string(),
  status: z.string(),
  created_at: z.string(),
  reference_number: z.string(),
  title: z.string(),
  severity: z.string().nullable(),
})

type IncidentNotification = z.infer<typeof notificationSchema>

const statusLabels: Record<string, string> = {
  investigation_assigned: 'Assigned for investigation',
  investigated: 'Investigated',
  reopened: 'Reopened',
  closed: 'Closed',
}

const statusTones: Record<string, 'info' | 'success' | 'warning' | 'neutral' | 'accent' | 'danger'> = {
  investigation_assigned: 'info',
  investigated: 'success',
  reopened: 'warning',
  closed: 'neutral',
}

const severityTones: Record<string, 'info' | 'success' | 'warning' | 'neutral' | 'accent' | 'danger'> = {
  Critical: 'danger',
  High: 'warning',
  Medium: 'accent',
  Low: 'success',
}

export function IncidentNotificationsPage({ client }: { client: SupabaseClient }) {
  const [page, setPage] = useState(1)
  const notifications = useQuery({
    queryKey: ['incident-notifications'],
    queryFn: async () => {
      const { data, error } = await client.rpc('get_my_report_notifications')
      if (error) throw new Error(error.message)
      return z.array(notificationSchema).parse(data)
    },
    refetchInterval: 60_000,
    refetchOnWindowFocus: true,
  })

  const rows = notifications.data ?? []
  const totalPages = Math.max(1, Math.ceil(rows.length / pageSize))
  const currentPage = Math.min(page, totalPages)
  const pageRows = rows.slice((currentPage - 1) * pageSize, currentPage * pageSize)

  const columns: DataTableColumn<IncidentNotification>[] = [
    {
      id: 'reference',
      header: 'Reference',
      cell: (row) => (
        <a
          href={`#incident-detail?id=${row.incident_id}`}
          className="whitespace-nowrap font-mono text-xs font-medium text-brand-dark underline underline-offset-4"
        >
          {row.reference_number}
        </a>
      ),
    },
    {
      id: 'title',
      header: 'Title',
      cell: (row) => <span className="block min-w-[220px] text-sm text-foreground">{row.title}</span>,
    },
    {
      id: 'severity',
      header: 'Severity',
      cell: (row) => (
        <Badge tone={row.severity ? severityTones[row.severity] ?? 'neutral' : 'neutral'}>
          {row.severity || 'Unspecified'}
        </Badge>
      ),
    },
    {
      id: 'update',
      header: 'Update',
      cell: (row) => (
        <Badge tone={statusTones[row.status] ?? 'info'}>
          {statusLabels[row.status] ?? row.status.replaceAll('_', ' ')}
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
        title="Incident notifications"
        description="Updates on incidents you reported or that were filed under your account."
        actions={
          <a href="#my-workspace" className={buttonVariants({ variant: 'outline', size: 'sm' })}>
            Back to My Reports
          </a>
        }
      />

      {notifications.isError && (
        <Alert tone="danger">
          Unable to load your incident notifications: {notifications.error.message}
        </Alert>
      )}

      <Card className="overflow-hidden p-0 shadow-none">
        <DataTable
          columns={columns}
          rows={pageRows}
          rowKey={(row) => String(row.id)}
          loading={notifications.isPending}
          loadingRows={5}
          empty={
            <div className="grid justify-items-center gap-1 py-4">
              <strong className="text-sm font-semibold text-foreground">No incident notifications yet</strong>
              <span className="text-sm text-muted">Updates about your reports will appear here.</span>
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
