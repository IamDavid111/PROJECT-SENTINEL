import { useState } from 'react'
import type { FormEvent } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQuery, useQueryClient } from '@tanstack/react-query'

import { Alert, Badge, Button, Card, DataTable, Dialog, DropdownMenu, Field, Input, PageHeader } from '../../components/ui'
import type { DataTableColumn, DropdownMenuItem } from '../../components/ui'
import { Icon } from '../../components/ui/icon'
import { errorText, formatDateTime, functionErrorText } from './adminTypes'
import type { PlatformAdminDirectoryRow } from './adminTypes'

const statusTones = { active: 'success', pending: 'warning', expired: 'danger' } as const
const statusLabels = { active: 'Active', pending: 'Pending', expired: 'Expired' } as const

type ConfirmTarget = { action: 'remove' | 'cancel'; row: PlatformAdminDirectoryRow }

export function PlatformAdminsPage({ client, currentUserId }: { client: SupabaseClient; currentUserId: string }) {
  const queryClient = useQueryClient()
  const [email, setEmail] = useState('')
  const [fullName, setFullName] = useState('')
  const [adding, setAdding] = useState(false)
  const [addError, setAddError] = useState('')
  const [addMessage, setAddMessage] = useState('')
  const [busyKey, setBusyKey] = useState('')
  const [actionError, setActionError] = useState('')
  const [actionMessage, setActionMessage] = useState('')
  const [confirmTarget, setConfirmTarget] = useState<ConfirmTarget | null>(null)

  const directory = useQuery({
    queryKey: ['platform-admin-directory'],
    queryFn: async () => {
      const { data, error } = await client.rpc('list_platform_admin_directory')
      if (error) throw error
      return (data || []) as PlatformAdminDirectoryRow[]
    },
  })

  const runAction = async (key: string, body: Record<string, unknown>, successMessage: string) => {
    setBusyKey(key)
    setActionError('')
    setActionMessage('')
    try {
      const { data, error } = await client.functions.invoke('platform-admin-invite', { body })
      if (error) throw new Error(await functionErrorText(error, 'Unable to complete the action.'))
      const result = data as { ok?: boolean; error?: string } | null
      if (!result?.ok) throw new Error(result?.error || 'Unable to complete the action.')
      setActionMessage(successMessage)
      await queryClient.invalidateQueries({ queryKey: ['platform-admin-directory'] })
      return true
    } catch (caught) {
      setActionError(errorText(caught, 'Unable to complete the action.'))
      return false
    } finally {
      setBusyKey('')
    }
  }

  const addAdmin = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    setAdding(true)
    setAddError('')
    setAddMessage('')
    try {
      const { data, error } = await client.functions.invoke('platform-admin-invite', {
        body: { action: 'invite', email: email.trim(), fullName: fullName.trim() || null },
      })
      if (error) throw new Error(await functionErrorText(error, 'Unable to send the invitation.'))
      const result = data as { ok?: boolean; error?: string; email?: string } | null
      if (!result?.ok) throw new Error(result?.error || 'Unable to send the invitation.')
      setAddMessage(`Invitation sent to ${result.email || email.trim()}.`)
      setEmail('')
      setFullName('')
      await queryClient.invalidateQueries({ queryKey: ['platform-admin-directory'] })
    } catch (caught) {
      setAddError(errorText(caught, 'Unable to send the invitation.'))
    } finally {
      setAdding(false)
    }
  }

  const confirmTargetAction = async () => {
    if (!confirmTarget) return
    const { action, row } = confirmTarget
    const key = action === 'remove' ? `remove:${row.user_id}` : `cancel:${row.email}`
    const body = action === 'remove' ? { action: 'remove', userId: row.user_id } : { action: 'cancel', email: row.email }
    await runAction(key, body, action === 'remove' ? 'Platform administrator removed.' : 'Invitation cancelled.')
    setConfirmTarget(null)
  }

  const rowBusy = (row: PlatformAdminDirectoryRow) => Boolean(busyKey) && row.kind === 'invitation' && busyKey.endsWith(row.email)
    || Boolean(busyKey) && row.kind === 'admin' && Boolean(row.user_id) && busyKey.endsWith(String(row.user_id))

  const columns: DataTableColumn<PlatformAdminDirectoryRow>[] = [
    {
      id: 'email',
      header: 'Email',
      headerClassName: 'whitespace-nowrap',
      cell: (row) => (
        <span className="inline-flex flex-wrap items-center gap-1.5 text-sm font-medium text-foreground">
          {row.email}
          {row.kind === 'admin' && row.user_id === currentUserId && <Badge tone="accent">You</Badge>}
        </span>
      ),
    },
    {
      id: 'name',
      header: 'Name',
      headerClassName: 'whitespace-nowrap',
      cell: (row) => <span className="text-sm text-muted">{row.full_name || '—'}</span>,
    },
    {
      id: 'status',
      header: 'Status',
      headerClassName: 'whitespace-nowrap',
      cell: (row) => <Badge tone={statusTones[row.status]}>{statusLabels[row.status]}</Badge>,
    },
    {
      id: 'sent',
      header: 'Added / Sent',
      headerClassName: 'whitespace-nowrap',
      cell: (row) => (
        <span className="whitespace-nowrap font-mono text-xs text-muted">
          {formatDateTime(row.kind === 'admin' ? row.created_at : row.last_sent_at || row.created_at)}
        </span>
      ),
    },
    {
      id: 'expires',
      header: 'Expires',
      headerClassName: 'whitespace-nowrap',
      cell: (row) => (
        <span className="whitespace-nowrap font-mono text-xs text-muted">
          {row.expires_at ? formatDateTime(row.expires_at) : '—'}
        </span>
      ),
    },
    {
      id: 'actions',
      header: '',
      align: 'right',
      cell: (row) => {
        if (row.kind === 'admin' && row.user_id === currentUserId) return <span className="text-xs text-muted">—</span>
        if (rowBusy(row)) return <span className="text-xs text-muted">Working…</span>
        const items: DropdownMenuItem[] = row.status === 'active'
          ? [
              {
                id: 'remove',
                label: 'Remove admin',
                tone: 'danger' as const,
                onSelect: () => setConfirmTarget({ action: 'remove', row }),
              },
            ]
          : [
              {
                id: 'resend',
                label: 'Resend invitation',
                onSelect: () => {
                  void runAction(`resend:${row.email}`, { action: 'resend', email: row.email }, `Invitation resent to ${row.email}.`)
                },
              },
              {
                id: 'cancel',
                label: 'Cancel invitation',
                tone: 'danger' as const,
                onSelect: () => setConfirmTarget({ action: 'cancel', row }),
              },
            ]
        return (
          <DropdownMenu
            label={<Icon name="more" size={16} aria-hidden="true" />}
            items={items}
            showChevron={false}
            variant="ghost"
            size="sm"
            align="end"
          />
        )
      },
    },
  ]

  return (
    <div className="grid gap-5">
      <PageHeader
        eyebrow="Platform console"
        title="Platform admins"
        description="Platform administrator accounts and invitations. Platform administrators never belong to a company."
      />

      <Card className="grid gap-4 p-5 shadow-none">
        <div className="grid gap-1">
          <h2 className="font-display text-base font-semibold text-foreground">Invite a platform administrator</h2>
          <p className="text-sm text-muted">
            Enter the email to invite. Platform administrator emails must not be company users or existing SentinelQHSE
            accounts; a separate platform-only account is invited with a 24-hour set-up link.
          </p>
        </div>
        <form className="grid gap-3 sm:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto] sm:items-end" onSubmit={addAdmin}>
          <Field label="Email" htmlFor="platform-admin-invite-email">
            <Input id="platform-admin-invite-email" type="email" value={email} onChange={(event) => setEmail(event.target.value)} placeholder="name@example.com" required />
          </Field>
          <Field label="Display name (optional)" htmlFor="platform-admin-invite-name">
            <Input id="platform-admin-invite-name" value={fullName} onChange={(event) => setFullName(event.target.value)} placeholder="Full name" />
          </Field>
          <Button type="submit" size="sm" loading={adding}>Send invitation</Button>
        </form>
        {addError && <Alert tone="danger">{addError}</Alert>}
        {addMessage && <Alert tone="success">{addMessage}</Alert>}
      </Card>

      {actionError && <Alert tone="danger">{actionError}</Alert>}
      {actionMessage && <Alert tone="success">{actionMessage}</Alert>}
      {directory.isError && <Alert tone="danger">{errorText(directory.error, 'Unable to load platform administrators.')}</Alert>}

      <Card className="overflow-hidden p-0 shadow-none">
        <DataTable
          columns={columns}
          rows={directory.data || []}
          rowKey={(row) => `${row.kind}:${row.email}`}
          loading={directory.isPending}
          loadingRows={4}
          empty={<span className="text-sm text-muted">No platform administrators or invitations.</span>}
        />
      </Card>

      <Dialog
        open={Boolean(confirmTarget)}
        onClose={() => { if (!busyKey) setConfirmTarget(null) }}
        title={confirmTarget?.action === 'remove' ? 'Remove platform admin?' : 'Cancel invitation?'}
        description={confirmTarget?.row.email}
        closeOnBackdrop={!busyKey}
        closeOnEscape={!busyKey}
        footer={
          <>
            <Button type="button" variant="outline" size="sm" disabled={Boolean(busyKey)} onClick={() => setConfirmTarget(null)}>
              Keep
            </Button>
            <Button type="button" variant="danger" size="sm" loading={Boolean(busyKey)} onClick={() => void confirmTargetAction()}>
              {confirmTarget?.action === 'remove' ? 'Remove admin' : 'Cancel invitation'}
            </Button>
          </>
        }
      >
        <p className="text-sm text-muted">
          {confirmTarget?.action === 'remove'
            ? 'They will lose access to the platform console and their platform-only account will be deleted.'
            : 'The invitation link will stop working and the unaccepted platform-only account will be deleted.'}
        </p>
        {actionError && <Alert tone="danger" className="mt-3">{actionError}</Alert>}
      </Dialog>
    </div>
  )
}
