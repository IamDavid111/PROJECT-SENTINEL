import { createClient } from 'npm:@supabase/supabase-js@2'
import { sendLessonNotificationEmail } from '../_shared/inviteEmail.ts'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'content-type, x-lessons-notification-secret',
}

type EmailJob = {
  job_id: string
  lesson_id: string
  recipient_id: string
  lesson_title: string
  organization_name: string
  subject: string | null
  message: string | null
}

const json = (body: Record<string, unknown>, status = 200) =>
  Response.json(body, { status, headers: corsHeaders })

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response(null, { headers: corsHeaders })
  if (request.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (!supabaseUrl || !serviceRoleKey) return json({ error: 'Service unavailable' }, 503)

  const secret = request.headers.get('x-lessons-notification-secret') || ''
  const admin = createClient(supabaseUrl, serviceRoleKey)
  const { data: valid, error: secretError } = await admin.rpc(
    'validate_lessons_notification_dispatch_secret',
    { p_secret: secret },
  )
  if (secretError || valid !== true) return json({ error: 'Not authorized' }, 401)

  let sent = 0
  let failed = 0
  for (let attempt = 0; attempt < 25; attempt += 1) {
    const { data, error } = await admin.rpc('claim_lesson_notification_email')
    if (error) return json({ error: 'Unable to claim notification' }, 500)
    const job = (data as EmailJob[] | null)?.[0]
    if (!job) break
    try {
      const [{ data: profile, error: profileError }, { data: authUser, error: authError }] =
        await Promise.all([
          admin.from('profiles')
            .select('full_name, account_status')
            .eq('id', job.recipient_id)
            .maybeSingle(),
          admin.auth.admin.getUserById(job.recipient_id),
        ])
      if (
        profileError
        || authError
        || profile?.account_status !== 'active'
        || !authUser.user?.email
      ) {
        throw new Error('recipient_unavailable')
      }
      await sendLessonNotificationEmail({
        recipientEmail: authUser.user.email,
        recipientName: profile.full_name || authUser.user.email,
        organizationName: job.organization_name,
        lessonTitle: job.lesson_title,
        subject: job.subject || undefined,
        notificationMessage: job.message || undefined,
      })
      const { error: completeError } = await admin.rpc('complete_lesson_notification_email', {
        p_job_id: job.job_id,
        p_succeeded: true,
        p_error: null,
      })
      if (completeError) throw new Error(completeError.message)
      sent += 1
    } catch (caught) {
      await admin.rpc('complete_lesson_notification_email', {
        p_job_id: job.job_id,
        p_succeeded: false,
        p_error: caught instanceof Error ? caught.message : 'delivery_failed',
      })
      failed += 1
    }
  }
  return json({ success: true, sent, failed })
})
