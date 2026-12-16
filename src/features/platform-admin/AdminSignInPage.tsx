import { useState } from 'react'
import type { FormEvent } from 'react'

import { Button, Field, Input } from '../../components/ui'
import { FormMessage } from '../../components/ui/form-message'
import { isSupabaseConfigured, supabase } from '../../lib/supabase'
import { AuthLayout } from '../auth/AuthLayout'
import { PasswordInput } from '../auth/PasswordInput'

export function AdminSignInPage() {
  const [error, setError] = useState('')
  const [loading, setLoading] = useState(false)

  const submit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    setError('')
    const form = new FormData(event.currentTarget)
    const email = String(form.get('email') || '').trim()
    const password = String(form.get('password') || '')
    if (!email || !password) {
      setError('Email and password are required.')
      return
    }
    if (!isSupabaseConfigured) {
      setError('Supabase is not configured.')
      return
    }
    setLoading(true)
    const { error: signInError } = await supabase.auth.signInWithPassword({ email, password })
    if (signInError) {
      setError(signInError.message)
      setLoading(false)
      return
    }
    const { data: platformProfile, error: platformError } = await supabase.rpc('platform_admin_me')
    if (platformError || !platformProfile) {
      await supabase.auth.signOut()
      setError('This account is not a platform administrator.')
      setLoading(false)
      return
    }
    window.location.hash = '#admin'
    setLoading(false)
  }

  return (
    <AuthLayout
      title="Platform administrator sign in"
      subtitle="Restricted console for the SentinelQHSE platform team."
      footer={
        <div className="flex flex-wrap items-center justify-center gap-x-3 gap-y-2 text-[11px] text-muted">
          <span>Platform access only</span>
          <span aria-hidden="true">·</span>
          <a href="#/sign-in" className="font-medium text-brand-dark underline-offset-4 hover:underline">Company sign in</a>
        </div>
      }
    >
      <form className="grid gap-4" onSubmit={submit}>
        <Field label="Platform email" htmlFor="platform-admin-email">
          <Input id="platform-admin-email" name="email" type="email" autoComplete="email" placeholder="name@sentinelqhse.example" />
        </Field>
        <Field label="Password" htmlFor="platform-admin-password">
          <PasswordInput id="platform-admin-password" name="password" autoComplete="current-password" placeholder="Enter your password" />
        </Field>
        <FormMessage error={error} />
        <Button type="submit" className="w-full" loading={loading}>
          {loading ? 'Signing in…' : 'Sign in to platform console'}
        </Button>
      </form>
    </AuthLayout>
  )
}
