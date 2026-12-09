export const executiveAnalyticsAccessMessage = 'You do not have permission to view Executive Analytics. Please ask your Super Admin to grant you access.'

export const incidentReportingReasons = {
  heading: 'Reasons why workers may not report incidents',
  items: [
    {
      title: 'When there is no policy for incident reporting',
      description: "Workers don't know what to report, how, or to whom. ISO 45001 requires top management to establish an OH&S policy and make it available to workers (Clauses 5.2, 7.4). Without a clear policy, reporting depends on guesswork.",
    },
    {
      title: 'When the reporting process is ambiguous',
      description: 'If roles and steps are unclear, people hesitate or assume someone else will report. ISO 45001 requires clear roles, responsibilities and authorities, and communication that workers understand (Clauses 5.3, 7.4).',
    },
    {
      title: 'When the reporting process involves too much paperwork',
      description: 'Long forms and manual steps discourage reporting, especially for near misses. ISO 45001 requires processes that are practical for workers to use (Clauses 5.4, 8.1). A short, online report removes this barrier.',
    },
    {
      title: 'When previously reported incidents were not investigated',
      description: 'If nothing happens after a report, workers stop reporting. ISO 45001 requires organizations to investigate incidents, determine root causes, take corrective action and keep records (Clause 10.2). Workers should see that their reports lead to action.',
    },
    {
      title: 'When there is a blame culture around reporting',
      description: 'Fear of punishment is one of the biggest reasons incidents go unreported. ISO 45001 requires leaders to promote a culture that supports the system and to protect workers from reprisals when they report incidents, hazards, risks and opportunities (Clause 5.1).',
    },
  ],
  closingNote: 'Reporting is about fixing problems and keeping everyone safe, not about blame.',
}