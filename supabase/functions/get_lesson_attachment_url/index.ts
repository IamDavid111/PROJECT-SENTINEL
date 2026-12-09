import { createClient } from 'npm:@supabase/supabase-js@2'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Cache-Control': 'no-store',
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const json = (body: unknown, status = 200) => Response.json(body, {
  status,
  headers: corsHeaders,
})

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response(null, { headers: corsHeaders })
  if (request.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  const authorization = request.headers.get('Authorization')
  if (!authorization) return json({ error: 'Authentication required' }, 401)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return json({ error: 'Service unavailable' }, 503)
  }

  let attachmentId = ''
  try {
    const body = await request.json() as { attachmentId?: unknown }
    attachmentId = typeof body.attachmentId === 'string' ? body.attachmentId : ''
  } catch {
    return json({ error: 'Invalid request' }, 400)
  }
  if (!uuid.test(attachmentId)) return json({ error: 'Invalid request' }, 400)

  const caller = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
  })
  const admin = createClient(supabaseUrl, serviceRoleKey)

  const { data: { user }, error: authError } = await caller.auth.getUser()
  if (authError || !user) return json({ error: 'Authentication required' }, 401)

  const { data: context, error: accessError } = await caller.rpc(
    'get_lesson_attachment_url_context',
    { p_attachment_id: attachmentId },
  )
  if (accessError || !context || typeof context !== 'object') {
    return json({ error: 'Attachment unavailable' }, 404)
  }

  const storageBucket = (context as Record<string, unknown>).storage_bucket
  const storagePath = (context as Record<string, unknown>).storage_path
  const fileName = (context as Record<string, unknown>).file_name
  if (
    (storageBucket !== 'incident-evidence' && storageBucket !== 'anonymous-incident-evidence')
    || typeof storagePath !== 'string'
    || typeof fileName !== 'string'
  ) {
    return json({ error: 'Attachment unavailable' }, 404)
  }

  const { data, error } = await admin.storage
    .from(storageBucket)
    .createSignedUrl(storagePath, 60)
  if (error || !data?.signedUrl) {
    return json({ error: 'Unable to access attachment' }, 500)
  }

  return json({
    signedUrl: data.signedUrl,
    expiresIn: 60,
    fileName,
  })
})
