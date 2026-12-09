import { createClient } from 'npm:@supabase/supabase-js@2'
import { sendComplianceReminderEmail } from '../_shared/inviteEmail.ts'

const corsHeaders = {
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'content-type, x-compliance-reminder-secret',
}

type DispatchRequest = {
  complianceId?: string | null
  organizationId?: string | null
  singleAttempt?: boolean
}

type ComplianceEmailJob = {
  email_log_id: string
  compliance_id: string
  organization_name: string
  obligation_name: string
  recipient_name: string
  recipient_email: string
  milestone: string
  type: 'reminder' | 'escalation'
  expiry_date: string
  days_left: number
  responsible_names: string | null
}

function jsonResponse(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  })
}

function applicationBaseUrl() {
  const configured = Deno.env.get('COMPLIANCE_APP_URL') || Deno.env.get('INVITE_REDIRECT_URL')
  if (!configured) throw new Error('Compliance application URL is not configured')
  return configured.replace(/\/+$/, '')
}

async function sleep(milliseconds: number) {
  await new Promise((resolve) => setTimeout(resolve, milliseconds))
}

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (request.method !== 'POST') return jsonResponse({ error: 'Method not allowed' }, 405)

  try {
    const suppliedSecret = request.headers.get('x-compliance-reminder-secret')
    if (!suppliedSecret) return jsonResponse({ error: 'Service authentication is required' }, 401)

    const supabaseUrl = Deno.env.get('SUPABASE_URL')
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
    const dispatchSecret = Deno.env.get('COMPLIANCE_REMINDER_DISPATCH_SECRET')
    if (!supabaseUrl || !serviceRoleKey || !dispatchSecret) {
      throw new Error('Compliance reminder dispatcher is not configured')
    }
    if (suppliedSecret !== dispatchSecret) {
      return jsonResponse({ error: 'Service authentication is required' }, 401)
    }

    if (new URL(request.url).searchParams.get('dryRun') === '1') {
      return jsonResponse({ success: true, dryRun: true, sent: 0, failed: 0, processed: 0 })
    }
    const body = await request.json().catch(() => ({})) as DispatchRequest & { dryRun?: boolean }
    const maxProviderAttempts = body.singleAttempt === true ? 1 : 3
    if (body.dryRun === true) {
      return jsonResponse({ success: true, dryRun: true, sent: 0, failed: 0, processed: 0 })
    }
    const client = createClient(supabaseUrl, serviceRoleKey)
    const { error: evaluationError } = await client.rpc('evaluate_compliance_reminders', {
      p_compliance_id: body.complianceId || null,
      p_organization_id: body.organizationId || null,
      p_batch_size: 100,
    })
    if (evaluationError) throw new Error(evaluationError.message)

    const itemBaseUrl = applicationBaseUrl()
    let sent = 0
    let failed = 0
    let processed = 0
    while (processed < 200) {
      const { data, error: claimError } = await client.rpc('claim_compliance_reminder_emails', {
        p_compliance_id: body.complianceId || null,
        p_organization_id: body.organizationId || null,
        p_batch_size: 25,
      })
      if (claimError) throw new Error(claimError.message)
      const jobs = (data || []) as ComplianceEmailJob[]
      if (!jobs.length) break

      for (const job of jobs) {
        processed += 1
        let attempts = 0
        let delivered = false
        let lastError = 'delivery_failed'
        while (attempts < maxProviderAttempts && !delivered) {
          attempts += 1
          try {
            await sendComplianceReminderEmail({
              recipientEmail: job.recipient_email,
              recipientName: job.recipient_name,
              organizationName: job.organization_name,
              obligationName: job.obligation_name,
              expiryDate: job.expiry_date,
              daysLeft: job.days_left,
              type: job.type,
              responsibleNames: job.responsible_names,
              itemUrl: `${itemBaseUrl}/#legal-compliance-obligations-register?complianceId=${encodeURIComponent(job.compliance_id)}`,
            })
            delivered = true
          } catch (caught) {
            lastError = caught instanceof Error ? caught.message : 'delivery_failed'
            if (attempts < maxProviderAttempts) await sleep(attempts === 1 ? 250 : 1000)
          }
        }

        const { error: completionError } = await client.rpc('complete_compliance_reminder_email', {
          p_email_log_id: job.email_log_id,
          p_succeeded: delivered,
          p_attempts: attempts,
          p_error: delivered ? null : lastError,
        })
        if (completionError) {
          console.error(JSON.stringify({
            event: 'compliance_reminder_completion_failed',
            emailLogId: job.email_log_id,
            message: completionError.message,
          }))
        }
        if (delivered) sent += 1
        else failed += 1
      }
    }

    return jsonResponse({ success: true, sent, failed, processed })
  } catch (caught) {
    console.error(JSON.stringify({
      event: 'compliance_reminder_dispatch_failed',
      message: caught instanceof Error ? caught.message : 'Unexpected error',
    }))
    return jsonResponse({ success: false, error: 'Compliance reminder dispatch failed' }, 500)
  }
})
