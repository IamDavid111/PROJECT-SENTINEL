import { useEffect, useState } from 'react'
import type { FormEvent, ReactNode } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'

import { Alert, Button, Card, Field, Input, Spinner } from '../../components/ui'
import { BrandMark } from '../../components/brand/BrandMark'
import { parseAdminRoute, type AdminRoute } from '../../app/adminRouting'
import { supabase } from '../../lib/supabase'
import { AnonymousReportDetailPage } from './AnonymousReportDetailPage'
import { CompaniesPage } from './CompaniesPage'
import { CompanyDetailPage } from './CompanyDetailPage'
import { PlatformAdminsPage } from './PlatformAdminsPage'
import { errorText } from './adminTypes'
import type { PlatformAdminProfile } from './adminTypes'

function CenteredCard({ children }: { children: ReactNode }) {
  return (
    <div className="grid min-h-screen place-items-center bg-surface-soft p-4">
      <Card className="grid w-full max-w-md gap-4 p-6 shadow-card">{children}</Card>
    </div>
  )
}

export function PlatformAdminApp() {
  const queryClient = useQueryClient()
  const [route, setRoute] = useState<AdminRoute>(() => parseAdminRoute(window.location.hash))
  const [newPassword, setNewPassword] = useState('')
  const [confirmPassword, setConfirmPassword] = useState('')
  const [passwordError, setPasswordError] = useState('')
  const [savingPassword, setSavingPassword] = useState(false)

  useEffect(() => {
    const onHashChange = () => setRoute(parseAdminRoute(window.location.hash))
    window.addEventListener('hashchange', onHashChange)
    return () => window.removeEventListener('hashchange', onHashChange)
  }, [])

  const me = useQuery({
    queryKey: ['platform-admin-me'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('platform_admin_me')
      if (error) throw error
      return (data ?? null) as PlatformAdminProfile | null
    },
    staleTime: 30_000,
  })

  const signOut = async () => {
    await supabase.auth.signOut()
    window.location.hash = '#admin/sign-in'
  }

  const changePassword = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    setPasswordError('')
    if (newPassword.length < 8) {
      setPasswordError('Use at least 8 characters.')
      return
    }
    if (newPassword !== confirmPassword) {
      setPasswordError('The two passwords do not match.')
      return
    }
    setSavingPassword(true)
    try {
      const { error } = await supabase.auth.updateUser({ password: newPassword })
      if (error) throw error
      const { error: flagError } = await supabase.rpc('platform_admin_password_changed')
      if (flagError) throw flagError
      setNewPassword('')
      setConfirmPassword('')
      await queryClient.invalidateQueries({ queryKey: ['platform-admin-me'] })
    } catch (caught) {
      setPasswordError(errorText(caught, 'Unable to update the password.'))
    } finally {
      setSavingPassword(false)
    }
  }

  if (me.isPending) {
    return (
      <CenteredCard>
        <div className="flex items-center gap-3 text-sm text-muted">
          <Spinner size={18} fill="currentColor" />
          Checking platform access…
        </div>
      </CenteredCard>
    )
  }

  if (me.isError) {
    return (
      <CenteredCard>
        <Alert tone="danger">{errorText(me.error, 'Unable to verify platform access.')}</Alert>
        <div className="flex flex-wrap gap-2">
          <Button variant="outline" size="sm" onClick={() => void me.refetch()}>Retry</Button>
          <Button variant="outline" size="sm" onClick={() => void signOut()}>Sign out</Button>
        </div>
      </CenteredCard>
    )
  }

  if (!me.data) {
    return (
      <CenteredCard>
        <h1 className="font-display text-lg font-semibold text-foreground">Platform console</h1>
        <Alert tone="warning">This area is for platform administrators only. Your account is signed in to a company workspace.</Alert>
        <div className="flex flex-wrap gap-2">
          <a href="#dashboard" className="inline-flex"><Button variant="outline" size="sm">Go to my workspace</Button></a>
          <Button variant="outline" size="sm" onClick={() => void signOut()}>Sign out</Button>
        </div>
      </CenteredCard>
    )
  }

  if (me.data.must_change_password) {
    return (
      <CenteredCard>
        <div className="grid gap-1">
          <h1 className="font-display text-lg font-semibold text-foreground">Change your temporary password</h1>
          <p className="text-sm text-muted">Signed in as {me.data.email}. Choose a new password before opening the platform console.</p>
        </div>
        <form className="grid gap-3" onSubmit={changePassword}>
          <Field label="New password" htmlFor="platform-new-password">
            <Input id="platform-new-password" type="password" autoComplete="new-password" value={newPassword} onChange={(event) => setNewPassword(event.target.value)} />
          </Field>
          <Field label="Confirm new password" htmlFor="platform-confirm-password">
            <Input id="platform-confirm-password" type="password" autoComplete="new-password" value={confirmPassword} onChange={(event) => setConfirmPassword(event.target.value)} />
          </Field>
          {passwordError && <Alert tone="danger">{passwordError}</Alert>}
          <div className="flex flex-wrap gap-2">
            <Button type="submit" size="sm" loading={savingPassword}>Save password</Button>
            <Button type="button" variant="outline" size="sm" onClick={() => void signOut()}>Sign out</Button>
          </div>
        </form>
      </CenteredCard>
    )
  }

  const companiesActive = route.page === 'companies' || route.page === 'company' || route.page === 'anonymous-report'
  const adminsActive = route.page === 'admins'

  return (
    <div className="min-h-screen bg-surface-soft text-foreground">
      <header className="sticky top-0 z-30 border-b border-line bg-surface">
        <div className="mx-auto flex w-full max-w-7xl flex-wrap items-center justify-between gap-3 px-4 py-3 sm:px-6">
          <div className="flex items-center gap-3">
            <BrandMark size="sm" className="rounded-lg" />
            <span className="grid gap-0">
              <strong className="font-display text-sm font-semibold leading-tight text-foreground">SentinelQHSE</strong>
              <span className="text-[10px] font-semibold uppercase tracking-[0.18em] text-muted">Platform console</span>
            </span>
          </div>
          <nav className="flex flex-wrap items-center gap-1" aria-label="Platform console navigation">
            <a
              href="#admin"
              className={`rounded-lg px-3 py-1.5 text-sm font-medium ${companiesActive ? 'bg-brand/10 text-brand-dark' : 'text-muted hover:bg-surface-soft hover:text-foreground'}`}
            >
              Companies
            </a>
            <a
              href="#admin/admins"
              className={`rounded-lg px-3 py-1.5 text-sm font-medium ${adminsActive ? 'bg-brand/10 text-brand-dark' : 'text-muted hover:bg-surface-soft hover:text-foreground'}`}
            >
              Platform admins
            </a>
          </nav>
          <div className="flex flex-wrap items-center gap-3 text-xs text-muted">
            <span className="hidden sm:inline">{me.data.email}</span>
            <Button variant="outline" size="sm" onClick={() => void signOut()}>Sign out</Button>
          </div>
        </div>
      </header>
      <main className="mx-auto w-full max-w-7xl p-4 sm:p-6">
        {route.page === 'companies' && <CompaniesPage client={supabase} />}
        {route.page === 'company' && <CompanyDetailPage client={supabase} organizationId={route.organizationId} />}
        {route.page === 'anonymous-report' && (
          <AnonymousReportDetailPage client={supabase} organizationId={route.organizationId} incidentId={route.incidentId} />
        )}
        {route.page === 'admins' && <PlatformAdminsPage client={supabase} currentUserId={me.data.user_id} />}
      </main>
    </div>
  )
}
