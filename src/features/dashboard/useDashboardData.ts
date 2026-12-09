import { useQuery, type QueryClient } from '@tanstack/react-query'
import type { SupabaseClient } from '@supabase/supabase-js'

import { getDashboardSnapshot } from './dashboardService'
import type { DashboardFilters } from './types'

export const dashboardQueryKeys = {
  all: ['dashboard'] as const,
  // Each organization/user/filter combination is cached separately so snapshots cannot cross users or filters.
  snapshot: (organizationId: string, currentUserId: string, filters: DashboardFilters) => ['dashboard', organizationId, currentUserId, filters] as const,
}

export function useDashboardData(client: SupabaseClient, organizationId: string, filters: DashboardFilters, currentUserId: string) {
  return useQuery({
    queryKey: dashboardQueryKeys.snapshot(organizationId, currentUserId, filters),
    queryFn: async () => {
      try {
        return await getDashboardSnapshot(client, organizationId, filters, currentUserId)
      } catch (error) {
        console.error('Dashboard snapshot failed.', error)
        throw error
      }
    },
    enabled: Boolean(organizationId && currentUserId),
    staleTime: 30_000,
    refetchOnWindowFocus: true,
  })
}

// The organization prefix invalidates every dashboard snapshot for that tenant, regardless of its active filters.
export function invalidateDashboardData(queryClient: QueryClient, organizationId: string) {
  return queryClient.invalidateQueries({ queryKey: ['dashboard', organizationId] })
}
