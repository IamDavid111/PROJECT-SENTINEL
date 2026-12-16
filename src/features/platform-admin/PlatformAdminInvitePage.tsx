import { useEffect, useState } from 'react'
import type { FormEvent } from 'react'

import { pinAuthRouteToHash } from '../../app/routing'
import { Button, Field, Input } from '../../components/ui'
import { FormMessage } from '../../components/ui/form-message'
import { registrationSchema } from '../../lib/schemas'
import { supabase } from '../../lib/supabase'
import { AuthLayout } from '../auth/AuthLayout'
import { PasswordInput } from '../auth/PasswordInput'

type PlatformInvitation = {
  id: string
  email: string
  full_name: string | null
  expires_at: string
  expired: boolean
}

export function PlatformAdminInvitePage() {
  const [details, setDetails] = useState<PlatformInvitation | null>(null)
  const [loading, setLoading] = useState(true)
  const [fullName, setFullName] = useState('')
  const [password, setPassword] = useState('')
  const [confirmPassword, setConfirmPassword] = useState('')
  const [submitting, setSubmitting] = useState(false)
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')

  useEffect(() => {
    const loadInvitation = async () => {
      const { data: sessionData } = await supabase.auth.getSession()
      if (!sessionData.session) {
        setError('This invitation link must be opened from the invitation email.')
        setLoading(false)
        return
      }
      const { data, error: invitationError } = await supabase.rpc('get_platform_admin_invitation')
      if (invitationError) {
        setError('We could not load this invitation. Please ask for a new one.')
      } else if (!data) {
        setError('This invitation is invalid, was cancelled, or has already been used.')
      } else {
        const invitation = data as PlatformInvitation
        setDetails(invitation)
        setFullName(invitation.full_name || '')
      }
      setLoading(false)
    }
    void loadInvitation()
  }, [])

  useEffect(() => {
    if (details) pinAuthRouteToHash('admin-invite')
  }, [details])

  const completeSignup = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    if (!details || details.expired) return
    setError('')
    setMessage('')
    if (!fullName.trim()) {
      setError('Full name is required.')
      return
    }
    const passwordResult = registrationSchema.shape.password.safeParse(password)
    if (!passwordResult.success) {
      setError(passwordResult.error.issues[0]?.message || 'Password must be at least 8 characters.')
      return
    }
    if (password !== confirmPassword) {
      setError('Passwords do not match.')
      return
    }
    setSubmitting(true)
    const { error: passwordError } = await supabase.auth.updateUser({ password })
    if (passwordError) {
      setSubmitting(false)
      setError('We could not save your password. Please try again, or ask for a new invitation.')
      return
    }
    const { error: acceptError } = await supabase.rpc('accept_platform_admin_invitation', {
      p_full_name: fullName.trim(),
    })
    setSubmitting(false)
    if (acceptError) {
      setError(acceptError.message)
      return
    }
    setMessage('Your platform administrator account is ready. Opening the platform console…')
    window.setTimeout(() => { window.location.hash = '#admin' }, 800)
  }

  return (
    <AuthLayout
      title="Set up platform admin account"
      subtitle="Confirm your invitation and choose a password for the platform console."
    >
      {loading ? (
        <div className="flex items-center justify-center py-10 text-sm text-muted" role="status">
          Validating invitation…
        </div>
      ) : details && !details.expired ? (
        <form className="grid gap-4" onSubmit={completeSignup}>
          <Field label="Work email" htmlFor="platformInviteEmail">
            <Input id="platformInviteEmail" value={details.email} readOnly />
          </Field>
          <Field label="Full name" htmlFor="platformInviteFullName">
            <Input
              id="platformInviteFullName"
              value={fullName}
              onChange={(event) => setFullName(event.target.value)}
              autoComplete="name"
              required
            />
          </Field>
          <Field label="Password" htmlFor="platformInvitePassword" hint="At least 8 characters.">
            <PasswordInput
              id="platformInvitePassword"
              value={password}
              onChange={(event) => setPassword(event.target.value)}
              autoComplete="new-password"
              required
            />
          </Field>
          <Field label="Confirm password" htmlFor="platformInviteConfirmPassword">
            <PasswordInput
              id="platformInviteConfirmPassword"
              value={confirmPassword}
              onChange={(event) => setConfirmPassword(event.target.value)}
              autoComplete="new-password"
              required
            />
          </Field>
          <p className="text-xs text-muted">
            Invitation expires {new Date(details.expires_at).toLocaleString()}. Platform administrator accounts are
            separate from company accounts and never belong to a company.
          </p>
          <FormMessage error={error} success={message} />
          <Button type="submit" className="w-full" loading={submitting}>
            {submitting ? 'Setting up account…' : 'Set up account'}
          </Button>
        </form>
      ) : (
        <div className="grid gap-4">
          <FormMessage
            error={details?.expired
              ? 'This invitation has expired. Ask a platform administrator to resend the invitation.'
              : error}
            success={message}
          />
          <Button
            variant="outline"
            className="w-full"
            onClick={() => { window.location.hash = '#sign-in' }}
          >
            Return to sign in
          </Button>
        </div>
      )}
    </AuthLayout>
  )
}
