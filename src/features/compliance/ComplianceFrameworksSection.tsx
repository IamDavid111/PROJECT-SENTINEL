import { useCallback, useEffect, useState } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'

import { Alert, Button, Card, Combobox, Dialog, FileUpload, Select, Spinner, Tabs } from '../../components/ui'
import type { FileUploadItem } from '../../components/ui'
import { DOCUMENT_UPLOAD_ACCEPT } from '../../lib/documentUpload'
import { normalizeDepartmentSettings } from '../settings/companySettingsTypes'
import { ComplianceEmailLog } from './ComplianceEmailLog'
import {
  abandonLegalComplianceRenewal,
  activateLegalComplianceRenewal,
  beginLegalComplianceRenewal,
  getComplianceReminderIntervals,
  getLegalComplianceCapabilities,
  listCompliancePlatformUsers,
  listLegalComplianceObligations,
  recordLegalComplianceRenewal,
  removeLegalComplianceDocument,
  saveComplianceEscalationContact,
  saveComplianceReminderIntervals,
  saveComplianceResponsiblePersons,
  saveLegalComplianceObligation,
  setLegalComplianceDocument,
  softDeleteLegalComplianceObligation,
  uploadLegalComplianceDocument,
  validateLegalComplianceDocument,
  type ComplianceCategory,
  type ComplianceContactInput,
  type CompliancePlatformUser,
  type ComplianceScopeType,
  type ComplianceStatus,
  type LegalComplianceDraft,
  type LegalComplianceObligation,
} from './legalComplianceService'

type ContactDraft = {
  key: string
  selection: string
  userId: string | null
  name: string
  email: string
}

const EMPTY_DRAFT: LegalComplianceDraft = {
  obligation_name: '',
  category: 'license',
  issuing_authority: '',
  scope_type: 'organization',
  site_id: null,
  department: null,
  issue_date: '',
  expiry_date: '',
  responsible_person_id: '',
  compliance_status: 'not_assessed',
}

const EXTERNAL_CONTACT = '__external__'

function externalContact(): ContactDraft {
  return {
    key: crypto.randomUUID(),
    selection: EXTERNAL_CONTACT,
    userId: null,
    name: '',
    email: '',
  }
}

function emptyContact(): ContactDraft {
  return {
    key: crypto.randomUUID(),
    selection: '',
    userId: null,
    name: '',
    email: '',
  }
}

function contactFromRecord(person: { user_id: string | null; name: string; email: string }): ContactDraft {
  return {
    key: crypto.randomUUID(),
    selection: person.user_id || EXTERNAL_CONTACT,
    userId: person.user_id,
    name: person.name,
    email: person.email,
  }
}

function localDateOffset(days: number) {
  const date = new Date()
  date.setDate(date.getDate() + days)
  const year = date.getFullYear()
  const month = String(date.getMonth() + 1).padStart(2, '0')
  const day = String(date.getDate()).padStart(2, '0')
  return `${year}-${month}-${day}`
}

export function ComplianceFrameworksSection({ client, organizationId, userId }: {
  client: SupabaseClient
  organizationId: string
  userId: string
}) {
  const [records, setRecords] = useState<LegalComplianceObligation[]>([])
  const [people, setPeople] = useState<CompliancePlatformUser[]>([])
  const [sites, setSites] = useState<Array<{ id: string; name: string }>>([])
  const [departments, setDepartments] = useState<string[]>([])
  const [draft, setDraft] = useState<LegalComplianceDraft>(EMPTY_DRAFT)
  const [primaryEmail, setPrimaryEmail] = useState('')
  const [additionalPeople, setAdditionalPeople] = useState<ContactDraft[]>([])
  const [escalationContact, setEscalationContact] = useState<ContactDraft | null>(null)
  const [file, setFile] = useState<File | null>(null)
  const [editingRecord, setEditingRecord] = useState<LegalComplianceObligation | null>(null)
  const [renewTarget, setRenewTarget] = useState<LegalComplianceObligation | null>(null)
  const [renewalExpiry, setRenewalExpiry] = useState('')
  const [renewalFile, setRenewalFile] = useState<File | null>(null)
  const [reminderIntervals, setReminderIntervals] = useState<number[]>([60, 45, 30, 15, 7])
  const [canView, setCanView] = useState(false)
  const [canManage, setCanManage] = useState(false)
  const [canUpdate, setCanUpdate] = useState(false)
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [renewing, setRenewing] = useState(false)
  const [savingIntervals, setSavingIntervals] = useState(false)
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')

  const reload = useCallback(async () => {
    try {
      const permissions = await getLegalComplianceCapabilities(client, organizationId)
      setCanView(permissions.canView)
      setCanManage(permissions.canManage)
      setCanUpdate(permissions.canUpdate)
      if (!permissions.canView && !permissions.canManage && !permissions.canUpdate) {
        setRecords([])
        return
      }
      const [obligations, platformUsers, sitesResponse, departmentsResponse, intervals] = await Promise.all([
        listLegalComplianceObligations(client, organizationId),
        listCompliancePlatformUsers(client, organizationId),
        client.from('sites').select('id, name').eq('organization_id', organizationId).order('name'),
        client.from('company_settings').select('departments').eq('organization_id', organizationId).maybeSingle(),
        permissions.canManage
          ? getComplianceReminderIntervals(client, organizationId)
          : Promise.resolve([60, 45, 30, 15, 7]),
      ])
      if (sitesResponse.error) throw sitesResponse.error
      if (departmentsResponse.error) throw departmentsResponse.error
      setRecords(obligations)
      setPeople(platformUsers)
      setSites((sitesResponse.data || []) as Array<{ id: string; name: string }>)
      setDepartments(normalizeDepartmentSettings(departmentsResponse.data?.departments)
        .filter((department) => department.active && !department.deleted)
        .map((department) => department.name))
      setReminderIntervals(intervals)
    } catch (caught) {
      console.warn('Compliance Frameworks load failed.', caught)
      setError('Unable to load Compliance Frameworks. Please refresh and try again.')
    } finally {
      setLoading(false)
    }
  }, [client, organizationId])

  useEffect(() => {
    let active = true
    queueMicrotask(() => { if (active) void reload() })
    return () => { active = false }
  }, [reload])

  const resetForm = () => {
    setDraft(EMPTY_DRAFT)
    setPrimaryEmail('')
    setAdditionalPeople([])
    setEscalationContact(null)
    setFile(null)
    setEditingRecord(null)
  }

  const editRecord = (record: LegalComplianceObligation) => {
    const selectedPrimary = record.responsible_persons.find((person) => person.user_id === record.active_version.responsible_person_id)
      || record.responsible_persons.find((person) => person.user_id)
    const selectedPrimaryId = selectedPrimary?.user_id || record.active_version.responsible_person_id
    const selectedPrimaryUser = people.find((person) => person.id === selectedPrimaryId)
    const extras = record.responsible_persons.filter((person) => person.id !== selectedPrimary?.id)
    setEditingRecord(record)
    setDraft({
      obligation_name: record.obligation_name,
      category: record.category,
      issuing_authority: record.issuing_authority,
      scope_type: record.scope_type,
      site_id: record.site_id,
      department: record.department,
      issue_date: record.active_version.issue_date,
      expiry_date: record.active_version.expiry_date || '',
      responsible_person_id: selectedPrimaryId,
      compliance_status: record.active_version.compliance_status,
    })
    setPrimaryEmail(selectedPrimary?.email || selectedPrimaryUser?.email || '')
    setAdditionalPeople(extras.map(contactFromRecord))
    setEscalationContact(record.escalation_contact?.name || record.escalation_contact?.email
      ? contactFromRecord({
          user_id: record.escalation_contact.user_id,
          name: record.escalation_contact.name || '',
          email: record.escalation_contact.email || '',
        })
      : null)
    setFile(null)
    setError('')
    setMessage('')
  }

  const selectPrimaryPerson = (userId: string) => {
    const person = people.find((candidate) => candidate.id === userId)
    setDraft((current) => ({ ...current, responsible_person_id: userId }))
    setPrimaryEmail(person?.email || '')
  }

  const updateAdditionalPerson = (key: string, changes: Partial<ContactDraft>) => {
    setAdditionalPeople((current) => current.map((person) => person.key === key ? { ...person, ...changes } : person))
  }

  const selectAdditionalPerson = (key: string, selection: string) => {
    if (selection === EXTERNAL_CONTACT) {
      updateAdditionalPerson(key, { selection, userId: null, name: '', email: '' })
      return
    }
    const person = people.find((candidate) => candidate.id === selection)
    updateAdditionalPerson(key, {
      selection,
      userId: selection || null,
      name: person?.full_name || '',
      email: person?.email || '',
    })
  }

  const selectEscalationContact = (selection: string) => {
    if (selection === EXTERNAL_CONTACT) {
      setEscalationContact(externalContact())
      return
    }
    const person = people.find((candidate) => candidate.id === selection)
    setEscalationContact(selection ? {
      key: crypto.randomUUID(),
      selection,
      userId: selection,
      name: person?.full_name || '',
      email: person?.email || '',
    } : null)
  }

  const currentResponsiblePeople = (): ComplianceContactInput[] => {
    const primary = people.find((person) => person.id === draft.responsible_person_id)
    if (!primary) return []
    return [
      { user_id: primary.id, name: primary.full_name, email: primaryEmail.trim().toLowerCase() },
      ...additionalPeople.map((person) => {
        const platformUser = person.userId ? people.find((candidate) => candidate.id === person.userId) : null
        return {
          user_id: person.userId,
          name: platformUser?.full_name || person.name,
          email: person.email.trim().toLowerCase(),
        }
      }),
    ]
  }

  const save = async (event: React.FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    setError('')
    setMessage('')
    const responsiblePeople = currentResponsiblePeople()
    if (!draft.obligation_name.trim() || !draft.issuing_authority.trim() || !draft.issue_date || !responsiblePeople.length) {
      setError('Complete the obligation name, issuing authority, issue date, and responsible person.')
      return
    }
    if (draft.scope_type === 'site' && !draft.site_id) {
      setError('Select a site for this obligation.')
      return
    }
    if (draft.scope_type === 'department' && !draft.department?.trim()) {
      setError('Enter a department for this obligation.')
      return
    }
    if (draft.expiry_date && draft.expiry_date < draft.issue_date) {
      setError('Expiry date cannot be earlier than the issue date.')
      return
    }
    try {
      if (file) validateLegalComplianceDocument(file)
      responsiblePeople.forEach((person) => {
        if (!person.name.trim() || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(person.email)) {
          throw new Error('Enter a valid name and email for every responsible person.')
        }
      })
      if (new Set(responsiblePeople.map((person) => person.email)).size !== responsiblePeople.length) {
        throw new Error('Responsible person emails must be unique for this compliance item.')
      }
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : 'Compliance details are invalid.')
      return
    }

    setSaving(true)
    let saved: LegalComplianceObligation | null = null
    let cleanupWarning = ''
    let replacementDocumentPath: string | null = null
    let replacementDocumentSaved = !file
    try {
      const replacementDocument = file && editingRecord
        ? await uploadLegalComplianceDocument(client, organizationId, editingRecord.id, editingRecord.active_version.id, file)
        : undefined
      replacementDocumentPath = replacementDocument?.path ?? null
      saved = await saveLegalComplianceObligation(client, organizationId, userId, draft, editingRecord?.id, replacementDocument)
      if (file) {
        const uploaded = replacementDocument
          ?? await uploadLegalComplianceDocument(client, organizationId, saved.id, saved.active_version.id, file)
        replacementDocumentPath = uploaded.path
        if (!editingRecord) {
          await setLegalComplianceDocument(client, organizationId, saved.active_version.id, uploaded, userId)
        }
        replacementDocumentSaved = true
        if (editingRecord?.active_version.document_path) {
          try {
            await removeLegalComplianceDocument(client, editingRecord.active_version.document_path)
          } catch {
            cleanupWarning = ' The previous document could not be removed.'
          }
        }
      }
      await saveComplianceResponsiblePersons(client, saved.id, responsiblePeople)
      if (canManage) {
        await saveComplianceEscalationContact(client, saved.id, escalationContact ? {
          user_id: escalationContact.userId,
          name: escalationContact.name.trim(),
          email: escalationContact.email.trim().toLowerCase(),
        } : null)
      }
      resetForm()
      setMessage(`${editingRecord ? 'Obligation updated' : 'Obligation created'} successfully.${cleanupWarning}`)
      await reload()
    } catch (caught) {
      if (replacementDocumentPath && !replacementDocumentSaved) {
        try {
          await removeLegalComplianceDocument(client, replacementDocumentPath)
        } catch {
          cleanupWarning += ' The uploaded replacement file could not be removed; contact your Super Admin.'
        }
      }
      if (saved && !editingRecord) {
        if (replacementDocumentPath) {
          try {
            await removeLegalComplianceDocument(client, replacementDocumentPath)
          } catch {
            cleanupWarning += ' The uploaded document could not be removed; contact your Super Admin.'
          }
        }
        try {
          await softDeleteLegalComplianceObligation(client, organizationId, saved.id)
        } catch {
          setError('The upload failed and the new obligation could not be cleaned up. Contact your Super Admin.')
          return
        }
      }
      setError(`${caught instanceof Error ? caught.message : 'Unable to save the obligation.'}${cleanupWarning}`)
    } finally {
      setSaving(false)
    }
  }

  const saveIntervals = async () => {
    setSavingIntervals(true)
    setError('')
    setMessage('')
    try {
      const saved = await saveComplianceReminderIntervals(client, organizationId, reminderIntervals)
      setReminderIntervals(saved)
      setMessage('Compliance reminder intervals saved.')
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : 'Unable to save reminder intervals.')
    } finally {
      setSavingIntervals(false)
    }
  }

  const renew = async () => {
    if (!renewTarget) return
    if (!renewalFile || !renewalExpiry || renewalExpiry <= localDateOffset(0)) {
      setError('Upload renewal evidence and choose an expiry date after today.')
      return
    }
    setRenewing(true)
    setError('')
    setMessage('')
    let renewalVersionId: string | null = null
    let renewalDocumentPath: string | null = null
    let activated = false
    let cleanupWarning = ''
    try {
      validateLegalComplianceDocument(renewalFile)
      const renewal = await beginLegalComplianceRenewal(client, organizationId, renewTarget.id, {
        ...draft,
        obligation_name: renewTarget.obligation_name,
        category: renewTarget.category,
        issuing_authority: renewTarget.issuing_authority,
        scope_type: renewTarget.scope_type,
        site_id: renewTarget.site_id,
        department: renewTarget.department,
        issue_date: localDateOffset(0),
        expiry_date: renewalExpiry,
        responsible_person_id: renewTarget.active_version.responsible_person_id,
        compliance_status: renewTarget.active_version.compliance_status,
      })
      renewalVersionId = renewal.id
      const uploaded = await uploadLegalComplianceDocument(client, organizationId, renewTarget.id, renewal.id, renewalFile)
      renewalDocumentPath = uploaded.path
      await setLegalComplianceDocument(client, organizationId, renewal.id, uploaded, userId)
      await activateLegalComplianceRenewal(client, organizationId, renewTarget.id, renewal.id)
      activated = true
      await recordLegalComplianceRenewal(
        client,
        organizationId,
        renewTarget.id,
        uploaded.path,
        renewTarget.active_version.expiry_date,
        renewalExpiry,
      )
      setRenewTarget(null)
      setRenewalFile(null)
      setRenewalExpiry('')
      setMessage(`${renewTarget.obligation_name} renewed successfully. The previous version remains in history.`)
      await reload()
    } catch (caught) {
      if (renewalVersionId && !activated) {
        if (renewalDocumentPath) {
          try {
            await removeLegalComplianceDocument(client, renewalDocumentPath)
          } catch {
            cleanupWarning += ' The uploaded evidence could not be removed; contact your Super Admin.'
          }
        }
        try {
          await abandonLegalComplianceRenewal(client, organizationId, renewTarget.id, renewalVersionId)
        } catch {
          cleanupWarning += ' The unfinished renewal could not be closed; contact your Super Admin.'
        }
      }
      const failure = caught instanceof Error ? caught.message : 'Unable to renew the obligation.'
      setError(`${failure}${activated ? ' The new version was activated; contact your Super Admin to verify renewal history.' : cleanupWarning}`)
    } finally {
      setRenewing(false)
    }
  }

  const deleteRecord = async (record: LegalComplianceObligation) => {
    if (!window.confirm(`Delete “${record.obligation_name}”?`)) return
    setError('')
    setMessage('')
    try {
      await softDeleteLegalComplianceObligation(client, organizationId, record.id)
      if (editingRecord?.id === record.id) resetForm()
      setMessage('Obligation deleted.')
      await reload()
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : 'Unable to delete the obligation.')
    }
  }

  const downloadActiveDocument = async (record: LegalComplianceObligation) => {
    if (!record.active_version.document_path) return
    const { data, error: downloadError } = await client.storage.from('legal-compliance-documents').download(record.active_version.document_path)
    if (downloadError || !data) {
      setError(downloadError?.message || 'Unable to download the supporting document.')
      return
    }
    const url = URL.createObjectURL(data)
    const anchor = document.createElement('a')
    anchor.href = url
    anchor.download = record.active_version.document_name || 'compliance-document'
    anchor.click()
    window.setTimeout(() => URL.revokeObjectURL(url), 0)
  }

  const renewalFiles: FileUploadItem[] = renewalFile
    ? [{ id: 'renewal-evidence', name: renewalFile.name, size: renewalFile.size, type: renewalFile.type }]
    : []
  const canEdit = canManage || canUpdate
  const departmentOptions = departments.map((department) => ({ value: department, label: department }))
  if (draft.department && !departments.includes(draft.department)) {
    departmentOptions.unshift({
      value: draft.department,
      label: `${draft.department} (saved value)`,
    })
  }

  if (loading) return <Card className="flex items-center gap-3 p-6"><Spinner size={18} fill="currentColor" className="text-brand" label="Loading Compliance Frameworks" /><span className="text-sm text-muted">Loading Compliance Frameworks…</span></Card>
  if (error && !canView && !canManage && !canUpdate) return <Alert tone="danger">{error}</Alert>
  if (!canView && !canManage && !canUpdate) return <Alert tone="warning">You don't have permission, contact your Super Admin</Alert>

  const frameworkContent = (
    <div className="grid gap-5">
      {canManage && (
        <Card className="grid gap-4 p-5 sm:p-6">
          <div>
            <h2 className="font-display text-lg font-semibold text-foreground">Reminder intervals</h2>
            <p className="mt-1 text-sm text-muted">Set workspace reminders in days before expiry. An email is always sent on the expiry day.</p>
          </div>
          <div className="grid gap-2 sm:grid-cols-5">
            {reminderIntervals.map((interval, index) => (
              <div key={`${index}-${interval}`} className="flex items-center gap-2">
                <label className="sr-only" htmlFor={`reminder-interval-${index}`}>Reminder interval {index + 1}</label>
                <input
                  id={`reminder-interval-${index}`}
                  type="number"
                  min={1}
                  max={365}
                  step={1}
                  value={Number.isNaN(interval) ? '' : interval}
                  onChange={(event) => setReminderIntervals((current) => current.map((value, itemIndex) => itemIndex === index ? Number(event.target.value) : value))}
                  className="h-10 min-w-0 flex-1 rounded-xl border border-line bg-surface px-3 text-sm text-foreground"
                  disabled={savingIntervals}
                />
                <Button type="button" size="sm" variant="ghost" onClick={() => setReminderIntervals((current) => current.filter((_, itemIndex) => itemIndex !== index))} disabled={savingIntervals || reminderIntervals.length === 1}>Remove</Button>
              </div>
            ))}
          </div>
          <div className="flex flex-wrap gap-2">
            <Button type="button" size="sm" variant="outline" onClick={() => setReminderIntervals((current) => [...current, 1])} disabled={savingIntervals}>Add interval</Button>
            <Button type="button" size="sm" loading={savingIntervals} onClick={() => void saveIntervals()}>Save intervals</Button>
          </div>
        </Card>
      )}

      <Card className="grid gap-4 p-5 sm:p-6">
        <div>
          <h2 className="font-display text-xl font-semibold text-foreground">Compliance Frameworks</h2>
          <p className="mt-1 text-sm leading-6 text-muted">Manage organization legal and compliance obligations, contacts, and supporting documents.</p>
        </div>
        {error && <Alert tone="danger">{error}</Alert>}
        {message && <Alert tone="success">{message}</Alert>}

        {(canManage || editingRecord) && (
          <form className="grid gap-4 border-t border-line pt-4" onSubmit={(event) => void save(event)}>
            <div className="flex flex-wrap items-center justify-between gap-3">
              <h3 className="text-sm font-semibold text-foreground">{editingRecord ? 'Edit obligation' : 'Add obligation'}</h3>
              {editingRecord && <Button type="button" size="sm" variant="ghost" onClick={resetForm}>Cancel</Button>}
            </div>
            <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
              <label className="grid gap-1.5 text-sm font-medium text-foreground">Obligation name
                <input required maxLength={200} value={draft.obligation_name} onChange={(event) => setDraft((current) => ({ ...current, obligation_name: event.target.value }))} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" disabled={saving} />
              </label>
              <label className="grid gap-1.5 text-sm font-medium text-foreground">Category
                <Select value={draft.category} onChange={(event) => setDraft((current) => ({ ...current, category: event.target.value as ComplianceCategory }))} disabled={saving}>
                  <option value="license">License</option><option value="permit">Permit</option><option value="approval">Approval</option><option value="certification">Certification</option><option value="other">Other</option>
                </Select>
              </label>
              <label className="grid gap-1.5 text-sm font-medium text-foreground">Issuing authority
                <input required maxLength={200} value={draft.issuing_authority} onChange={(event) => setDraft((current) => ({ ...current, issuing_authority: event.target.value }))} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" disabled={saving} />
              </label>
              <label className="grid gap-1.5 text-sm font-medium text-foreground">Organization / site / department
                <Select value={draft.scope_type} onChange={(event) => setDraft((current) => ({ ...current, scope_type: event.target.value as ComplianceScopeType, site_id: null, department: null }))} disabled={saving}>
                  <option value="organization">Organization</option><option value="site">Site</option><option value="department">Department</option>
                </Select>
              </label>
              {draft.scope_type === 'site' && <label className="grid gap-1.5 text-sm font-medium text-foreground">Site
                <Select value={draft.site_id || ''} onChange={(event) => setDraft((current) => ({ ...current, site_id: event.target.value || null }))} disabled={saving}>
                  <option value="">Select site</option>{sites.map((site) => <option key={site.id} value={site.id}>{site.name}</option>)}
                </Select>
              </label>}
              {draft.scope_type === 'department' && <div className="grid gap-1.5 text-sm font-medium text-foreground">
                <span>Department</span>
                <Combobox
                  id="compliance-department"
                  label="Department"
                  options={departmentOptions}
                  value={draft.department}
                  onChange={(department) => setDraft((current) => ({ ...current, department }))}
                  placeholder="Select department"
                  searchPlaceholder="Search departments…"
                  emptyMessage="No active departments found."
                  disabled={saving}
                />
              </div>}
              <label className="grid gap-1.5 text-sm font-medium text-foreground">Issue date
                <input required type="date" value={draft.issue_date} onChange={(event) => setDraft((current) => ({ ...current, issue_date: event.target.value }))} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" disabled={saving} />
              </label>
              <label className="grid gap-1.5 text-sm font-medium text-foreground">Expiry date (optional)
                <input type="date" value={draft.expiry_date} onChange={(event) => setDraft((current) => ({ ...current, expiry_date: event.target.value }))} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" disabled={saving} />
              </label>
              <label className="grid gap-1.5 text-sm font-medium text-foreground">Responsible person
                <Select value={draft.responsible_person_id} onChange={(event) => selectPrimaryPerson(event.target.value)} disabled={saving}>
                  <option value="">Select responsible person</option>{people.map((person) => <option key={person.id} value={person.id}>{person.full_name}</option>)}
                </Select>
              </label>
              {draft.responsible_person_id && <label className="grid gap-1.5 text-sm font-medium text-foreground">Responsible person email
                <input required type="email" value={primaryEmail} onChange={(event) => setPrimaryEmail(event.target.value)} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" disabled={saving} />
              </label>}
              <label className="grid gap-1.5 text-sm font-medium text-foreground">Compliance status
                <Select value={draft.compliance_status} onChange={(event) => setDraft((current) => ({ ...current, compliance_status: event.target.value as ComplianceStatus }))} disabled={saving}>
                  <option value="not_assessed">Not assessed</option><option value="compliant">Compliant</option><option value="non_compliant">Non-compliant</option><option value="under_review">Under review</option>
                </Select>
              </label>
            </div>

            <section className="grid gap-3 border-t border-line pt-4">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div>
                  <h3 className="text-sm font-semibold text-foreground">Additional responsible persons</h3>
                  <p className="text-xs text-muted">Add platform users or someone not on the platform.</p>
                </div>
                <Button type="button" size="sm" variant="outline" onClick={() => setAdditionalPeople((current) => [...current, emptyContact()])} disabled={saving}>Add person</Button>
              </div>
              {additionalPeople.map((person) => (
                <div key={person.key} className="grid gap-3 rounded-xl border border-line p-3 sm:grid-cols-2 lg:grid-cols-[1fr_1fr_auto]">
                  <label className="grid gap-1.5 text-sm font-medium text-foreground">Person
                    <Select value={person.selection} onChange={(event) => selectAdditionalPerson(person.key, event.target.value)} disabled={saving}>
                      <option value="">Select person</option>
                      {people.map((candidate) => <option key={candidate.id} value={candidate.id}>{candidate.full_name}</option>)}
                      <option value={EXTERNAL_CONTACT}>Add someone not on the platform</option>
                    </Select>
                  </label>
                  {person.selection === EXTERNAL_CONTACT && <label className="grid gap-1.5 text-sm font-medium text-foreground">Name
                    <input required maxLength={200} value={person.name} onChange={(event) => updateAdditionalPerson(person.key, { name: event.target.value })} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" disabled={saving} />
                  </label>}
                  {person.selection && <label className="grid gap-1.5 text-sm font-medium text-foreground">Email
                    <input required type="email" value={person.email} onChange={(event) => updateAdditionalPerson(person.key, { email: event.target.value })} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" disabled={saving} />
                  </label>}
                  <Button type="button" size="sm" variant="ghost" className="self-end" onClick={() => setAdditionalPeople((current) => current.filter((candidate) => candidate.key !== person.key))} disabled={saving}>Remove</Button>
                </div>
              ))}
            </section>

            {canManage && (
              <section className="grid gap-3 border-t border-line pt-4">
                <div>
                  <h3 className="text-sm font-semibold text-foreground">Escalation contact</h3>
                  <p className="text-xs text-muted">Optional contact for compliance escalations.</p>
                </div>
                <div className="grid gap-3 sm:grid-cols-2">
                  <label className="grid gap-1.5 text-sm font-medium text-foreground">Contact
                    <Select value={escalationContact?.selection || ''} onChange={(event) => selectEscalationContact(event.target.value)} disabled={saving}>
                      <option value="">No escalation contact</option>
                      {people.map((candidate) => <option key={candidate.id} value={candidate.id}>{candidate.full_name}</option>)}
                      <option value={EXTERNAL_CONTACT}>Add someone not on the platform</option>
                    </Select>
                  </label>
                  {escalationContact?.selection === EXTERNAL_CONTACT && <label className="grid gap-1.5 text-sm font-medium text-foreground">Name
                    <input required maxLength={200} value={escalationContact.name} onChange={(event) => setEscalationContact((current) => current ? { ...current, name: event.target.value } : current)} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" disabled={saving} />
                  </label>}
                  {escalationContact && <label className="grid gap-1.5 text-sm font-medium text-foreground">Email
                    <input required type="email" value={escalationContact.email} onChange={(event) => setEscalationContact((current) => current ? { ...current, email: event.target.value } : current)} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" disabled={saving} />
                  </label>}
                </div>
              </section>
            )}

            <label className="grid gap-1.5 text-sm font-medium text-foreground">Supporting document (optional)
              <input type="file" accept={DOCUMENT_UPLOAD_ACCEPT} onChange={(event) => setFile(event.target.files?.[0] ?? null)} className="block w-full text-sm text-muted file:mr-3 file:rounded-lg file:border file:border-line file:bg-surface file:px-3 file:py-2 file:text-sm file:font-medium file:text-foreground" disabled={saving} />
              <span className="text-xs text-muted">Images, documents, spreadsheets, presentations, or text files up to 20 MB.</span>
              {editingRecord?.active_version.document_name && <span className="text-xs text-muted">Current file: {editingRecord.active_version.document_name}</span>}
            </label>
            <div><Button type="submit" loading={saving}>{editingRecord ? 'Save changes' : 'Create obligation'}</Button></div>
          </form>
        )}
      </Card>

      <section className="grid gap-3">
        <h3 className="text-sm font-semibold text-foreground">Obligations</h3>
        {!records.length && <Card className="p-5 text-sm text-muted">No legal or compliance obligations have been added.</Card>}
        {records.map((record) => {
          const responsibleNames = record.responsible_persons.length
            ? record.responsible_persons.map((person) => person.name).join(', ')
            : people.find((person) => person.id === record.active_version.responsible_person_id)?.full_name || 'Organization member'
          return (
            <Card key={record.id} className="grid gap-3 p-4 sm:p-5">
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div className="grid gap-1">
                  <h4 className="text-base font-semibold text-foreground">{record.obligation_name}</h4>
                  <p className="text-sm text-muted">{record.category[0].toUpperCase() + record.category.slice(1)} · {record.issuing_authority}</p>
                </div>
                <div className="flex flex-wrap gap-2">
                  {canEdit && <Button size="sm" variant="outline" onClick={() => editRecord(record)}>Edit</Button>}
                  {canEdit && <Button size="sm" variant="outline" onClick={() => {
                    setRenewTarget(record)
                    setRenewalExpiry('')
                    setRenewalFile(null)
                    setError('')
                  }}>Renew</Button>}
                  {canManage && <Button size="sm" variant="ghost" onClick={() => void deleteRecord(record)}>Delete</Button>}
                </div>
              </div>
              <dl className="grid gap-2 text-sm sm:grid-cols-3">
                <div><dt className="text-xs text-muted">Scope</dt><dd className="text-foreground">{record.scope_type === 'site' ? sites.find((site) => site.id === record.site_id)?.name || 'Site' : record.scope_type === 'department' ? record.department : 'Organization'}</dd></div>
                <div><dt className="text-xs text-muted">Issue date</dt><dd className="text-foreground">{record.active_version.issue_date}</dd></div>
                <div><dt className="text-xs text-muted">Expiry date</dt><dd className="text-foreground">{record.active_version.expiry_date || 'No expiry'}</dd></div>
                <div><dt className="text-xs text-muted">Responsible persons</dt><dd className="text-foreground">{responsibleNames}</dd></div>
                <div><dt className="text-xs text-muted">Compliance status</dt><dd className="text-foreground">{record.active_version.compliance_status.replaceAll('_', ' ')}</dd></div>
                <div><dt className="text-xs text-muted">Supporting document</dt><dd className="text-foreground">{record.active_version.document_name || 'None'}</dd></div>
              </dl>
              {record.active_version.document_path && <Button size="sm" variant="outline" className="w-fit" onClick={() => void downloadActiveDocument(record)}>Download document</Button>}
            </Card>
          )
        })}
      </section>

      <Dialog
        open={Boolean(renewTarget)}
        onClose={() => {
          if (!renewing) {
            setRenewTarget(null)
            setRenewalFile(null)
            setRenewalExpiry('')
          }
        }}
        title={`Renew ${renewTarget?.obligation_name || 'compliance obligation'}`}
        description="Upload the renewal evidence and enter the new expiry date. The current version will remain in history."
        footer={
          <>
            <Button variant="outline" size="sm" onClick={() => setRenewTarget(null)} disabled={renewing}>Cancel</Button>
            <Button size="sm" loading={renewing} onClick={() => void renew()}>Save renewal</Button>
          </>
        }
      >
        <div className="grid gap-4">
          <label className="grid gap-1.5 text-sm font-medium text-foreground">New expiry date
            <input type="date" min={localDateOffset(1)} value={renewalExpiry} onChange={(event) => setRenewalExpiry(event.target.value)} className="h-10 rounded-xl border border-line bg-surface px-3 text-sm text-foreground" disabled={renewing} />
          </label>
          <FileUpload
            files={renewalFiles}
            onFilesSelected={(files) => setRenewalFile(files[0] || null)}
            onRemove={() => setRenewalFile(null)}
            accept={DOCUMENT_UPLOAD_ACCEPT}
            maxSizeMb={20}
            label="Upload renewal evidence"
            hint="Required · images, documents, spreadsheets, presentations, or text files up to 20 MB"
            disabled={renewing}
          />
        </div>
      </Dialog>
    </div>
  )

  if (!canManage) return frameworkContent

  return (
    <Tabs
      items={[
        { id: 'frameworks', label: 'Compliance Frameworks', content: frameworkContent },
        {
          id: 'email-log',
          label: 'Email Log',
          content: (
            <ComplianceEmailLog
              client={client}
              organizationId={organizationId}
              complianceOptions={records}
            />
          ),
        },
      ]}
    />
  )
}
