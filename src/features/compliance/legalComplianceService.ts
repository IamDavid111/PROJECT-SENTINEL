import type { SupabaseClient } from '@supabase/supabase-js'
import { getDocumentUploadMimeType } from '../../lib/documentUpload'

const LEGAL_COMPLIANCE_BUCKET = 'legal-compliance-documents'

export type ComplianceCategory = 'license' | 'permit' | 'approval' | 'certification' | 'other'
export type ComplianceScopeType = 'organization' | 'site' | 'department'
export type ComplianceStatus = 'not_assessed' | 'compliant' | 'non_compliant' | 'under_review'

export interface LegalComplianceObligation {
  id: string
  organization_id: string
  obligation_name: string
  category: ComplianceCategory
  issuing_authority: string
  scope_type: ComplianceScopeType
  site_id: string | null
  department: string | null
  created_at: string
  updated_at: string
  deleted_at: string | null
  active_version: LegalComplianceVersion
  versions: LegalComplianceVersion[]
  responsible_persons: ComplianceResponsiblePerson[]
  escalation_contact: ComplianceEscalationContact | null
}

export interface LegalComplianceVersion {
  id: string
  organization_id: string
  obligation_id: string
  version_number: number
  is_active: boolean
  lifecycle_status: 'draft' | 'active' | 'superseded' | 'abandoned'
  issue_date: string
  expiry_date: string | null
  responsible_person_id: string
  compliance_status: ComplianceStatus
  document_path: string | null
  document_name: string | null
  document_mime_type: string | null
  document_size: number | null
  uploaded_by: string | null
  uploaded_at: string
  created_at: string
}

export interface LegalComplianceDraft {
  obligation_name: string
  category: ComplianceCategory
  issuing_authority: string
  scope_type: ComplianceScopeType
  site_id: string | null
  department: string | null
  issue_date: string
  expiry_date: string
  responsible_person_id: string
  compliance_status: ComplianceStatus
}

export interface ComplianceDocumentInput {
  path: string
  name: string
  mimeType: string
  size: number
}

export interface CompliancePlatformUser {
  id: string
  full_name: string
  email: string
}

export interface ComplianceResponsiblePerson {
  id: string
  compliance_id: string
  user_id: string | null
  name: string
  email: string
  created_at: string
}

export interface ComplianceEscalationContact {
  compliance_id: string
  user_id: string | null
  name: string | null
  email: string | null
}

export interface ComplianceContactInput {
  user_id: string | null
  name: string
  email: string
}

export interface ComplianceEmailLogEntry {
  id: string
  compliance_id: string
  obligation_name: string
  recipient_name: string
  recipient_email: string
  milestone: string
  type: 'reminder' | 'escalation'
  sent_at: string
  status: 'sent' | 'failed' | 'bounced'
  error_message: string | null
  total_count: number
}

export interface ComplianceEmailLogFilters {
  complianceId: string | null
  personQuery: string
  dateFrom: string
  dateTo: string
}

export type ComplianceExpiryState = 'no_expiry' | 'valid' | 'expiring_soon' | 'expired'

export interface LegalComplianceSummary {
  total: number
  valid: number
  expiring_soon: number
  expired: number
}

export const legalComplianceSummaryUpdatedEvent = 'legal-compliance-summary-updated'
export const legalComplianceExpiryChangedEvent = 'legal-compliance-expiry-changed'
export const DEFAULT_COMPLIANCE_REMINDER_INTERVALS = [60, 45, 30, 15, 7] as const

function notifyLegalComplianceSummaryUpdated(organizationId: string) {
  if (typeof window !== 'undefined') {
    window.dispatchEvent(new CustomEvent(legalComplianceSummaryUpdatedEvent, {
      detail: { organizationId },
    }))
  }
}

export function getComplianceExpiryState(expiryDate: string | null, today = new Date()): {
  state: ComplianceExpiryState
  daysRemaining: number | null
} {
  if (!expiryDate) return { state: 'no_expiry', daysRemaining: null }
  const todayUtc = Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), today.getUTCDate())
  const expiry = new Date(`${expiryDate}T00:00:00.000Z`).getTime()
  const daysRemaining = Math.round((expiry - todayUtc) / 86_400_000)
  return {
    state: daysRemaining < 0 ? 'expired' : daysRemaining <= 30 ? 'expiring_soon' : 'valid',
    daysRemaining,
  }
}

export async function getLegalComplianceSummary(client: SupabaseClient, organizationId: string): Promise<LegalComplianceSummary> {
  const { data, error } = await client.rpc('get_legal_compliance_obligation_summary', {
    p_organization_id: organizationId,
  })
  if (error) throw new Error(error.message || 'Unable to load the Legal and Compliance summary.')

  const summary = data?.[0]
  if (!summary) throw new Error('The Legal and Compliance summary was not returned.')
  const counts = [summary.total, summary.valid, summary.expiring_soon, summary.expired]
  if (counts.some((count) => typeof count !== 'number' || !Number.isSafeInteger(count) || count < 0)) {
    throw new Error('The Legal and Compliance summary contains invalid counts.')
  }

  return {
    total: summary.total,
    valid: summary.valid,
    expiring_soon: summary.expiring_soon,
    expired: summary.expired,
  }
}

export async function listComplianceEmailLog(
  client: SupabaseClient,
  organizationId: string,
  filters: ComplianceEmailLogFilters,
  page: number,
  pageSize = 25,
): Promise<{ rows: ComplianceEmailLogEntry[]; total: number }> {
  const { data, error } = await client.rpc('list_compliance_email_log', {
    p_organization_id: organizationId,
    p_compliance_id: filters.complianceId,
    p_person_query: filters.personQuery.trim() || null,
    p_date_from: filters.dateFrom || null,
    p_date_to: filters.dateTo || null,
    p_page: page,
    p_page_size: pageSize,
  })
  if (error) throw new Error(error.message || 'Unable to load the compliance email log.')
  const rows = (data || []) as ComplianceEmailLogEntry[]
  return {
    rows,
    total: rows[0]?.total_count ?? 0,
  }
}

export async function getLegalComplianceCapabilities(client: SupabaseClient, organizationId: string) {
  const [viewResponse, manageResponse, updateResponse] = await Promise.all([
    client.rpc('has_org_permission', { p_organization_id: organizationId, p_permission: 'view_legal_compliance_register' }),
    client.rpc('has_org_permission', { p_organization_id: organizationId, p_permission: 'manage_legal_compliance_obligations' }),
    client.rpc('has_org_permission', { p_organization_id: organizationId, p_permission: 'update_compliance' }),
  ])
  if (viewResponse.error || manageResponse.error || updateResponse.error) throw new Error('Unable to verify Legal and Compliance Register permissions.')
  return {
    canView: viewResponse.data === true,
    canManage: manageResponse.data === true,
    canUpdate: updateResponse.data === true,
  }
}

export async function listLegalComplianceObligations(client: SupabaseClient, organizationId: string): Promise<LegalComplianceObligation[]> {
  const { data: obligations, error: obligationsError } = await client
    .from('legal_compliance_obligations')
    .select('id, organization_id, obligation_name, category, issuing_authority, scope_type, site_id, department, created_at, updated_at, deleted_at')
    .eq('organization_id', organizationId)
    .is('deleted_at', null)
    .order('updated_at', { ascending: false })
  if (obligationsError) {
    console.warn('Unable to load legal and compliance obligations.', obligationsError)
    throw new Error('Unable to load compliance items. Please refresh and try again.')
  }
  if (!obligations?.length) return []

  const obligationIds = obligations.map((obligation) => obligation.id)
  const [versionsResult, peopleResult, escalationResult] = await Promise.all([
    client.from('legal_compliance_obligation_versions')
      .select('id, organization_id, obligation_id, version_number, is_active, lifecycle_status, issue_date, expiry_date, responsible_person_id, compliance_status, document_path, document_name, document_mime_type, document_size, uploaded_by, uploaded_at, created_at')
      .eq('organization_id', organizationId)
      .in('obligation_id', obligationIds)
      .in('lifecycle_status', ['active', 'superseded'])
      .order('version_number', { ascending: false }),
    client.from('compliance_responsible_persons')
      .select('id, compliance_id, user_id, name, email, created_at')
      .in('compliance_id', obligationIds)
      .order('created_at'),
    client.from('compliance_escalation_contact')
      .select('compliance_id, user_id, name, email')
      .in('compliance_id', obligationIds),
  ])
  if (versionsResult.error || peopleResult.error || escalationResult.error) {
    console.warn('Unable to load compliance item details.', {
      versions: versionsResult.error,
      responsiblePeople: peopleResult.error,
      escalation: escalationResult.error,
    })
    throw new Error('Unable to load compliance details. Please refresh and try again.')
  }
  const versions = versionsResult.data
  const responsiblePeopleByObligation = new Map<string, ComplianceResponsiblePerson[]>()
  for (const person of (peopleResult.data || []) as ComplianceResponsiblePerson[]) {
    responsiblePeopleByObligation.set(person.compliance_id, [
      ...(responsiblePeopleByObligation.get(person.compliance_id) || []),
      person,
    ])
  }
  const escalationByObligation = new Map(
    ((escalationResult.data || []) as ComplianceEscalationContact[]).map((contact) => [contact.compliance_id, contact]),
  )
  const versionsByObligation = new Map<string, LegalComplianceVersion[]>()
  for (const rawVersion of versions || []) {
    const version = rawVersion as LegalComplianceVersion
    versionsByObligation.set(version.obligation_id, [...(versionsByObligation.get(version.obligation_id) || []), version])
  }
  return (obligations || []).flatMap((obligation) => {
    const versions = versionsByObligation.get(obligation.id) || []
    const activeVersion = versions.find((version) => version.lifecycle_status === 'active' && version.is_active)
    if (!activeVersion) return []
    return [{
      ...obligation,
      active_version: activeVersion,
      versions: [activeVersion, ...versions.filter((version) => version.id !== activeVersion.id)],
      responsible_persons: responsiblePeopleByObligation.get(obligation.id) || [],
      escalation_contact: escalationByObligation.get(obligation.id) || null,
    } as LegalComplianceObligation]
  })
}

export async function listCompliancePlatformUsers(
  client: SupabaseClient,
  organizationId: string,
): Promise<CompliancePlatformUser[]> {
  const { data, error } = await client.rpc('list_compliance_platform_users', {
    p_organization_id: organizationId,
  })
  if (error) {
    console.warn('Unable to load compliance platform users.', error)
    throw new Error('Unable to load responsible-person options. Please refresh and try again.')
  }
  return (data || []) as CompliancePlatformUser[]
}

export async function saveComplianceResponsiblePersons(
  client: SupabaseClient,
  complianceId: string,
  people: ComplianceContactInput[],
): Promise<void> {
  const normalized = normalizeComplianceContacts(people)
  if (!normalized.length) throw new Error('Add at least one responsible person.')
  const { error } = await client.rpc('replace_compliance_responsible_persons', {
    p_compliance_id: complianceId,
    p_people: normalized,
  })
  if (error) throw new Error(error.message || 'Unable to save responsible persons.')
  evaluateComplianceRemindersInBackground(client, { complianceId })
}

export async function saveComplianceEscalationContact(
  client: SupabaseClient,
  complianceId: string,
  contact: ComplianceContactInput | null,
): Promise<void> {
  const normalized = contact ? normalizeComplianceContacts([contact])[0] : null
  const { error } = await client.rpc('set_compliance_escalation_contact', {
    p_compliance_id: complianceId,
    p_contact: normalized,
  })
  if (error) throw new Error(error.message || 'Unable to save the escalation contact.')
  evaluateComplianceRemindersInBackground(client, { complianceId })
}

export async function getComplianceReminderIntervals(
  client: SupabaseClient,
  organizationId: string,
): Promise<number[]> {
  const { data, error } = await client.from('compliance_reminder_settings')
    .select('intervals_days')
    .eq('organization_id', organizationId)
    .maybeSingle()
  if (error) {
    console.warn('Unable to load compliance reminder intervals.', error)
    throw new Error('Unable to load reminder settings. Please refresh and try again.')
  }
  return Array.isArray(data?.intervals_days)
    ? data.intervals_days as number[]
    : [...DEFAULT_COMPLIANCE_REMINDER_INTERVALS]
}

export async function saveComplianceReminderIntervals(
  client: SupabaseClient,
  organizationId: string,
  intervals: number[],
): Promise<number[]> {
  const normalized = normalizeComplianceReminderIntervals(intervals)
  const { data, error } = await client.rpc('save_compliance_reminder_intervals', {
    p_organization_id: organizationId,
    p_intervals_days: normalized,
  })
  if (error) throw new Error(error.message || 'Unable to save compliance reminder intervals.')
  evaluateComplianceRemindersInBackground(client, { organizationId })
  return Array.isArray(data) ? data as number[] : normalized
}

export function normalizeComplianceReminderIntervals(intervals: number[]): number[] {
  if (!intervals.length || intervals.some((value) => !Number.isInteger(value) || value < 1 || value > 365)) {
    throw new Error('Reminder intervals must be whole numbers from 1 to 365.')
  }
  const normalized = [...new Set(intervals)].sort((left, right) => right - left)
  if (normalized.length !== intervals.length) throw new Error('Reminder intervals cannot contain duplicates.')
  return normalized
}

export function onExpiryDateChanged(complianceId: string): void {
  if (typeof window !== 'undefined') {
    window.dispatchEvent(new CustomEvent(legalComplianceExpiryChangedEvent, {
      detail: { complianceId },
    }))
  }
}

function evaluateComplianceRemindersInBackground(
  client: SupabaseClient,
  scope: { complianceId: string; organizationId?: never } | { complianceId?: never; organizationId: string },
) {
  void client.rpc('request_compliance_reminder_evaluation', {
    p_compliance_id: scope.complianceId ?? null,
    p_organization_id: scope.organizationId ?? null,
  }).then(({ error }) => {
    if (error) console.warn('Unable to evaluate compliance reminders in the background.', error)
  })
}

function normalizeComplianceContacts(people: ComplianceContactInput[]): ComplianceContactInput[] {
  const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
  const normalized = people.map((person) => ({
    user_id: person.user_id,
    name: person.name.trim(),
    email: person.email.trim().toLowerCase(),
  }))
  if (normalized.some((person) => !person.name || !emailPattern.test(person.email))) {
    throw new Error('Enter a name and valid email for every contact.')
  }
  if (new Set(normalized.map((person) => person.email)).size !== normalized.length) {
    throw new Error('Responsible person emails must be unique for this compliance item.')
  }
  return normalized
}

export async function saveLegalComplianceObligation(
  client: SupabaseClient,
  organizationId: string,
  userId: string,
  draft: LegalComplianceDraft,
  obligationId?: string,
  document?: ComplianceDocumentInput,
): Promise<LegalComplianceObligation> {
  const parentValues = {
    organization_id: organizationId,
    obligation_name: draft.obligation_name.trim(),
    category: draft.category,
    issuing_authority: draft.issuing_authority.trim(),
    scope_type: draft.scope_type,
    site_id: draft.scope_type === 'site' ? draft.site_id : null,
    department: draft.scope_type === 'department' ? draft.department?.trim() || null : null,
    deleted_at: null,
  }
  let parent: Record<string, unknown>
  if (obligationId) {
    const { data: previousVersion, error: previousVersionError } = await client
      .from('legal_compliance_obligation_versions')
      .select('expiry_date')
      .eq('organization_id', organizationId)
      .eq('obligation_id', obligationId)
      .eq('is_active', true)
      .single()
    if (previousVersionError || !previousVersion) throw new Error(previousVersionError?.message || 'Unable to load the active obligation version.')
    const { data, error } = await client.from('legal_compliance_obligations')
      .update(parentValues)
      .eq('id', obligationId)
      .eq('organization_id', organizationId)
      .is('deleted_at', null)
      .select('*')
      .single()
    if (error || !data) throw new Error(error?.message || 'Unable to update the obligation.')
    parent = data as Record<string, unknown>
    const { data: version, error: versionError } = await client.from('legal_compliance_obligation_versions')
      .update({
        issue_date: draft.issue_date,
        expiry_date: draft.expiry_date || null,
        responsible_person_id: draft.responsible_person_id,
        compliance_status: draft.compliance_status,
        ...(document ? {
          document_path: document.path,
          document_name: document.name,
          document_mime_type: document.mimeType,
          document_size: document.size,
          uploaded_by: userId,
          uploaded_at: new Date().toISOString(),
        } : {}),
      })
      .eq('organization_id', organizationId)
      .eq('obligation_id', obligationId)
      .eq('is_active', true)
      .select('*')
      .single()
    if (versionError || !version) throw new Error(versionError?.message || 'Unable to update the active obligation version.')
    if (previousVersion.expiry_date !== (draft.expiry_date || null)) {
      onExpiryDateChanged(obligationId)
      evaluateComplianceRemindersInBackground(client, { complianceId: obligationId })
    }
    notifyLegalComplianceSummaryUpdated(organizationId)
    return { ...parent, active_version: version } as LegalComplianceObligation
  }

  const { data: createdParent, error: parentError } = await client.from('legal_compliance_obligations')
    .insert({ ...parentValues, created_by: userId })
    .select('*')
    .single()
  if (parentError || !createdParent) throw new Error(parentError?.message || 'Unable to create the obligation.')
  parent = createdParent as Record<string, unknown>
  const { data: createdVersion, error: versionError } = await client.from('legal_compliance_obligation_versions')
    .insert({
      organization_id: organizationId,
      obligation_id: createdParent.id,
      version_number: 1,
      is_active: true,
      issue_date: draft.issue_date,
      expiry_date: draft.expiry_date || null,
      responsible_person_id: draft.responsible_person_id,
      compliance_status: draft.compliance_status,
      uploaded_by: userId,
    })
    .select('*')
    .single()
  if (versionError || !createdVersion) {
    const { error: cleanupError } = await client.from('legal_compliance_obligations')
      .update({ deleted_at: new Date().toISOString() })
      .eq('id', createdParent.id)
      .eq('organization_id', organizationId)
    if (cleanupError) throw new Error('The obligation was created but its initial version could not be saved or cleaned up. Contact your Super Admin.')
    throw new Error(versionError?.message || 'Unable to create the initial obligation version.')
  }
  notifyLegalComplianceSummaryUpdated(organizationId)
  if (draft.expiry_date) {
    onExpiryDateChanged(createdParent.id)
    evaluateComplianceRemindersInBackground(client, { complianceId: createdParent.id })
  }
  return { ...parent, active_version: createdVersion } as LegalComplianceObligation
}

export function validateLegalComplianceDocument(file: File): void {
  getDocumentUploadMimeType(file)
}

export async function uploadLegalComplianceDocument(
  client: SupabaseClient,
  organizationId: string,
  obligationId: string,
  versionId: string,
  file: File,
): Promise<ComplianceDocumentInput> {
  validateLegalComplianceDocument(file)
  const mimeType = getDocumentUploadMimeType(file)
  const safeFilename = file.name.replace(/[^a-zA-Z0-9._-]/g, '_')
  const path = `${organizationId}/${obligationId}/${versionId}/${crypto.randomUUID()}-${safeFilename}`
  const { error } = await client.storage.from(LEGAL_COMPLIANCE_BUCKET).upload(path, file, { upsert: false, contentType: mimeType })
  if (error) throw new Error(error.message || 'Unable to upload the supporting document.')
  return { path, name: file.name, mimeType, size: file.size }
}

export async function setLegalComplianceDocument(
  client: SupabaseClient,
  organizationId: string,
  versionId: string,
  document: ComplianceDocumentInput | null,
  uploadedBy: string,
): Promise<void> {
  const { error } = await client.from('legal_compliance_obligation_versions')
    .update({
      document_path: document?.path ?? null,
      document_name: document?.name ?? null,
      document_mime_type: document?.mimeType ?? null,
      document_size: document?.size ?? null,
      uploaded_by: document ? uploadedBy : null,
      uploaded_at: new Date().toISOString(),
    })
    .eq('id', versionId)
    .eq('organization_id', organizationId)
    .select('id')
    .single()
  if (error) throw new Error(error.message || 'Unable to save supporting document details.')
}

export async function removeLegalComplianceDocument(client: SupabaseClient, path: string): Promise<void> {
  const { error } = await client.storage.from(LEGAL_COMPLIANCE_BUCKET).remove([path])
  if (error) throw new Error(error.message || 'Unable to remove the supporting document.')
}

export async function downloadLegalComplianceDocument(
  client: SupabaseClient,
  record: LegalComplianceObligation,
): Promise<{ blob: Blob; filename: string }> {
  return downloadLegalComplianceVersionDocument(client, record.active_version)
}

export async function downloadLegalComplianceVersionDocument(
  client: SupabaseClient,
  version: LegalComplianceVersion,
): Promise<{ blob: Blob; filename: string }> {
  const { document_path: path, document_name: filename } = version
  if (!path || !filename) throw new Error('No supporting document is attached.')
  const { data, error } = await client.storage.from(LEGAL_COMPLIANCE_BUCKET).download(path)
  if (error || !data) throw new Error(error?.message || 'Unable to download the supporting document.')
  return { blob: data, filename }
}

export async function beginLegalComplianceRenewal(client: SupabaseClient, organizationId: string, obligationId: string, draft: LegalComplianceDraft): Promise<LegalComplianceVersion> {
  const { data, error } = await client.rpc('begin_legal_compliance_renewal', {
    p_organization_id: organizationId,
    p_obligation_id: obligationId,
    p_issue_date: draft.issue_date,
    p_expiry_date: draft.expiry_date || null,
    p_responsible_person_id: draft.responsible_person_id,
    p_compliance_status: draft.compliance_status,
  })
  if (error || !data) throw new Error(error?.message || 'Unable to start the compliance renewal.')
  return data as LegalComplianceVersion
}

export async function activateLegalComplianceRenewal(client: SupabaseClient, organizationId: string, obligationId: string, versionId: string): Promise<LegalComplianceVersion> {
  const { data, error } = await client.rpc('activate_legal_compliance_renewal', {
    p_organization_id: organizationId,
    p_obligation_id: obligationId,
    p_version_id: versionId,
  })
  if (error || !data) throw new Error(error?.message || 'Unable to activate the compliance renewal.')
  onExpiryDateChanged(obligationId)
  evaluateComplianceRemindersInBackground(client, { complianceId: obligationId })
  notifyLegalComplianceSummaryUpdated(organizationId)
  return data as LegalComplianceVersion
}

export async function abandonLegalComplianceRenewal(client: SupabaseClient, organizationId: string, obligationId: string, versionId: string): Promise<void> {
  const { error } = await client.rpc('abandon_legal_compliance_renewal', {
    p_organization_id: organizationId,
    p_obligation_id: obligationId,
    p_version_id: versionId,
  })
  if (error) throw new Error(error.message || 'Unable to discard the unfinished renewal.')
}

export async function recordLegalComplianceRenewal(
  client: SupabaseClient,
  organizationId: string,
  complianceId: string,
  evidenceFileReference: string,
  previousExpiryDate: string | null,
  newExpiryDate: string,
): Promise<void> {
  const { error } = await client.rpc('record_legal_compliance_renewal', {
    p_organization_id: organizationId,
    p_compliance_id: complianceId,
    p_evidence_file_reference: evidenceFileReference,
    p_previous_expiry_date: previousExpiryDate,
    p_new_expiry_date: newExpiryDate,
  })
  if (error) throw new Error(error.message || 'Unable to record the compliance renewal.')
}

export async function softDeleteLegalComplianceObligation(
  client: SupabaseClient,
  organizationId: string,
  obligationId: string,
): Promise<void> {
  const { error } = await client.from('legal_compliance_obligations')
    .update({ deleted_at: new Date().toISOString() })
    .eq('id', obligationId)
    .eq('organization_id', organizationId)
    .is('deleted_at', null)
  if (error) throw new Error(error.message || 'Unable to delete the obligation.')
  notifyLegalComplianceSummaryUpdated(organizationId)
}