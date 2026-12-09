import { useEffect, useState } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { normalizeDepartmentSettings, type DepartmentOption, normalizeSiteSettings } from '../settings/companySettingsTypes'
import { touchLessonsVisit } from './lessonsService'

export function useLessonFilters(client: SupabaseClient, organizationId: string) {
  const [sites, setSites] = useState<Array<{ id: string; name: string }>>([])
  const [departments, setDepartments] = useState<DepartmentOption[]>([])
  const [categories, setCategories] = useState<string[]>([])
  const [severities, setSeverities] = useState<string[]>([])
  const [error, setError] = useState('')

  useEffect(() => {
    if (!organizationId) return
    let active = true
    void Promise.all([
      client.from('company_settings')
        .select('departments, operational_sites, incident_categories, severity_levels')
        .eq('organization_id', organizationId)
        .maybeSingle(),
      client.from('sites').select('id, name').eq('organization_id', organizationId).order('name'),
    ]).then(([settingsResult, sitesResult]) => {
      if (!active) return
      if (settingsResult.error || sitesResult.error) {
        setError('Unable to load Lessons Learned filters.')
        return
      }
      const configuredSites = normalizeSiteSettings(settingsResult.data?.operational_sites)
        .filter((site) => site.active && !site.deleted)
        .map((site) => site.name.toLowerCase())
      setSites((sitesResult.data || []).filter((site) => configuredSites.includes(site.name.toLowerCase())))
      setDepartments(normalizeDepartmentSettings(settingsResult.data?.departments)
        .filter((department) => department.active && !department.deleted))
      const names = (value: unknown) => {
        const entries = Array.isArray(value) ? value : []
        return entries.flatMap((entry) => {
          if (!entry || typeof entry !== 'object') return []
          const item = entry as Record<string, unknown>
          return typeof item.name === 'string' && item.active !== false && item.deleted !== true
            ? [item.name]
            : []
        })
      }
      setCategories(names(settingsResult.data?.incident_categories))
      setSeverities(names(settingsResult.data?.severity_levels))
    })
    return () => { active = false }
  }, [client, organizationId])

  return { sites, departments, categories, severities, error }
}

export function useTouchLessonsVisit(client: SupabaseClient, organizationId: string) {
  useEffect(() => {
    if (!organizationId) return
    void touchLessonsVisit(client).catch((error: unknown) => {
      console.warn('Unable to update Lessons Learned visit state.', error)
    })
  }, [client, organizationId])
}
