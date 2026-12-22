import { ArrowRight } from 'lucide-react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useQuery } from '@tanstack/react-query'
import type { ReactNode } from 'react'

import { cn } from '../../lib/utils'
import { OrganizationManagementSystemsSection } from './OrganizationManagementSystemsSection'
import { Icon, Skeleton } from '../../components/ui'
import type { IconName } from '../../lib/icons'

export type DashboardStripStat = {
  key: string
  label: string
  value: string
  hint: string
  href: string
  tone?: 'danger' | 'caution' | 'brand'
}

const TONE_CLASS: Record<NonNullable<DashboardStripStat['tone']>, string> = {
  danger: 'text-danger',
  caution: 'text-caution',
  brand: 'text-brand-dark',
}

function DashboardShortcutCard({ href, ariaLabel, icon, title, children, indicator = false }: {
  href: string
  ariaLabel: string
  icon: IconName
  title: string
  children: ReactNode
  indicator?: boolean
}) {
  return (
    <a
      href={href}
      aria-label={ariaLabel}
      className="group relative grid min-h-11 w-full grid-cols-[auto_minmax(0,1fr)_auto] items-center gap-3 rounded-card border border-line bg-surface p-4 transition-colors hover:border-brand/40 hover:bg-surface-soft focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand/40"
    >
      <span className="grid h-10 w-10 place-items-center rounded-xl bg-brand/10 text-brand">
        <Icon name={icon} size={20} />
      </span>
      <span className="min-w-0">
        <span className="block text-sm font-semibold text-foreground">{title}</span>
        {children}
      </span>
      {indicator && (
        <span className="absolute -right-1.5 -top-1.5 h-3 w-3 rounded-full border-2 border-surface bg-brand" aria-hidden="true" />
      )}
      <ArrowRight size={17} className="text-brand transition-transform group-hover:translate-x-1" aria-hidden="true" />
    </a>
  )
}

/** Shift-board readout: date, full-width greeting, organization context, and the four attention numbers. */
export function DashboardCommandStrip({ userName, organizationName, role, stats, client, organizationId, canViewMyWorkspace }: {
  userName: string
  organizationName: string
  role: string
  stats: DashboardStripStat[]
  client: SupabaseClient
  organizationId: string
  canViewMyWorkspace: boolean
}) {
  const now = new Date()
  const greeting = now.getHours() < 12 ? 'Good morning' : now.getHours() < 18 ? 'Good afternoon' : 'Good evening'
  const dateLabel = now.toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'long' })
  const timeLabel = now.toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' })
  const lessonCounts = useQuery({
    queryKey: ['lesson-counts', organizationId],
    queryFn: async () => {
      const { data, error } = await client.rpc('get_lesson_counts')
      if (error || !data) throw error || new Error('Lesson counts unavailable')
      return data as { newPublished: number; pendingApproval: number }
    },
    enabled: Boolean(organizationId),
    staleTime: 45_000,
    refetchOnWindowFocus: true,
    retry: false,
  })

  
    return (
    <div className="grid gap-5 py-6">
          <div className="grid min-w-0 gap-4 lg:grid-cols-[minmax(0,1fr)_auto] lg:items-start">
        <div className="min-w-0">
          <div className="flex items-center gap-2">
            <span className="h-px w-6 bg-brand" aria-hidden="true" />
            <span className="text-[10px] font-semibold uppercase tracking-[0.16em] text-muted">{dateLabel}</span>
          </div>

          <h2 className="mt-3 font-display text-2xl font-semibold tracking-tight text-foreground sm:text-3xl">
            <span className="block">{greeting},</span>
            <span className="block">{userName}</span>
          </h2>

          <p className="mt-2 flex flex-wrap items-center gap-x-2 gap-y-1 text-sm text-muted">
            <span>{organizationName}</span>
            <span aria-hidden="true">·</span>
            <span>{role}</span>
          </p>
        </div>

        <div className="flex w-full flex-col gap-3 lg:w-auto">
          <div className="flex items-center gap-2 self-end font-mono text-[10px] uppercase tracking-[0.14em] text-muted">
            <span className="h-1.5 w-1.5 rounded-full bg-brand motion-safe:animate-pulse" aria-hidden="true" />
            As of {timeLabel}
          </div>

          <div className="flex flex-col gap-3 sm:flex-row lg:[&>a]:w-[280px]">
            {canViewMyWorkspace && (
              <DashboardShortcutCard
                href="#my-workspace"
                ariaLabel="Open My Workspace"
                icon="assignedActions"
                title="My Workspace"
              >
                <span className="block truncate text-xs text-muted">Reports, actions and more</span>
              </DashboardShortcutCard>
            )}

            <DashboardShortcutCard
              href="#lessons-learned"
              ariaLabel="Open Lessons Learned"
              icon="knowledge"
              title="Lessons Learned"
              indicator={Boolean(lessonCounts.data?.newPublished)}
            >
              {lessonCounts.isPending ? (
                <Skeleton className="mt-1 h-4 w-24" />
              ) : (
                <>
                  <span className="block truncate text-xs text-muted">
                    {lessonCounts.data?.newPublished
                      ? `${lessonCounts.data.newPublished} new lesson${lessonCounts.data.newPublished === 1 ? '' : 's'}`
                      : 'No new lessons'}
                  </span>
                  {Boolean(lessonCounts.data?.pendingApproval) && (
                    <span className="mt-0.5 block text-xs font-medium text-caution">
                      {lessonCounts.data?.pendingApproval} pending approval
                    </span>
                  )}
                </>
              )}
            </DashboardShortcutCard>
          </div>
        </div>
      </div>

      <OrganizationManagementSystemsSection client={client} organizationId={organizationId} />

      <div className="grid grid-cols-2 gap-x-5 gap-y-4 sm:grid-cols-4">
        {stats.map((stat) => (
          <a
            key={stat.key}
            href={stat.href}
            className="group grid gap-1 rounded-lg border border-transparent p-2 transition-colors hover:border-brand/50 hover:bg-surface-soft focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand/40 sm:border-l sm:border-line sm:pl-4 sm:first:border-l-0 sm:first:pl-0"
          >
            <span className="flex items-center justify-between gap-2 text-[10px] font-semibold uppercase tracking-[0.14em] text-muted">
              {stat.label}
              <ArrowRight size={14} className="shrink-0 text-brand transition-transform group-hover:translate-x-1" aria-hidden="true" />
            </span>
            <span className={cn('font-display text-3xl font-semibold tabular-nums tracking-tight', stat.tone ? TONE_CLASS[stat.tone] : 'text-foreground')}>
              {stat.value}
            </span>
            <span className="text-[11px] leading-tight text-muted">{stat.hint}</span>
          </a>
        ))}
      </div>
    </div>
  )
}