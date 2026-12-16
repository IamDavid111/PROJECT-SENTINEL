import { createClient } from 'npm:@supabase/supabase-js@2'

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

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (request.method !== 'POST') return jsonResponse({ error: 'Method not allowed' }, 405)

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL')
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
    if (!supabaseUrl || !anonKey || !serviceRoleKey) throw new Error('Evidence service is not configured')

    const authorization = request.headers.get('Authorization')
    if (!authorization) return jsonResponse({ error: 'Authentication is required.' }, 401)
    const userClient = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: authorization } } })
    const { data: { user }, error: userError } = await userClient.auth.getUser()
    if (userError || !user) return jsonResponse({ error: 'Invalid authentication token.' }, 401)

    const body = await request.json().catch(() => ({})) as { organizationId?: string; evidenceId?: string }
    if (!body.organizationId || !/^[\da-f-]{36}$/i.test(body.organizationId) || !body.evidenceId || !/^[\da-f-]{36}$/i.test(body.evidenceId)) {
      return jsonResponse({ error: 'A valid company and evidence ID are required.' }, 400)
    }

    const { data: hasAccess, error: accessError } = await userClient.rpc('platform_admin_has_access', {
      p_organization_id: body.organizationId,
    })
    if (accessError || hasAccess !== true) {
      return jsonResponse({ error: 'Active company access is required.' }, 403)
    }

    const adminClient = createClient(supabaseUrl, serviceRoleKey)
    const { data: evidence, error: evidenceError } = await adminClient
      .from('incident_evidence')
      .select('id, incident_id, storage_path, original_filename, organization_id')
      .eq('id', body.evidenceId)
      .eq('organization_id', body.organizationId)
      .maybeSingle()
    if (evidenceError) throw evidenceError
    if (!evidence) return jsonResponse({ error: 'Attachment not found.' }, 404)

    const { data: incident, error: incidentError } = await adminClient
      .from('incidents')
      .select('id, is_anonymous, status')
      .eq('id', evidence.incident_id)
      .eq('organization_id', body.organizationId)
      .maybeSingle()
    if (incidentError) throw incidentError
    if (!incident?.is_anonymous || incident.status === 'draft') {
      return jsonResponse({ error: 'Attachment not found.' }, 404)
    }

    const { data: signed, error: signError } = await adminClient.storage
      .from('incident-evidence')
      .createSignedUrl(evidence.storage_path as string, 300)
    if (signError || !signed?.signedUrl) throw signError || new Error('Unable to create the attachment link.')

    await adminClient.from('platform_access_logs').insert({
      platform_admin_id: user.id,
      organization_id: body.organizationId,
      event: 'opened_anonymous_evidence',
      incident_id: evidence.incident_id,
      metadata: { evidence_id: evidence.id },
    })

    return jsonResponse({ url: signed.signedUrl, fileName: evidence.original_filename })
  } catch (error) {
    console.error('Anonymous evidence link failed', error instanceof Error ? error.message : error)
    return jsonResponse({ error: 'Unable to open the attachment. Please try again.' }, 500)
  }
})
