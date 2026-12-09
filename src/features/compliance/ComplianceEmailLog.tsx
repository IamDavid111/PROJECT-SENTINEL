import { useCallback, useEffect, useMemo, useState } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'

import { Alert, Badge, DataTable, Pagination, SearchField, Select } from '../../components/ui'
import type { DataTableColumn } from '../../components/ui'
import {
  listComplianceEmailLog,
  type ComplianceEmailLogEntry,
  type ComplianceEmailLogFilters,
} from './legalComplianceService'

const PAGE_SIZE = 25
const LAGOS_TIME_FORMAT = new Intl.DateTimeFormat('en-NG', {
  timeZone: 'Africa/Lagos',
  dateStyle: 'medium',
  timeStyle: 'short',
})

const EMPTY_FILTERS: ComplianceEmailLogFilters = {
  complianceId: null,
  personQuery: '',
  dateFrom: '',
  dateTo: '',
}

function milestoneLabel(milestone: string) {
  if (milestone === 'expiry_day') return 'Expiry day'
  if (milestone === 'escalation') return 'Escalation'
  const interval = milestone.match(/^(\d+)_days_before$/)
  return interval ? `${interval[1]} days before expiry` : milestone
}

export function ComplianceEmailLog({ client, organizationId, complianceOptions }: {
  client: SupabaseClient
  organizationId: string
  complianceOptions: Array<{ id: string; obligation_name: string }>
}) {
  const [filters, setFilters] = useState<ComplianceEmailLogFilters>(EMPTY_FILTERS)
  const [page, setPage] = useState(1)
  const [rows, setRows] = useState<ComplianceEmailLogEntry[]>([])
  const [total, setTotal] = useState(0)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')

  const load = useCallback(async () => {
    try {
      const result = await listComplianceEmailLog(client, organizationId, filters, page, PAGE_SIZE)
      setRows(result.rows)
      setTotal(result.total)
      setError('')
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : 'Unable to load the compliance email log.')
      setRows([])
      setTotal(0)
    } finally {
      setLoading(false)
    }
  }, [client, filters, organizationId, page])

  useEffect(() => {
    let active = true
    queueMicrotask(() => { if (active) void load() })
    return () => { active = false }
  }, [load])

  const updateFilters = (changes: Partial<ComplianceEmailLogFilters>) => {
    setLoading(true)
    setError('')
    setFilters((current) => ({ ...current, ...changes }))
    setPage(1)
  }

  const columns = useMemo<DataTableColumn<ComplianceEmailLogEntry>[]>(() => [
    {
      id: 'compliance',
      header: 'Compliance item',
      cell: (row) => <span className="font-medium text-foreground">{row.obligation_name}</span>,
    },
    {
      id: 'recipient',
      header: 'Recipient',
      cell: (row) => (
        <div className="grid gap-0.5">
          <span className="text-foreground">{row.recipient_name}</span>
          <span className="text-xs text-muted">{row.recipient_email}</span>
        </div>
      ),
    },
    {
      id: 'milestone',
      header: 'Milestone',
      cell: (row) => <span>{milestoneLabel(row.milestone)}</span>,
    },
    {
      id: 'type',
      header: 'Type',
      cell: (row) => <span>{row.type === 'escalation' ? 'Escalation' : 'Reminder'}</span>,
    },
    {
      id: 'sent-at',
      header: 'Date and time sent',
      cell: (row) => <span className="whitespace-nowrap">{LAGOS_TIME_FORMAT.format(new Date(row.sent_at))}</span>,
    },
    {
      id: 'status',
      header: 'Status',
      cell: (row) => (
        <div className="grid justify-items-start gap-1">
          <Badge tone={row.status === 'sent' ? 'success' : row.status === 'bounced' ? 'warning' : 'danger'}>
            {row.status[0].toUpperCase() + row.status.slice(1)}
          </Badge>
          {row.status === 'failed' && row.error_message && (
            <span className="max-w-52 truncate text-xs text-muted" title={row.error_message}>{row.error_message}</span>
          )}
        </div>
      ),
    },
  ], [])

  return (
    <div className="grid gap-4">
      {error && <Alert tone="danger">{error}</Alert>}
      <DataTable
        columns={columns}
        rows={rows}
        rowKey={(row) => row.id}
        loading={loading}
        loadingRows={8}
        empty="No emails sent yet."
        toolbar={
          <div className="grid w-full gap-3 p-4 lg:grid-cols-[minmax(180px,1fr)_minmax(180px,1.2fr)_160px_160px]">
            <label className="grid gap-1.5 text-xs font-medium text-foreground">Compliance item
              <Select
                value={filters.complianceId || ''}
                onChange={(event) => updateFilters({ complianceId: event.target.value || null })}
              >
                <option value="">All compliance items</option>
                {complianceOptions.map((item) => <option key={item.id} value={item.id}>{item.obligation_name}</option>)}
              </Select>
            </label>
            <div className="grid gap-1.5">
              <span className="text-xs font-medium text-foreground">Person</span>
              <SearchField
                value={filters.personQuery}
                onChange={(value) => updateFilters({ personQuery: value })}
                placeholder="Name or email"
                label="Filter email log by person"
              />
            </div>
            <label className="grid gap-1.5 text-xs font-medium text-foreground">From date
              <input type="date" value={filters.dateFrom} max={filters.dateTo || undefined} onChange={(event) => updateFilters({ dateFrom: event.target.value })} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" />
            </label>
            <label className="grid gap-1.5 text-xs font-medium text-foreground">To date
              <input type="date" value={filters.dateTo} min={filters.dateFrom || undefined} onChange={(event) => updateFilters({ dateTo: event.target.value })} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" />
            </label>
          </div>
        }
        pagination={
          <div className="border-t border-line px-4 py-3">
            <Pagination
              page={page}
              totalPages={Math.max(1, Math.ceil(total / PAGE_SIZE))}
              total={total}
              itemLabel="emails"
              onPageChange={(nextPage) => {
                setLoading(true)
                setError('')
                setPage(nextPage)
              }}
            />
          </div>
        }
      />
    </div>
  )
}
