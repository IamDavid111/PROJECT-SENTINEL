import { useEffect, useState } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQuery, useQueryClient } from '@tanstack/react-query'

import { Alert, Badge, Button, Card, DataTable, Field, Input, PageHeader, Skeleton, buttonVariants } from '../../components/ui'
import type { DataTableColumn } from '../../components/ui'
import {
  errorText,
  formatDateTime,
  functionErrorText,
  statusLabel,
} from './adminTypes'
import type {
  AnonymousReportSummary,
  CompanyDetail,
  PlatformAccessStatus,
} from './adminTypes'

function Stat({ label, value }: { label: string; value: string | number }) {
  return (
    <div className="grid gap-0.5 rounded-xl border border-line bg-surface-soft/60 px-3 py-2">
      <span className="text-[10px] font-semibold uppercase tracking-[0.14em] text-muted">{label}</span>
      <span className="font-display text-xl font-semibold tabular-nums text-foreground">{value}</span>
    </div>
  )
}

function formatRemaining(ms: number) {
  const total = Math.max(0, Math.floor(ms / 1000))
  const hours = Math.floor(total / 3600)
  const minutes = Math.floor((total % 3600) / 60)
  const seconds = total % 60
  return [hours, minutes, seconds].map((part) => String(part).padStart(2, '0')).join(':')
}

export function CompanyDetailPage({ client, organizationId }: { client: SupabaseClient; organizationId: string }) {
  const queryClient = useQueryClient()
  const [token, setToken] = useState('')
  const [requesting, setRequesting] = useState(false)
  const [unlocking, setUnlocking] = useState(false)
  const [requestMessage, setRequestMessage] = useState('')
  const [requestError, setRequestError] = useState('')
  const [requestTestToken, setRequestTestToken] = useState('')
  const [unlockError, setUnlockError] = useState('')
  const [now, setNow] = useState(() => Date.now())

  const company = useQuery({
    queryKey: ['platform-admin-company', organizationId],
    queryFn: async () => {
      const { data, error } = await client.rpc('platform_admin_company', { p_organization_id: organizationId })
      if (error) throw error
      return data as CompanyDetail
    },
  })
  const access = useQuery({
    queryKey: ['platform-access-status', organizationId],
    queryFn: async () => {
      const { data, error } = await client.rpc('platform_access_status', { p_organization_id: organizationId })
      if (error) throw error
      return data as PlatformAccessStatus
    },
    refetchInterval: 30_000,
  })
  const expiresAt = access.data?.expires_at ? Date.parse(access.data.expires_at) : null
  const active = Boolean(access.data?.active && expiresAt && expiresAt > now)

  useEffect(() => {
    if (!expiresAt) return
    const timer = window.setInterval(() => setNow(Date.now()), 1000)
    return () => window.clearInterval(timer)
  }, [expiresAt])

  useEffect(() => {
    if (access.data?.active && expiresAt && expiresAt <= now && !access.isFetching) void access.refetch()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [expiresAt, now, access.data?.active])

  const reports = useQuery({
    queryKey: ['platform-anonymous-reports', organizationId],
    enabled: active,
    queryFn: async () => {
      const { data, error } = await client.rpc('platform_anonymous_reports', { p_organization_id: organizationId })
      if (error) throw error
      return (data || []) as AnonymousReportSummary[]
    },
  })

  const requestAccess = async () => {
    setRequesting(true)
    setRequestError('')
    setRequestMessage('')
    setRequestTestToken('')
    try {
      const { data, error } = await client.functions.invoke('platform-access-request', { body: { organizationId } })
      if (error) throw new Error(await functionErrorText(error, 'Unable to request company access.'))
      const result = data as { sentTo?: number; testToken?: string } | null
      setRequestMessage(`Access token emailed to ${result?.sentTo || 1} company administrator(s). Ask them to share it with you, then enter it below.`)
      if (typeof result?.testToken === 'string') setRequestTestToken(result.testToken)
      void access.refetch()
    } catch (caught) {
      setRequestError(errorText(caught, 'Unable to request company access.'))
    } finally {
      setRequesting(false)
    }
  }

  const unlock = async () => {
    setUnlocking(true)
    setUnlockError('')
    try {
      const { error } = await client.rpc('redeem_platform_access_token', {
        p_organization_id: organizationId,
        p_token: token,
      })
      if (error) throw error
      setToken('')
      setNow(Date.now())
      await queryClient.invalidateQueries({ queryKey: ['platform-access-status', organizationId] })
      await queryClient.invalidateQueries({ queryKey: ['platform-anonymous-reports', organizationId] })
      void access.refetch()
    } catch (caught) {
      setUnlockError(errorText(caught, 'Unable to unlock company access.'))
    } finally {
      setUnlocking(false)
    }
  }

  const reportColumns: DataTableColumn<AnonymousReportSummary>[] = [
    {
      id: 'reference',
      header: 'Reference',
      cell: (row) => (
        <a
          href={`#admin/companies/${organizationId}/anonymous/${row.id}`}
          className="whitespace-nowrap font-mono text-xs font-medium text-brand-dark underline underline-offset-4"
        >
          {row.reference_number}
        </a>
      ),
    },
    { id: 'title', header: 'Title', cell: (row) => <span className="block min-w-[200px] text-sm text-foreground">{row.title}</span> },
    { id: 'severity', header: 'Severity', cell: (row) => <Badge tone="neutral">{row.severity || 'Unspecified'}</Badge> },
    { id: 'category', header: 'Category', cell: (row) => <span className="text-sm">{row.incident_category || '—'}</span> },
    { id: 'site', header: 'Site', cell: (row) => <span className="text-sm">{row.site_name || '—'}</span> },
    { id: 'status', header: 'Status', cell: (row) => <Badge tone="info">{statusLabel(row.status)}</Badge> },
    {
      id: 'reported',
      header: 'Reported',
      align: 'right',
      cell: (row) => <span className="whitespace-nowrap font-mono text-xs text-muted">{formatDateTime(row.reported_at || row.created_at)}</span>,
    },
  ]

  return (
    <div className="grid gap-5">
      <PageHeader
        eyebrow="Platform console / Company"
        title={company.data?.name || 'Company details'}
        description="Public company information and statistics. Anonymous reports stay locked until company access is granted."
        actions={
          <a href="#admin" className={buttonVariants({ variant: 'outline', size: 'sm' })}>
            Back to companies
          </a>
        }
      />
      {company.isError && <Alert tone="danger">{errorText(company.error, 'Unable to load this company.')}</Alert>}
      {company.isPending && (
        <Card className="grid gap-3 p-5 shadow-none">
          <Skeleton className="h-6 w-48" />
          <Skeleton className="h-4 w-72" />
          <Skeleton className="h-20 w-full" />
        </Card>
      )}
      {company.data && (
        <>
          <Card className="grid gap-4 p-5 shadow-none">
            <div className="flex flex-wrap items-center gap-2">
              <Badge tone="accent">Registered company</Badge>
              {company.data.code && <Badge tone="neutral">{company.data.code}</Badge>}
              {company.data.industry && <Badge tone="neutral">{company.data.industry}</Badge>}
            </div>
            <p className="text-sm text-muted">
              {[company.data.country, company.data.state].filter(Boolean).join(', ') || 'Location not recorded'}
              {company.data.address ? ` · ${company.data.address}` : ''}
            </p>
            <p className="text-sm text-muted">
              {company.data.contact_email || 'No contact email'}
              {company.data.contact_phone ? ` · ${company.data.contact_phone}` : ''}
            </p>
            <div className="grid gap-3 sm:grid-cols-3 lg:grid-cols-6">
              <Stat label="Users" value={company.data.users} />
              <Stat label="Sites" value={company.data.sites} />
              <Stat label="Incidents" value={company.data.incidents} />
              <Stat label="Open actions" value={company.data.open_actions} />
              <Stat label="Inspections" value={company.data.inspections} />
              <Stat label="Created" value={formatDateTime(company.data.created_at).split(',')[0]} />
            </div>
          </Card>

          <div className="grid gap-5 lg:grid-cols-2">
            <Card className="grid gap-3 p-5 shadow-none">
              <h2 className="font-display text-base font-semibold text-foreground">Administrators</h2>
              {company.data.administrators.length ? (
                <ul className="grid gap-2">
                  {company.data.administrators.map((admin) => (
                    <li key={admin.user_id} className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-line px-3 py-2 text-sm">
                      <span className="grid gap-0.5">
                        <strong className="font-medium text-foreground">{admin.full_name}</strong>
                        <span className="text-xs text-muted">{admin.email || 'Email unavailable'}</span>
                      </span>
                      <Badge tone={admin.account_status === 'active' ? 'success' : 'neutral'}>{statusLabel(admin.account_status)}</Badge>
                    </li>
                  ))}
                </ul>
              ) : (
                <p className="text-sm text-muted">No Super Administrator account is recorded for this company.</p>
              )}
            </Card>
            <Card className="grid gap-3 p-5 shadow-none">
              <h2 className="font-display text-base font-semibold text-foreground">Sites</h2>
              {company.data.site_list.length ? (
                <div className="flex flex-wrap gap-2">
                  {company.data.site_list.map((site) => <Badge key={site.id} tone="neutral">{site.name}</Badge>)}
                </div>
              ) : (
                <p className="text-sm text-muted">No sites recorded for this company.</p>
              )}
            </Card>
          </div>

          <Card className="grid gap-4 p-5 shadow-none">
            <div className="flex flex-wrap items-start justify-between gap-3">
              <div className="grid gap-1">
                <h2 className="font-display text-base font-semibold text-foreground">Anonymous reports <Badge tone="warning">Private</Badge></h2>
                <p className="text-sm text-muted">
                  Only anonymous reports are private. Company permission is required through a one-time token emailed to the company&rsquo;s Super Administrators.
                </p>
              </div>
              {active && expiresAt && (
                <Badge tone="success">Unlocked · expires in {formatRemaining(expiresAt - now)}</Badge>
              )}
            </div>

            {access.isError && <Alert tone="danger">{errorText(access.error, 'Unable to load access status.')}</Alert>}

            {!active && (
              <div className="grid gap-4 rounded-xl border border-line bg-surface-soft/50 p-4">
                <p className="text-sm text-muted">
                  Requesting access sends a single-use token to every active Super Administrator of this company. You will never see the token — they decide whether to share it with you. Tokens expire after 1 hour and unlock access for 2 hours.
                </p>
                {access.data?.pending && (
                  <Alert tone="info">A token was emailed to the company administrators recently. Waiting for them to share it? Enter it below.</Alert>
                )}
                {requestMessage && <Alert tone="success">{requestMessage}</Alert>}
                {requestTestToken && (
                  <Alert tone="warning">
                    <span className="grid gap-2">
                      <span><strong>Test mode:</strong> token also shown here for testing. It is never sent back to the console when test mode is off.</span>
                      <span className="flex flex-wrap items-center gap-2">
                        <code className="rounded border border-line bg-surface px-2 py-1 font-mono text-sm tracking-[0.08em] text-foreground">{requestTestToken}</code>
                        <Button type="button" variant="outline" size="sm" onClick={() => setToken(requestTestToken)}>
                          Fill token field
                        </Button>
                      </span>
                    </span>
                  </Alert>
                )}
                {requestError && <Alert tone="danger">{requestError}</Alert>}
                <div className="flex flex-wrap items-center gap-3">
                  <Button type="button" size="sm" loading={requesting} onClick={() => void requestAccess()}>
                    Request access token
                  </Button>
                  {access.data?.pending && <span className="text-xs text-muted">Token email sent — awaiting the company administrator.</span>}
                </div>
                <div className="grid gap-3 border-t border-line pt-4 sm:grid-cols-[minmax(0,1fr)_auto] sm:items-end">
                  <Field label="Access token from the company administrator" htmlFor="platform-access-token">
                    <Input
                      id="platform-access-token"
                      value={token}
                      onChange={(event) => setToken(event.target.value)}
                      placeholder="XXXX-XXXX-XXXX-XXXX-XXXX"
                      autoComplete="off"
                      className="font-mono uppercase tracking-[0.08em]"
                    />
                  </Field>
                  <Button type="button" size="sm" loading={unlocking} disabled={!token.trim()} onClick={() => void unlock()}>
                    Unlock anonymous reports
                  </Button>
                </div>
                {unlockError && <Alert tone="danger">{unlockError}</Alert>}
              </div>
            )}

            {active && (
              <>
                {reports.isError && <Alert tone="danger">{errorText(reports.error, 'Unable to load anonymous reports.')}</Alert>}
                <DataTable
                  columns={reportColumns}
                  rows={reports.data || []}
                  rowKey={(row) => row.id}
                  loading={reports.isPending}
                  loadingRows={4}
                  empty={
                    <div className="grid justify-items-center gap-1 py-4">
                      <strong className="text-sm font-semibold text-foreground">No anonymous reports</strong>
                      <span className="text-sm text-muted">This company has no submitted anonymous reports.</span>
                    </div>
                  }
                />
                <p className="text-xs text-muted">
                  Access expires at {expiresAt ? new Date(expiresAt).toLocaleString() : '—'}. Every view is logged silently.
                </p>
              </>
            )}
          </Card>
        </>
      )}
    </div>
  )
}
