export type PlatformAdminProfile = {
  user_id: string
  email: string
  full_name: string | null
  must_change_password: boolean
}

export type PlatformAdminRow = {
  user_id: string
  email: string
  full_name: string | null
  created_at: string
  must_change_password: boolean
}

export type PlatformAdminDirectoryRow = {
  kind: 'admin' | 'invitation'
  user_id: string | null
  email: string
  full_name: string | null
  status: 'active' | 'pending' | 'expired'
  created_at: string
  last_sent_at: string | null
  expires_at: string | null
  invited_by: string | null
}

export type CompanySummary = {
  id: string
  name: string
  code: string | null
  industry: string | null
  country: string | null
  created_at: string
  users: number
  sites: number
  incidents: number
  open_actions: number
  inspections: number
  last_activity: string | null
}

export type CompanyAdministrator = {
  user_id: string
  full_name: string
  email: string | null
  account_status: string
}

export type CompanyDetail = CompanySummary & {
  state: string | null
  address: string | null
  contact_email: string | null
  contact_phone: string | null
  administrators: CompanyAdministrator[]
  site_list: Array<{ id: string; name: string }>
}

export type PlatformAccessStatus = {
  active: boolean
  expires_at: string | null
  pending: boolean
}

export type AnonymousReportSummary = {
  id: string
  reference_number: string
  title: string
  report_type: string
  status: string
  occurred_at: string | null
  reported_at: string | null
  created_at: string
  severity: string | null
  incident_category: string | null
  department: string | null
  shift: string | null
  site_name: string | null
}

export type AnonymousReportDetail = {
  incident: {
    id: string
    reference_number: string
    title: string
    description: string | null
    report_type: string
    status: string
    occurred_at: string | null
    reported_at: string | null
    created_at: string
    updated_at: string | null
    site_id: string | null
    site_name: string | null
    location: string | null
    department: string | null
    shift: string | null
    incident_category: string | null
    severity: string | null
    potential_severity: string | null
    effective_severity: string | null
    work_activity_context: string | null
    immediate_correction: string | null
    people_involved: string | null
    witnesses: string | null
    potential_root_cause: string | null
    equipment_involved: string | null
    weather_conditions: string | null
    contractor_involved: boolean | null
    contractor_organization: string | null
    environmental_impact: boolean | null
    injury_or_illness: boolean | null
    property_damage: boolean | null
    work_related: boolean | null
    accuracy_confirmed: boolean | null
  }
  evidence: Array<{
    id: string
    file_name: string
    mime_type: string
    file_size: number
    created_at: string
  }>
}

export type RevealedReporter = {
  user_id: string
  full_name: string
  email: string | null
  employee_id: string | null
  job_title: string | null
  department: string | null
  account_status: string | null
}

export function formatDateTime(value: string | null | undefined) {
  if (!value) return '—'
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? '—' : date.toLocaleString()
}

export function formatDate(value: string | null | undefined) {
  if (!value) return '—'
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? '—' : date.toLocaleDateString()
}

export function formatFileSize(bytes: number | null | undefined) {
  if (!bytes || bytes <= 0) return '—'
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
}

export function errorText(error: unknown, fallback: string) {
  if (error instanceof Error && error.message) return error.message
  if (error && typeof error === 'object' && 'message' in error) {
    const message = String((error as { message: unknown }).message || '')
    if (message) return message
  }
  return fallback
}

export async function functionErrorText(error: unknown, fallback: string) {
  const base = errorText(error, fallback)
  const context = error && typeof error === 'object' && 'context' in error ? (error as { context?: unknown }).context : null
  if (context && typeof context === 'object' && 'json' in context && typeof (context as { json?: unknown }).json === 'function') {
    try {
      const body = await (context as { json: () => Promise<unknown> }).json()
      if (body && typeof body === 'object' && 'error' in body && typeof (body as { error?: unknown }).error === 'string') {
        return (body as { error: string }).error
      }
    } catch {
      // Fall back to the generic message.
    }
  }
  return base
}

export function statusLabel(value: string) {
  return value.replaceAll('_', ' ').replace(/\b\w/g, (character) => character.toUpperCase())
}
