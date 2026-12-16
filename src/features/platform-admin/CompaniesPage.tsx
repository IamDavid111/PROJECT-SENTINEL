import { useMemo, useState } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQuery } from '@tanstack/react-query'

import { Alert, Button, Card, DataTable, PageHeader, SearchField } from '../../components/ui'
import type { DataTableColumn } from '../../components/ui'
import { errorText, formatDate, formatDateTime } from './adminTypes'
import type { CompanySummary } from './adminTypes'

export function CompaniesPage({ client }: { client: SupabaseClient }) {
  const [search, setSearch] = useState('')
  const companies = useQuery({
    queryKey: ['platform-admin-companies'],
    queryFn: async () => {
      const { data, error } = await client.rpc('platform_admin_companies')
      if (error) throw error
      return (data || []) as CompanySummary[]
    },
  })

  const rows = useMemo(() => {
    const query = search.trim().toLowerCase()
    const all = companies.data || []
    if (!query) return all
    return all.filter((company) => [company.name, company.code, company.industry, company.country]
      .filter(Boolean)
      .some((value) => String(value).toLowerCase().includes(query)))
  }, [companies.data, search])

  const columns: DataTableColumn<CompanySummary>[] = [
    {
      id: 'company',
      header: 'Company',
      headerClassName: 'whitespace-nowrap',
      cell: (row) => (
        <div className="grid min-w-[190px] gap-0.5">
          <a href={`#admin/companies/${row.id}`} className="text-sm font-semibold text-brand-dark underline underline-offset-4">
            {row.name}
          </a>
          <span className="text-xs text-muted">
            {[row.code, row.industry, row.country].filter(Boolean).join(' · ') || 'No company details'}
          </span>
        </div>
      ),
    },
    { id: 'users', header: 'Users', align: 'right', headerClassName: 'whitespace-nowrap', cell: (row) => <span className="font-mono text-sm tabular-nums">{row.users}</span> },
    { id: 'sites', header: 'Sites', align: 'right', headerClassName: 'whitespace-nowrap', cell: (row) => <span className="font-mono text-sm tabular-nums">{row.sites}</span> },
    { id: 'incidents', header: 'Incidents', align: 'right', headerClassName: 'whitespace-nowrap', cell: (row) => <span className="font-mono text-sm tabular-nums">{row.incidents}</span> },
    { id: 'actions', header: 'Open actions', align: 'right', headerClassName: 'whitespace-nowrap', cell: (row) => <span className="font-mono text-sm tabular-nums">{row.open_actions}</span> },
    { id: 'inspections', header: 'Inspections', align: 'right', headerClassName: 'whitespace-nowrap', cell: (row) => <span className="font-mono text-sm tabular-nums">{row.inspections}</span> },
    { id: 'created', header: 'Created', headerClassName: 'whitespace-nowrap', cell: (row) => <span className="whitespace-nowrap font-mono text-xs text-muted">{formatDate(row.created_at)}</span> },
    { id: 'activity', header: 'Last activity', headerClassName: 'whitespace-nowrap', cell: (row) => <span className="whitespace-nowrap font-mono text-xs text-muted">{formatDateTime(row.last_activity)}</span> },
  ]

  return (
    <div className="grid gap-5">
      <PageHeader
        eyebrow="Platform console"
        title="Companies"
        description="Registered companies and their operating footprint."
        actions={
          <Button variant="outline" size="sm" loading={companies.isFetching} onClick={() => void companies.refetch()}>
            Refresh
          </Button>
        }
      />
      {companies.isError && <Alert tone="danger">{errorText(companies.error, 'Unable to load companies.')}</Alert>}
      <Card className="overflow-hidden p-0 shadow-none">
        <div className="border-b border-line p-4">
          <SearchField
            value={search}
            onChange={setSearch}
            placeholder="Search company, code, industry, or country"
            label="Search companies"
          />
        </div>
        <DataTable
          columns={columns}
          rows={rows}
          rowKey={(row) => row.id}
          onRowClick={(row) => { window.location.hash = `#admin/companies/${row.id}` }}
          loading={companies.isPending}
          loadingRows={5}
          empty={
            <div className="grid justify-items-center gap-1 py-4">
              <strong className="text-sm font-semibold text-foreground">No companies found</strong>
              <span className="text-sm text-muted">Adjust the search to see registered companies.</span>
            </div>
          }
        />
      </Card>
    </div>
  )
}
