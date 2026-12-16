import { useState } from 'react'
import type { FormEvent } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQuery, useQueryClient } from '@tanstack/react-query'

import { Alert, Badge, Button, Card, DataTable, Dialog, Field, Input, PageHeader } from '../../components/ui'
import type { DataTableColumn } from '../../components/ui'
import { errorText, formatDateTime } from './adminTypes'
import type { PlatformAdminRow } from './adminTypes'

export function PlatformAdminsPage({ client, currentUserId }: { client: SupabaseClient; currentUserId: string }) {
  const queryClient = useQueryClient()
  const [email, setEmail] = useState('')
  const [fullName, setFullName] = useState('')
  const [adding, setAdding] = useState(false)
  const [addError, setAddError] = useState('')
  const [addMessage, setAddMessage] = useState('')
  const [removeTarget, setRemoveTarget] = useState<PlatformAdminRow | null>(null)
  const [removing, setRemoving] = useState(false)
  const [removeError, setRemoveError] = useState('')

  const admins = useQuery({
    queryKey: ['platform-admin-list'],
    queryFn: async () => {
      const { data, error } = await client.rpc('list_platform_admins')
      if (error) throw error
      return (data || []) as PlatformAdminRow[]
    },
  })

  const addAdmin = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    setAdding(true)
    setAddError('')
    setAddMessage('')
    try {
      const { error } = await client.rpc('add_platform_admin', {
        p_email: email,
        p_full_name: fullName.trim() || null,
      })
      if (error) throw error
      setEmail('')
      setFullName('')
      setAddMessage('Platform administrator added.')
      await queryClient.invalidateQueries({ queryKey: ['platform-admin-list'] })
    } catch (caught) {
      setAddError(errorText(caught, 'Unable to add the platform administrator.'))
    } finally {
      setAdding(false)
    }
  }

  const removeAdmin = async () => {
    if (!removeTarget) return
    setRemoving(true)
    setRemoveError('')
    try {
      const { error } = await client.rpc('remove_platform_admin', { p_user_id: removeTarget.user_id })
      if (error) throw error
      setRemoveTarget(null)
      await queryClient.invalidateQueries({ queryKey: ['platform-admin-list'] })
    } catch (caught) {
      setRemoveError(errorText(caught, 'Unable to remove the platform administrator.'))
    } finally {
      setRemoving(false)
    }
  }

  const columns: DataTableColumn<PlatformAdminRow>[] = [
    {
      id: 'email',
      header: 'Email',
      cell: (row) => (
        <span className="text-sm font-medium text-foreground">
          {row.email}
          {row.user_id === currentUserId && <Badge tone="accent" className="ml-2">You</Badge>}
        </span>
      ),
    },
    { id: 'name', header: 'Name', cell: (row) => <span className="text-sm text-muted">{row.full_name || '—'}</span> },
    { id: 'added', header: 'Added', cell: (row) => <span className="whitespace-nowrap font-mono text-xs text-muted">{formatDateTime(row.created_at)}</span> },
    {
      id: 'password',
      header: 'Password',
      cell: (row) => <Badge tone={row.must_change_password ? 'warning' : 'success'}>{row.must_change_password ? 'Temporary' : 'Changed'}</Badge>,
    },
    {
      id: 'actions',
      header: '',
      align: 'right',
      cell: (row) => (
        <Button
          type="button"
          variant="outline"
          size="sm"
          disabled={row.user_id === currentUserId}
          onClick={() => { setRemoveError(''); setRemoveTarget(row) }}
        >
          Remove
        </Button>
      ),
    },
  ]

  return (
    <div className="grid gap-5">
      <PageHeader
        eyebrow="Platform console"
        title="Platform admins"
        description="Accounts allowed to use this console. A platform administrator cannot belong to any company."
      />

      <Card className="grid gap-4 p-5 shadow-none">
        <div className="grid gap-1">
          <h2 className="font-display text-base font-semibold text-foreground">Add platform administrator</h2>
          <p className="text-sm text-muted">
            The account must already exist in Supabase Auth and must not have a company profile or membership. Accounts that belong to a company are rejected.
          </p>
        </div>
        <form className="grid gap-3 sm:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto] sm:items-end" onSubmit={addAdmin}>
          <Field label="Account email" htmlFor="platform-admin-add-email">
            <Input id="platform-admin-add-email" type="email" value={email} onChange={(event) => setEmail(event.target.value)} placeholder="name@example.com" required />
          </Field>
          <Field label="Display name (optional)" htmlFor="platform-admin-add-name">
            <Input id="platform-admin-add-name" value={fullName} onChange={(event) => setFullName(event.target.value)} placeholder="Full name" />
          </Field>
          <Button type="submit" size="sm" loading={adding}>Add administrator</Button>
        </form>
        {addError && <Alert tone="danger">{addError}</Alert>}
        {addMessage && <Alert tone="success">{addMessage}</Alert>}
      </Card>

      {admins.isError && <Alert tone="danger">{errorText(admins.error, 'Unable to load platform administrators.')}</Alert>}
      {removeError && !removeTarget && <Alert tone="danger">{removeError}</Alert>}

      <Card className="overflow-hidden p-0 shadow-none">
        <DataTable
          columns={columns}
          rows={admins.data || []}
          rowKey={(row) => row.user_id}
          loading={admins.isPending}
          loadingRows={3}
          empty={<span className="text-sm text-muted">No platform administrators recorded.</span>}
        />
      </Card>

      <Dialog
        open={Boolean(removeTarget)}
        onClose={() => { if (!removing) setRemoveTarget(null) }}
        title="Remove platform administrator?"
        description={removeTarget?.email}
        closeOnBackdrop={!removing}
        closeOnEscape={!removing}
        footer={
          <>
            <Button type="button" variant="outline" size="sm" disabled={removing} onClick={() => setRemoveTarget(null)}>Cancel</Button>
            <Button type="button" size="sm" loading={removing} onClick={() => void removeAdmin()}>Remove access</Button>
          </>
        }
      >
        <p className="text-sm text-muted">They will no longer be able to sign in to the platform console. Their auth account is not deleted.</p>
        {removeError && <Alert tone="danger" className="mt-3">{removeError}</Alert>}
      </Dialog>
    </div>
  )
}
