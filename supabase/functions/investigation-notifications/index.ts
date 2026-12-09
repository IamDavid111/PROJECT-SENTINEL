import { createClient } from 'npm:@supabase/supabase-js@2'
import { sendInvestigationNotificationEmail } from '../_shared/inviteEmail.ts'

const allowedOrigins = new Set([
  'http://127.0.0.1:5173',
  'http://localhost:5173',
  Deno.env.get('PRODUCTION_APP_ORIGIN') || '',
])

function corsHeaders(request: Request) {
  const origin = request.headers.get('Origin') || ''
  return {
    'Access-Control-Allow-Origin': allowedOrigins.has(origin) ? origin : 'null',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Access-Control-Allow-Headers': 'authorization, apikey, x-client-info, content-type',
    'Vary': 'Origin',
  }
}

type EmailJob = {
  job_id: string
  recipient_id: string
  event_type: 'team_member_added' | 'incident_team_assigned' | 'incident_reporter_assigned' | 'incident_reporter_closed'
  incident_reference: string | null
  severity: string | null
  due_at: string | null
  organization_name: string
}

function jsonResponse(request: Request, body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders(request), 'Content-Type': 'application/json' },
  })
}

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') {
    const origin = request.headers.get('Origin') || ''
    if (!allowedOrigins.has(origin)) return jsonResponse(request, { error: 'Origin not allowed' }, 403)
    return new Response(null, { status: 204, headers: corsHeaders(request) })
  }
  const origin = request.headers.get('Origin') || ''
  if (origin && !allowedOrigins.has(origin)) return jsonResponse(request, { error: 'Origin not allowed' }, 403)
  if (request.method !== 'POST') return jsonResponse(request, { error: 'Method not allowed' }, 405)
  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL')
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
    if (!supabaseUrl || !anonKey || !serviceRoleKey) throw new Error('Notification service is not configured')

    const authorization = request.headers.get('Authorization')
    if (!authorization) return jsonResponse(request, { error: 'Authentication is required' }, 401)
    const userClient = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: authorization } } })
    const { data: { user }, error: userError } = await userClient.auth.getUser()
    if (userError || !user) return jsonResponse(request, { error: 'Invalid authentication token' }, 401)
    const adminClient = createClient(supabaseUrl, serviceRoleKey)
    let sent = 0
    let failed = 0

    for (let attempt = 0; attempt < 25; attempt += 1) {
      const { data, error: claimError } = await userClient.rpc('claim_next_investigation_email')
      if (claimError) throw new Error(claimError.message)
      const job = (data as EmailJob[] | null)?.[0]
      if (!job) break
      try {
        const [{ data: profile, error: profileError }, { data: authUser, error: recipientError }] = await Promise.all([
          adminClient.from('profiles').select('full_name, account_status').eq('id', job.recipient_id).maybeSingle(),
          adminClient.auth.admin.getUserById(job.recipient_id),
        ])
        if (profileError || recipientError || profile?.account_status !== 'active' || !authUser.user?.email) {
          throw new Error('recipient_unavailable')
        }
        await sendInvestigationNotificationEmail({
          recipientEmail: authUser.user.email,
          recipientName: profile.full_name || authUser.user.email,
          organizationName: job.organization_name,
          eventType: job.event_type,
          severity: job.severity,
          incidentReference: job.incident_reference,
          dueAt: job.due_at ? new Date(job.due_at).toLocaleString('en', {
            dateStyle: 'medium', timeStyle: 'short', timeZone: 'UTC',
          }) + ' UTC' : null,
        })
        const { error: completeError } = await userClient.rpc('complete_investigation_email', {
          p_job_id: job.job_id,
          p_succeeded: true,
          p_error: null,
        })
        if (completeError) throw new Error(completeError.message)
        sent += 1
      } catch (caught) {
        await userClient.rpc('complete_investigation_email', {
          p_job_id: job.job_id,
          p_succeeded: false,
          p_error: caught instanceof Error ? caught.message : 'delivery_failed',
        })
        failed += 1
      }
    }
    return jsonResponse(request, { success: true, sent, failed })
  } catch (caught) {
    console.error(JSON.stringify({
      event: 'investigation_notification_dispatch_failed',
      message: caught instanceof Error ? caught.message : 'Unexpected error',
    }))
    return jsonResponse(request, { success: false, error: 'Investigation notification delivery failed' }, 500)
  }
})
