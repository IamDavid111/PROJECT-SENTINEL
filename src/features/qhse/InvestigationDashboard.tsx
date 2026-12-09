import { useState } from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { z } from 'zod'

import {
  Alert,
  Avatar,
  Badge,
  Button,
  Card,
  Dialog,
  PageHeader,
  Pagination,
  SearchField,
  SeverityBadge,
  Skeleton,
  StatusBadge,
  Tabs,
} from '../../components/ui'
import { formatDate, formatDateTime } from '../incidents/incidentFormatting'
import { InvestigationDialog } from './InvestigationDialog'

const teamIncidentSchema = z.object({
  id: z.uuid(),
  investigationId: z.uuid(),
  referenceNumber: z.string(),
  title: z.string(),
  incidentStatus: z.string(),
  investigationStatus: z.enum(['not_started', 'assigned', 'in_progress', 'pending_review', 'completed']),
  category: z.string().nullable(),
  severity: z.string().nullable(),
  potentialSeverity: z.string().nullable(),
  siteName: z.string().nullable(),
  department: z.string().nullable(),
  facilityName: z.string().nullable(),
  location: z.string().nullable(),
  occurredAt: z.string().nullable(),
  createdAt: z.string(),
  dueAt: z.string().nullable(),
  isOverdue: z.boolean(),
  claimedBy: z.uuid().nullable(),
  claimedByName: z.string().nullable(),
  claimedAt: z.string().nullable(),
  claimedByCurrentUser: z.boolean().nullable().transform((value) => value === true),
})
const teamMemberSchema = z.object({
  userId: z.uuid(),
  fullName: z.string(),
  accountStatus: z.string(),
})
const dashboardSchema = z.object({
  severityLevel: z.string(),
  view: z.enum(['new', 'in_progress', 'completed']),
  page: z.number().int().positive(),
  pageSize: z.number().int().positive(),
  total: z.number().int().nonnegative(),
  viewCounts: z.object({
    new: z.number().int().nonnegative(),
    inProgress: z.number().int().nonnegative(),
    completed: z.number().int().nonnegative(),
  }),
  incidents: z.array(teamIncidentSchema),
  members: z.array(teamMemberSchema),
})
const candidateSchema = z.object({
  user_id: z.uuid(),
  full_name: z.string(),
  account_status: z.string(),
  already_assigned: z.boolean(),
})

type TeamIncident = z.infer<typeof teamIncidentSchema>
type TeamCandidate = z.infer<typeof candidateSchema>

function TeamDashboard({ client, severityLevel, canCreateAction }: { client: SupabaseClient; severityLevel: string; canCreateAction: boolean }) {
  const queryClient = useQueryClient()
  const [view, setView] = useState<'new' | 'in_progress' | 'completed'>('new')
  const [page, setPage] = useState(1)
  const [pickerOpen, setPickerOpen] = useState(false)
  const [search, setSearch] = useState('')
  const [selectedIncident, setSelectedIncident] = useState<TeamIncident | null>(null)
  const [investigationId, setInvestigationId] = useState<string | null>(null)
  const dashboard = useQuery({
    queryKey: ['investigation-team-dashboard', severityLevel, view, page],
    queryFn: async ({ signal }) => {
      const controller = new AbortController()
      const cancel = () => controller.abort()
      signal.addEventListener('abort', cancel, { once: true })
      let timedOut = false
      const timeout = window.setTimeout(() => {
        timedOut = true
        controller.abort()
      }, 15_000)
      try {
        const { data, error } = await client.rpc('get_investigation_team_dashboard', {
          p_severity_level: severityLevel,
          p_page: page,
          p_view: view,
        }).abortSignal(controller.signal)
        if (error) throw error
        const parsed = dashboardSchema.safeParse(data)
        if (!parsed.success) {
          console.error('Investigation team dashboard response validation failed.', {
            severityLevel,
            view,
            page,
            issues: parsed.error.issues,
            data,
          })
          throw new Error(`Unable to read the investigation team dashboard: ${JSON.stringify(parsed.error.issues)}`)
        }
        return parsed.data
      } catch (error) {
        const databaseError = error && typeof error === 'object'
          ? {
              message: 'message' in error ? error.message : undefined,
              code: 'code' in error ? error.code : undefined,
              details: 'details' in error ? error.details : undefined,
              hint: 'hint' in error ? error.hint : undefined,
            }
          : { message: String(error) }
        console.error('Investigation team dashboard query failed.', {
          severityLevel,
          view,
          page,
          timedOut,
          error: databaseError,
        })
        if (timedOut) throw new Error('The investigation team dashboard request timed out.')
        if (error instanceof Error) throw error
        if (error && typeof error === 'object' && 'message' in error && typeof error.message === 'string') {
          throw new Error(error.message)
        }
        throw new Error('Unable to load the investigation team dashboard.')
      } finally {
        window.clearTimeout(timeout)
        signal.removeEventListener('abort', cancel)
      }
    },
  })
  const candidates = useQuery({
    queryKey: ['investigation-team-dashboard-candidates', severityLevel, search],
    enabled: pickerOpen && Boolean(search.trim()),
    queryFn: async () => {
      const { data, error } = await client.rpc('list_investigation_team_candidates', {
        p_severity_level: severityLevel,
        p_search: search.trim(),
      })
      if (error) throw new Error(error.message)
      return z.array(candidateSchema).parse(data)
    },
  })
  const addMember = useMutation({
    mutationFn: async (userId: string) => {
      const { error } = await client.rpc('add_investigation_team_member', {
        p_severity_level: severityLevel,
        p_user_id: userId,
      })
      if (error) throw new Error(error.message)
    },
    onSuccess: async () => {
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['investigation-team-dashboard', severityLevel] }),
        queryClient.invalidateQueries({ queryKey: ['investigation-team-dashboard-candidates', severityLevel] }),
      ])
    },
  })
  const claimIncident = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await client.rpc('claim_investigation_team_incident', {
        p_investigation_id: id,
      })
      if (error) throw new Error(error.message)
    },
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ['investigation-team-dashboard', severityLevel] }),
  })
  const chooseView = (nextView: string) => {
    setView(nextView as typeof view)
    setPage(1)
  }
  const closeInvestigation = () => {
    setInvestigationId(null)
    void queryClient.invalidateQueries({ queryKey: ['investigation-team-dashboard', severityLevel] })
  }

  if (dashboard.isPending) return <Skeleton className="h-72" />
  if (dashboard.isError) {
    return <Alert tone="danger">Unable to load this investigation team dashboard: {dashboard.error.message}</Alert>
  }

  return (
    <div className="grid gap-5">
      <PageHeader
        eyebrow="My workspace"
        title={`${severityLevel} Severity Investigation Team`}
        description={`${dashboard.data.total} incident${dashboard.data.total === 1 ? '' : 's'} assigned to this severity team.`}
      />

      <Card className="grid gap-3 p-4 shadow-none" aria-labelledby={`${severityLevel}-team-members`}>
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <h2 id={`${severityLevel}-team-members`} className="text-sm font-semibold text-foreground">Team members</h2>
            <p className="text-xs text-muted">Members assigned to this investigation team.</p>
          </div>
          <Button size="sm" variant="outline" onClick={() => setPickerOpen(true)}>Add person</Button>
        </div>
        {dashboard.data.members.length ? (
          <ul className="flex flex-wrap gap-2">
            {dashboard.data.members.map((member) => (
              <li key={member.userId} className="flex items-center gap-2 rounded-lg border border-line px-3 py-2">
                <Avatar name={member.fullName} size="sm" />
                <span className="text-sm font-medium text-foreground">{member.fullName}</span>
                {member.accountStatus !== 'active' && <Badge tone="neutral">{member.accountStatus}</Badge>}
              </li>
            ))}
          </ul>
        ) : (
          <p className="text-sm text-muted">No team members are assigned.</p>
        )}
      </Card>

      {claimIncident.isError && <Alert tone="danger">{claimIncident.error.message}</Alert>}
      <Tabs
        value={view}
        onChange={chooseView}
        items={[
          { id: 'new', label: <>New <Badge tone="neutral">{dashboard.data.viewCounts.new}</Badge></> },
          { id: 'in_progress', label: <>In progress <Badge tone="neutral">{dashboard.data.viewCounts.inProgress}</Badge></> },
          { id: 'completed', label: <>Completed <Badge tone="neutral">{dashboard.data.viewCounts.completed}</Badge></> },
        ].map((item) => ({
          ...item,
          content: item.id === view ? (
            <>
              {dashboard.data.incidents.length ? (
                <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
                  {dashboard.data.incidents.map((incident) => {
                    const location = [incident.siteName, incident.department].filter(Boolean).join(' · ') || 'Site / department not set'
                    const facility = [incident.facilityName, incident.location].filter(Boolean).join(' · ') || 'Facility not set'
                    return (
                      <Card
                        key={incident.id}
                        role="button"
                        tabIndex={0}
                        className="grid cursor-pointer gap-3 p-4 shadow-none transition-colors hover:border-brand/50"
                        onClick={() => setSelectedIncident(incident)}
                        onKeyDown={(event) => {
                          if (event.target !== event.currentTarget) return
                          if (event.key === 'Enter' || event.key === ' ') {
                            event.preventDefault()
                            setSelectedIncident(incident)
                          }
                        }}
                      >
                        <div className="flex items-start justify-between gap-2">
                          <div className="grid gap-1">
                            <span className="text-[10px] font-semibold uppercase tracking-wide text-muted">{incident.category || 'Uncategorized'}</span>
                            <h3 className="font-medium text-foreground">{incident.title}</h3>
                            <span className="font-mono text-xs text-muted">{incident.referenceNumber}</span>
                          </div>
                          <SeverityBadge severity={(incident.severity || incident.potentialSeverity || severityLevel).toLowerCase()} />
                        </div>
                        <div className="grid gap-1 text-sm">
                          <span className="text-foreground">{location}</span>
                          <span className="text-xs text-muted">{facility}</span>
                        </div>
                        <div className="grid grid-cols-2 gap-3 border-y border-line py-3 text-xs">
                          <div className="grid gap-0.5">
                            <span className="text-muted">Date</span>
                            <span className="text-foreground">{formatDate(incident.occurredAt)}</span>
                          </div>
                          <div className="grid gap-0.5">
                            <span className="text-muted">Due date</span>
                            <span className={incident.isOverdue ? 'font-medium text-danger' : 'text-foreground'}>
                              {incident.dueAt ? formatDateTime(incident.dueAt) : 'Not set'}
                            </span>
                          </div>
                        </div>
                        <div className="flex flex-wrap items-center justify-between gap-2">
                          <div className="flex flex-wrap items-center gap-2">
                            <StatusBadge status={incident.investigationStatus} />
                            {incident.isOverdue && <Badge tone="danger">Overdue</Badge>}
                          </div>
                          {incident.claimedBy ? (
                            <span className="text-xs text-muted">
                              Claimed by {incident.claimedByCurrentUser ? 'you' : incident.claimedByName || 'team member'}
                            </span>
                          ) : incident.investigationStatus !== 'completed' ? (
                            <Button
                              size="sm"
                              loading={claimIncident.isPending && claimIncident.variables === incident.investigationId}
                              disabled={claimIncident.isPending}
                              onClick={(event) => {
                                event.stopPropagation()
                                claimIncident.mutate(incident.investigationId)
                              }}
                            >
                              Take this
                            </Button>
                          ) : null}
                        </div>
                      </Card>
                    )
                  })}
                </div>
              ) : (
                <Card className="p-8 text-center text-sm text-muted shadow-none">No incidents in this view.</Card>
              )}
              <div className="mt-3">
                <Pagination
                  page={page}
                  totalPages={Math.max(1, Math.ceil(dashboard.data.total / dashboard.data.pageSize))}
                  total={dashboard.data.total}
                  itemLabel="incidents"
                  onPageChange={setPage}
                />
              </div>
            </>
          ) : null,
        }))}
      />

      <Dialog
        open={Boolean(selectedIncident)}
        onClose={() => setSelectedIncident(null)}
        title={selectedIncident?.title || 'Incident details'}
        description={selectedIncident?.referenceNumber}
        className="max-w-2xl"
      >
        {selectedIncident && (
          <div className="grid gap-4">
            <dl className="grid gap-3 sm:grid-cols-2">
              <div><dt className="text-xs text-muted">Category</dt><dd className="text-sm text-foreground">{selectedIncident.category || 'Not set'}</dd></div>
              <div><dt className="text-xs text-muted">Severity</dt><dd className="mt-1"><SeverityBadge severity={(selectedIncident.severity || selectedIncident.potentialSeverity || severityLevel).toLowerCase()} /></dd></div>
              <div><dt className="text-xs text-muted">Site / department</dt><dd className="text-sm text-foreground">{[selectedIncident.siteName, selectedIncident.department].filter(Boolean).join(' · ') || 'Not set'}</dd></div>
              <div><dt className="text-xs text-muted">Facility / area</dt><dd className="text-sm text-foreground">{[selectedIncident.facilityName, selectedIncident.location].filter(Boolean).join(' · ') || 'Not set'}</dd></div>
              <div><dt className="text-xs text-muted">Date</dt><dd className="text-sm text-foreground">{formatDate(selectedIncident.occurredAt)}</dd></div>
              <div><dt className="text-xs text-muted">Due date</dt><dd className="text-sm text-foreground">{selectedIncident.dueAt ? formatDateTime(selectedIncident.dueAt) : 'Not set'}</dd></div>
              <div><dt className="text-xs text-muted">Status</dt><dd className="mt-1"><StatusBadge status={selectedIncident.investigationStatus} /></dd></div>
              <div><dt className="text-xs text-muted">Owner</dt><dd className="text-sm text-foreground">{selectedIncident.claimedBy ? (selectedIncident.claimedByCurrentUser ? 'You' : selectedIncident.claimedByName) : 'Unclaimed'}</dd></div>
            </dl>
            {selectedIncident.isOverdue && <Alert tone="warning">This investigation is overdue.</Alert>}
            <div className="flex justify-end">
              <Button onClick={() => {
                setInvestigationId(selectedIncident.investigationId)
                setSelectedIncident(null)
              }}>
                Investigate
              </Button>
            </div>
          </div>
        )}
      </Dialog>

      {investigationId && (
        <InvestigationDialog
          client={client}
          investigationId={investigationId}
          onClose={closeInvestigation}
          canCreateAction={canCreateAction}
        />
      )}

      <Dialog
        open={pickerOpen}
        onClose={() => { setPickerOpen(false); setSearch('') }}
        title={`Add person to ${severityLevel} team`}
        description="Search active people in your organization."
        className="max-w-2xl"
      >
        <div className="grid gap-3">
          <SearchField value={search} onChange={setSearch} placeholder="Search organization users by name" label="Search users" />
          {addMember.isError && <Alert tone="danger">{addMember.error.message}</Alert>}
          {!search.trim() ? (
            <p className="text-sm text-muted">Type a name to find users in your organization.</p>
          ) : candidates.isPending ? (
            <Skeleton className="h-20" />
          ) : candidates.isError ? (
            <Alert tone="danger">{candidates.error.message}</Alert>
          ) : candidates.data.length ? (
            <div className="grid max-h-72 gap-2 overflow-y-auto">
              {candidates.data.map((candidate: TeamCandidate) => (
                <div key={candidate.user_id} className="flex items-center justify-between gap-3 rounded-lg border border-line px-4 py-2">
                  <div className="flex min-w-0 items-center gap-3">
                    <Avatar name={candidate.full_name} size="sm" />
                    <div className="min-w-0">
                      <p className="truncate text-sm font-medium text-foreground">{candidate.full_name}</p>
                      <p className="text-xs text-muted">{candidate.account_status}</p>
                    </div>
                  </div>
                  <Button
                    size="sm"
                    variant={candidate.already_assigned ? 'outline' : 'default'}
                    disabled={candidate.already_assigned || candidate.account_status !== 'active' || addMember.isPending}
                    onClick={() => addMember.mutate(candidate.user_id)}
                  >
                    {candidate.already_assigned ? 'Added' : 'Add'}
                  </Button>
                </div>
              ))}
            </div>
          ) : (
            <p className="text-sm text-muted">No matching users found.</p>
          )}
        </div>
      </Dialog>
    </div>
  )
}

export function InvestigationDashboard({ client, teams, canCreateAction }: { client: SupabaseClient; teams: string[]; canCreateAction: boolean }) {
  const [activeTeam, setActiveTeam] = useState(() => teams[0] || '')
  const visibleTeam = teams.includes(activeTeam) ? activeTeam : teams[0] || ''
  return (
    <Tabs
      value={visibleTeam}
      onChange={setActiveTeam}
      items={teams.map((severityLevel) => ({
        id: severityLevel,
        label: `${severityLevel} Severity Investigation Team`,
        content: severityLevel === visibleTeam ? <TeamDashboard client={client} severityLevel={severityLevel} canCreateAction={canCreateAction} /> : null,
      }))}
    />
  )
}
