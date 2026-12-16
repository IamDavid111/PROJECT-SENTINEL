import { createClient } from 'npm:@supabase/supabase-js@2'
import { sendPlatformAccessTokenEmail } from '../_shared/inviteEmail.ts'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

function jsonResponse(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  })
}

function tokenAndHash() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
  const bytes = new Uint8Array(20)
  crypto.getRandomValues(bytes)
  let raw = ''
  for (const byte of bytes) raw += alphabet[byte % alphabet.length]
  const grouped = raw.match(/.{1,4}/g)?.join('-') || raw
  return { token: grouped, canonical: raw }
}

async function sha256Hex(value: string) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value))
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('')
}

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (request.method !== 'POST') return jsonResponse({ error: 'Method not allowed' }, 405)

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL')
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
    if (!supabaseUrl || !anonKey || !serviceRoleKey) throw new Error('Platform access service is not configured')

    const authorization = request.headers.get('Authorization')
    if (!authorization) return jsonResponse({ error: 'Authentication is required.' }, 401)
    const userClient = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: authorization } } })
    const { data: { user }, error: userError } = await userClient.auth.getUser()
    if (userError || !user) return jsonResponse({ error: 'Invalid authentication token.' }, 401)

    const body = await request.json().catch(() => ({})) as { organizationId?: string }
    if (!body.organizationId || !/^[\da-f-]{36}$/i.test(body.organizationId)) {
      return jsonResponse({ error: 'A valid company ID is required.' }, 400)
    }
    const organizationId = body.organizationId

    const { data: platformProfile, error: platformError } = await userClient.rpc('platform_admin_me')
    if (platformError || !platformProfile) {
      return jsonResponse({ error: 'This account is not a platform administrator.' }, 403)
    }

    const adminClient = createClient(supabaseUrl, serviceRoleKey)
    const { data: organization, error: organizationError } = await adminClient
      .from('organizations')
      .select('company_name')
      .eq('id', organizationId)
      .maybeSingle()
    if (organizationError) throw organizationError
    if (!organization?.company_name) return jsonResponse({ error: 'Company not found.' }, 404)

    const { data: recentRequests, error: recentError } = await adminClient
      .from('platform_access_requests')
      .select('id, status, created_at')
      .eq('organization_id', organizationId)
      .order('created_at', { ascending: false })
      .limit(1)
    if (recentError) throw recentError
    const recent = recentRequests?.[0]
    if (recent && Date.now() - new Date(recent.created_at).getTime() < 5 * 60 * 1000) {
      return jsonResponse({ error: 'An access token was requested for this company in the last 5 minutes. Wait a few minutes before requesting another one.' }, 429)
    }

    const { data: superAdminRoles, error: superAdminError } = await adminClient
      .from('memberships')
      .select('user_id')
      .eq('organization_id', organizationId)
      .eq('role', 'Super Administrator')
    if (superAdminError) throw superAdminError
    const superAdminIds = [...new Set((superAdminRoles || []).map((row) => row.user_id as string))]
    if (!superAdminIds.length) {
      return jsonResponse({ error: 'This company has no Super Administrator to receive the access token.' }, 400)
    }

    const { data: profiles, error: profilesError } = await adminClient
      .from('profiles')
      .select('id, account_status')
      .eq('organization_id', organizationId)
      .in('id', superAdminIds)
    if (profilesError) throw profilesError
    const activeIds = new Set((profiles || []).filter((row) => row.account_status === 'active').map((row) => row.id as string))
    const recipients: string[] = []
    for (const id of superAdminIds) {
      if (!activeIds.has(id)) continue
      const { data: userResult, error: lookupError } = await adminClient.auth.admin.getUserById(id)
      if (lookupError || !userResult.user?.email) continue
      recipients.push(userResult.user.email)
    }
    if (!recipients.length) {
      return jsonResponse({ error: 'This company has no active Super Administrator with an email address.' }, 400)
    }

    const { data: pendingRequests, error: pendingError } = await adminClient
      .from('platform_access_requests')
      .select('id')
      .eq('organization_id', organizationId)
      .eq('status', 'pending')
    if (pendingError) throw pendingError
    if (pendingRequests?.length) {
      const { error: cancelError } = await adminClient
        .from('platform_access_requests')
        .update({ status: 'cancelled' })
        .eq('organization_id', organizationId)
        .eq('status', 'pending')
      if (cancelError) throw cancelError
    }

    const { token, canonical } = tokenAndHash()
    const tokenHash = await sha256Hex(canonical)
    const expiresInMinutes = 60
    const expiresAt = new Date(Date.now() + expiresInMinutes * 60 * 1000).toISOString()

    const { data: insertedRequest, error: insertError } = await adminClient
      .from('platform_access_requests')
      .insert({
        organization_id: organizationId,
        requested_by: user.id,
        token_hash: tokenHash,
        status: 'pending',
        expires_at: expiresAt,
      })
      .select('id')
      .single()
    if (insertError || !insertedRequest) throw insertError || new Error('Unable to create the access request.')

    let sent = 0
    let lastFailure = ''
    for (const recipientEmail of recipients) {
      try {
        await sendPlatformAccessTokenEmail({
          recipientEmail,
          companyName: organization.company_name,
          token,
          expiresInMinutes,
        })
        sent += 1
      } catch (emailError) {
        lastFailure = emailError instanceof Error ? emailError.message : 'Email delivery failed.'
      }
    }

    if (!sent) {
      await adminClient.from('platform_access_requests').update({ status: 'cancelled' }).eq('id', insertedRequest.id)
      return jsonResponse({ error: lastFailure || 'The access token could not be emailed to the company administrators.' }, 502)
    }

    await adminClient.from('platform_access_logs').insert({
      platform_admin_id: user.id,
      organization_id: organizationId,
      event: 'access_requested',
      metadata: { request_id: insertedRequest.id, emailed_admins: sent, recipient_count: recipients.length },
    })

    // Temporary testing aid: when PLATFORM_ACCESS_TEST_MODE=true the requester (already
    // verified as a platform admin) also receives the token in the response so the
    // request-to-unlock flow can be exercised without access to the company inbox.
    // Never enable this outside testing; removing the secret restores the default.
    const testMode = Deno.env.get('PLATFORM_ACCESS_TEST_MODE') === 'true'

    return jsonResponse({
      ok: true,
      requestId: insertedRequest.id,
      sentTo: sent,
      expiresInMinutes,
      ...(testMode ? { testToken: token } : {}),
    })
  } catch (error) {
    console.error('Platform access request failed', error instanceof Error ? error.message : error)
    return jsonResponse({ error: 'Unable to request company access. Please try again.' }, 500)
  }
})
