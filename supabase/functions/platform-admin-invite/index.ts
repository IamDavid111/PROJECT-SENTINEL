import { createClient } from 'npm:@supabase/supabase-js@2'
import { sendPlatformAdminInviteEmail } from '../_shared/inviteEmail.ts'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

type InviteAction = 'invite' | 'resend' | 'cancel' | 'remove'

type RequestBody = {
  action?: InviteAction
  email?: string
  fullName?: string
  userId?: string
}

const INVITE_EXPIRY_HOURS = 24

function jsonResponse(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  })
}

function normalizeEmail(value: unknown) {
  return typeof value === 'string' ? value.trim().toLowerCase() : ''
}

function validEmail(email: string) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)
}

function validUuid(value: unknown): value is string {
  return typeof value === 'string' && /^[\da-f-]{36}$/i.test(value)
}

async function findAuthUserByEmail(adminClient: ReturnType<typeof createClient>, email: string) {
  let page = 1
  while (true) {
    const { data, error } = await adminClient.auth.admin.listUsers({ page, perPage: 1000 })
    if (error) throw error
    const users = data?.users || []
    const found = users.find((user) => (user.email || '').trim().toLowerCase() === email)
    if (found) return found
    if (users.length < 1000) return null
    page += 1
  }
}

async function hasCompanyAccount(adminClient: ReturnType<typeof createClient>, userId: string) {
  const [{ data: profile, error: profileError }, { data: membership, error: membershipError }] = await Promise.all([
    adminClient.from('profiles').select('id').eq('id', userId).maybeSingle(),
    adminClient.from('memberships').select('id').eq('user_id', userId).limit(1).maybeSingle(),
  ])
  if (profileError) throw profileError
  if (membershipError) throw membershipError
  return Boolean(profile || membership)
}

async function logPlatformEvent(
  adminClient: ReturnType<typeof createClient>,
  platformAdminId: string,
  event: string,
  metadata: Record<string, unknown> = {},
) {
  await adminClient.from('platform_access_logs').insert({
    platform_admin_id: platformAdminId,
    organization_id: null,
    event,
    metadata,
  })
}

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (request.method !== 'POST') return jsonResponse({ error: 'Method not allowed' }, 405)

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL')
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
    if (!supabaseUrl || !anonKey || !serviceRoleKey) throw new Error('Platform admin invite service is not configured')

    const authorization = request.headers.get('Authorization')
    if (!authorization) return jsonResponse({ error: 'Authentication is required.' }, 401)
    const userClient = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: authorization } } })
    const { data: { user }, error: userError } = await userClient.auth.getUser()
    if (userError || !user) return jsonResponse({ error: 'Invalid authentication token.' }, 401)

    const { data: platformProfile, error: platformError } = await userClient.rpc('platform_admin_me')
    if (platformError || !platformProfile) {
      return jsonResponse({ error: 'This account is not a platform administrator.' }, 403)
    }

    const body = await request.json().catch(() => ({})) as RequestBody
    const action: InviteAction = body.action === 'resend' || body.action === 'cancel' || body.action === 'remove' ? body.action : 'invite'
    const adminClient = createClient(supabaseUrl, serviceRoleKey)

    if (action === 'remove') {
      const targetUserId = body.userId
      if (!validUuid(targetUserId)) return jsonResponse({ error: 'A valid platform administrator ID is required.' }, 400)
      if (targetUserId === user.id) {
        return jsonResponse({ error: 'You cannot remove your own platform administrator access.' }, 400)
      }
      const { data: targetAdmin, error: targetError } = await adminClient
        .from('platform_admins')
        .select('user_id, email')
        .eq('user_id', targetUserId)
        .maybeSingle()
      if (targetError) throw targetError
      if (!targetAdmin) return jsonResponse({ error: 'Platform administrator not found.' }, 404)

      const { error: deleteAdminError } = await adminClient.from('platform_admins').delete().eq('user_id', targetUserId)
      if (deleteAdminError) throw deleteAdminError
      const companyAccount = await hasCompanyAccount(adminClient, targetUserId)
      if (!companyAccount) {
        await adminClient.auth.admin.deleteUser(targetUserId)
      }
      await logPlatformEvent(adminClient, user.id, 'platform_admin_removed', {
        removed_user_id: targetUserId,
        email: targetAdmin.email,
      })
      return jsonResponse({ ok: true })
    }

    const email = normalizeEmail(body.email)
    if (!validEmail(email)) return jsonResponse({ error: 'Enter a valid email address.' }, 400)

    if (action === 'invite') {
      const { data: existingAdmin, error: existingAdminError } = await adminClient
        .from('platform_admins')
        .select('user_id')
        .ilike('email', email)
        .maybeSingle()
      if (existingAdminError) throw existingAdminError
      if (existingAdmin) return jsonResponse({ error: 'This email is already a platform administrator.' }, 409)

      const { data: existingInvitation, error: invitationLookupError } = await adminClient
        .from('platform_admin_invitations')
        .select('id, expires_at')
        .ilike('email', email)
        .maybeSingle()
      if (invitationLookupError) throw invitationLookupError
      if (existingInvitation) {
        return jsonResponse({ error: 'An invitation already exists for this email. Use Resend or Cancel on the pending row.' }, 409)
      }

      const existingUser = await findAuthUserByEmail(adminClient, email)
      if (existingUser) {
        return jsonResponse({
          error: 'This email already has a SentinelQHSE account. Platform administrators must use a separate account that is not attached to any company or the company app.',
        }, 409)
      }

      const origin = request.headers.get('origin')
      if (!origin) return jsonResponse({ error: 'Unable to determine where to send the invitation link.' }, 400)
      const inviteRedirectUrl = `${origin}/?admin_invite=1`

      const { data: linked, error: linkError } = await adminClient.auth.admin.generateLink({
        type: 'invite',
        email,
        options: { redirectTo: inviteRedirectUrl },
      })
      if (linkError || !linked?.properties?.action_link || !linked.user?.id) {
        return jsonResponse({ error: linkError?.message || 'Unable to create the invitation link.' }, 502)
      }
      const actionLink = linked.properties.action_link
      const expiresAt = new Date(Date.now() + INVITE_EXPIRY_HOURS * 60 * 60 * 1000).toISOString()
      const fullName = typeof body.fullName === 'string' && body.fullName.trim() ? body.fullName.trim() : null

      const { data: invitation, error: invitationError } = await adminClient
        .from('platform_admin_invitations')
        .insert({
          email,
          full_name: fullName,
          invited_by: user.id,
          expires_at: expiresAt,
          last_sent_at: new Date().toISOString(),
        })
        .select('id')
        .single()
      if (invitationError || !invitation) {
        await adminClient.auth.admin.deleteUser(linked.user.id)
        return jsonResponse({ error: invitationError?.message || 'Unable to save the invitation.' }, 500)
      }

      try {
        await sendPlatformAdminInviteEmail({
          recipientEmail: email,
          inviteUrl: actionLink,
          expiresInHours: INVITE_EXPIRY_HOURS,
          fullName,
        })
      } catch (emailError) {
        await adminClient.from('platform_admin_invitations').delete().eq('id', invitation.id)
        await adminClient.auth.admin.deleteUser(linked.user.id)
        const message = emailError instanceof Error ? emailError.message : 'The invitation email could not be sent.'
        return jsonResponse({ error: message }, 502)
      }

      await logPlatformEvent(adminClient, user.id, 'platform_admin_invited', {
        email,
        invitation_id: invitation.id,
        expires_at: expiresAt,
      })
      return jsonResponse({ ok: true, email, expiresAt })
    }

    // Resend and cancel both target an existing invitation row.
    const { data: invitation, error: invitationLookupError } = await adminClient
      .from('platform_admin_invitations')
      .select('id, email, full_name, expires_at')
      .ilike('email', email)
      .maybeSingle()
    if (invitationLookupError) throw invitationLookupError
    if (!invitation) return jsonResponse({ error: 'No pending or expired invitation was found for this email.' }, 404)

    const existingUser = await findAuthUserByEmail(adminClient, email)

    if (action === 'cancel') {
      if (existingUser) {
        const companyAccount = await hasCompanyAccount(adminClient, existingUser.id)
        const { data: activeAdmin } = await adminClient.from('platform_admins').select('user_id').eq('user_id', existingUser.id).maybeSingle()
        if (!companyAccount && !activeAdmin) {
          await adminClient.auth.admin.deleteUser(existingUser.id)
        }
      }
      const { error: deleteError } = await adminClient.from('platform_admin_invitations').delete().eq('id', invitation.id)
      if (deleteError) throw deleteError
      await logPlatformEvent(adminClient, user.id, 'platform_admin_invitation_cancelled', {
        email,
        invitation_id: invitation.id,
      })
      return jsonResponse({ ok: true })
    }

    // Resend: generateLink reuses the old token for an existing auth user, so remove the
    // unaccepted invitee first and create a fresh invite account/link.
    if (existingUser) {
      const companyAccount = await hasCompanyAccount(adminClient, existingUser.id)
      const { data: activeAdmin } = await adminClient.from('platform_admins').select('user_id').eq('user_id', existingUser.id).maybeSingle()
      if (companyAccount || activeAdmin) {
        return jsonResponse({ error: 'This invitation cannot be resent because the email already belongs to an account.' }, 409)
      }
      await adminClient.auth.admin.deleteUser(existingUser.id)
    }

    const origin = request.headers.get('origin')
    if (!origin) return jsonResponse({ error: 'Unable to determine where to send the invitation link.' }, 400)
    const { data: linked, error: linkError } = await adminClient.auth.admin.generateLink({
      type: 'invite',
      email,
      options: { redirectTo: `${origin}/?admin_invite=1` },
    })
    if (linkError || !linked?.properties?.action_link || !linked.user?.id) {
      return jsonResponse({ error: linkError?.message || 'Unable to create a fresh invitation link.' }, 502)
    }
    const expiresAt = new Date(Date.now() + INVITE_EXPIRY_HOURS * 60 * 60 * 1000).toISOString()
    const lastSentAt = new Date().toISOString()
    const { error: updateError } = await adminClient
      .from('platform_admin_invitations')
      .update({ expires_at: expiresAt, last_sent_at: lastSentAt })
      .eq('id', invitation.id)
    if (updateError) {
      await adminClient.auth.admin.deleteUser(linked.user.id)
      throw updateError
    }
    try {
      await sendPlatformAdminInviteEmail({
        recipientEmail: email,
        inviteUrl: linked.properties.action_link,
        expiresInHours: INVITE_EXPIRY_HOURS,
        fullName: invitation.full_name,
      })
    } catch (emailError) {
      await adminClient.from('platform_admin_invitations').update({ expires_at: new Date(Date.now() - 1000).toISOString() }).eq('id', invitation.id)
      await adminClient.auth.admin.deleteUser(linked.user.id)
      const message = emailError instanceof Error ? emailError.message : 'The invitation email could not be sent.'
      return jsonResponse({ error: message }, 502)
    }
    await logPlatformEvent(adminClient, user.id, 'platform_admin_invitation_resent', {
      email,
      invitation_id: invitation.id,
      expires_at: expiresAt,
    })
    return jsonResponse({ ok: true, email, expiresAt })
  } catch (error) {
    console.error('Platform admin invite action failed', error instanceof Error ? error.message : error)
    return jsonResponse({ error: 'Unable to complete the platform administrator action. Please try again.' }, 500)
  }
})
