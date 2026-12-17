const EMAILJS_ENDPOINT = 'https://api.emailjs.com/api/v1.0/email/send'

export type InviteEmailDetails = {
  inviteeEmail: string
  organizationName: string
  department: string | null
  role: string
  inviteUrl: string
  expiresInHours: number
}

export type ActionAssignmentEmailDetails = {
  assigneeEmail: string
  assigneeName: string
  organizationName: string
  actionType: string
  description: string
  siteName: string
  dueAt: string
  incidentReference: string | null
}

export type LegalComplianceExpiryEmailDetails = {
  recipientEmail: string
  recipientName: string
  organizationName: string
  obligationName: string
  issuingAuthority: string
  expiryDate: string
  daysBefore: 14 | 30
}

export type ComplianceReminderEmailDetails = {
  recipientEmail: string
  recipientName: string
  organizationName: string
  obligationName: string
  expiryDate: string
  daysLeft: number
  type: 'reminder' | 'escalation'
  responsibleNames: string | null
  itemUrl: string
}

export type InvestigationNotificationEmailDetails = {
  recipientEmail: string
  recipientName: string
  organizationName: string
  eventType: 'team_member_added' | 'incident_team_assigned' | 'incident_reporter_assigned' | 'incident_reporter_closed'
  severity: string | null
  incidentReference: string | null
  dueAt: string | null
}

export type LessonNotificationEmailDetails = {
  recipientEmail: string
  recipientName: string
  organizationName: string
  lessonTitle: string
  subject?: string
  notificationMessage?: string
}

function escapeHtml(value: string) {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;')
}

function renderInviteEmail(details: InviteEmailDetails) {
  const organizationName = escapeHtml(details.organizationName)
  const department = details.department ? escapeHtml(details.department) : null
  const role = escapeHtml(details.role)
  const inviteUrl = escapeHtml(details.inviteUrl)

  const detailRows = [
    `<tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Organization</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${organizationName}</td></tr>`,
    department
      ? `<tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Department</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${department}</td></tr>`
      : '',
    `<tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Role</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${role}</td></tr>`,
  ]
    .filter(Boolean)
    .join('')

  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0;background:#eef2f6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;">
      <tr>
        <td align="center">
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;box-shadow:0 1px 3px rgba(16,32,48,0.08);">
            <tr>
              <td style="background:#16212e;padding:24px 32px;">
                <div style="color:#ffffff;font-size:18px;font-weight:700;letter-spacing:0.02em;">SentinelQHSE</div>
                <div style="color:#8fa3b8;font-size:11px;letter-spacing:0.14em;text-transform:uppercase;margin-top:4px;">Safety Intelligence</div>
              </td>
            </tr>
            <tr>
              <td style="padding:32px;">
                <h1 style="margin:0 0 12px;font-size:20px;line-height:1.3;color:#16212e;">You have been invited</h1>
                <p style="margin:0 0 20px;font-size:15px;line-height:1.6;color:#3d4d5e;">An administrator at ${organizationName} has invited you to join their SentinelQHSE workspace. Set up your account to get started.</p>
                <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f6f8fa;border-radius:10px;padding:4px 16px;margin-bottom:24px;">
                  ${detailRows}
                </table>
                <a href="${inviteUrl}" style="display:inline-block;background:#1f7a4d;color:#ffffff;text-decoration:none;font-size:15px;font-weight:600;padding:13px 28px;border-radius:8px;">Set up your account</a>
                <p style="margin:20px 0 0;font-size:13px;color:#5b6b7c;">This link expires in ${details.expiresInHours} hours. If it expires, ask an administrator to send a new invitation.</p>
                <p style="margin:12px 0 0;font-size:12px;color:#8fa3b8;line-height:1.5;word-break:break-all;">If the button does not work, copy this link into your browser:<br />${inviteUrl}</p>
              </td>
            </tr>
            <tr>
              <td style="background:#f6f8fa;padding:18px 32px;border-top:1px solid #e3e9ef;">
                <p style="margin:0;font-size:12px;color:#8fa3b8;">You are receiving this because an administrator invited this address to a SentinelQHSE workspace. If you were not expecting it, you can ignore this email.</p>
              </td>
            </tr>
          </table>
        </td>
      </tr>
    </table>`
}

function renderActionAssignmentEmail(details: ActionAssignmentEmailDetails) {
  const assigneeName = escapeHtml(details.assigneeName)
  const organizationName = escapeHtml(details.organizationName)
  const actionType = escapeHtml(details.actionType)
  const description = escapeHtml(details.description)
  const siteName = escapeHtml(details.siteName)
  const dueAt = escapeHtml(details.dueAt)
  const incidentReference = details.incidentReference ? escapeHtml(details.incidentReference) : null

  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0;background:#eef2f6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;">
      <tr><td align="center"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;box-shadow:0 1px 3px rgba(16,32,48,0.08);">
        <tr><td style="background:#16212e;padding:24px 32px;"><div style="color:#ffffff;font-size:18px;font-weight:700;">SentinelQHSE</div><div style="color:#8fa3b8;font-size:11px;letter-spacing:0.14em;text-transform:uppercase;margin-top:4px;">Safety Intelligence</div></td></tr>
        <tr><td style="padding:32px;"><h1 style="margin:0 0 12px;font-size:20px;line-height:1.3;color:#16212e;">An action has been assigned to you</h1>
          <p style="margin:0 0 20px;font-size:15px;line-height:1.6;color:#3d4d5e;">Hello ${assigneeName}, ${organizationName} assigned a ${actionType.toLowerCase()} action to you.</p>
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f6f8fa;border-radius:10px;padding:4px 16px;margin-bottom:24px;">
            <tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Description</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${description}</td></tr>
            <tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Site</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${siteName}</td></tr>
            <tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Due</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${dueAt}</td></tr>
            ${incidentReference ? `<tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Incident</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${incidentReference}</td></tr>` : ''}
          </table>
          <p style="margin:0;font-size:13px;color:#5b6b7c;">Sign in to SentinelQHSE and open Assigned Actions to review and complete this item.</p>
        </td></tr>
        <tr><td style="background:#f6f8fa;padding:18px 32px;border-top:1px solid #e3e9ef;"><p style="margin:0;font-size:12px;color:#8fa3b8;">This notification was sent because an action was assigned to your account.</p></td></tr>
      </table></td></tr>
    </table>`
}

function renderLegalComplianceExpiryEmail(details: LegalComplianceExpiryEmailDetails) {
  const recipientName = escapeHtml(details.recipientName)
  const organizationName = escapeHtml(details.organizationName)
  const obligationName = escapeHtml(details.obligationName)
  const issuingAuthority = escapeHtml(details.issuingAuthority)
  const expiryDate = escapeHtml(details.expiryDate)
  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0;background:#eef2f6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;">
    <tr><td align="center"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;box-shadow:0 1px 3px rgba(16,32,48,0.08);">
      <tr><td style="background:#16212e;padding:24px 32px;"><div style="color:#ffffff;font-size:18px;font-weight:700;">SentinelQHSE</div><div style="color:#8fa3b8;font-size:11px;letter-spacing:0.14em;text-transform:uppercase;margin-top:4px;">Compliance reminder</div></td></tr>
      <tr><td style="padding:32px;"><h1 style="margin:0 0 12px;font-size:20px;line-height:1.3;color:#16212e;">Compliance obligation expires in ${details.daysBefore} days</h1>
        <p style="margin:0 0 20px;font-size:15px;line-height:1.6;color:#3d4d5e;">Hello ${recipientName}, an obligation for ${organizationName} is approaching its expiry date.</p>
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f6f8fa;border-radius:10px;padding:4px 16px;margin-bottom:24px;">
          <tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Obligation</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${obligationName}</td></tr>
          <tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Issuing authority</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${issuingAuthority}</td></tr>
          <tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Expiry date</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${expiryDate}</td></tr>
        </table>
        <p style="margin:0;font-size:13px;color:#5b6b7c;">Sign in to SentinelQHSE and review the Legal and Compliance Obligations Register.</p>
      </td></tr>
      <tr><td style="background:#f6f8fa;padding:18px 32px;border-top:1px solid #e3e9ef;"><p style="margin:0;font-size:12px;color:#8fa3b8;">This reminder was sent according to your organization’s compliance notification settings.</p></td></tr>
    </table></td></tr>
  </table>`
}

export async function sendInviteEmail(details: InviteEmailDetails) {
  const serviceId = Deno.env.get('EMAILJS_SERVICE_ID')
  const templateId = Deno.env.get('EMAILJS_TEMPLATE_ID')
  const publicKey = Deno.env.get('EMAILJS_PUBLIC_KEY')
  // Required because EmailJS is in strict mode: "Allow EmailJS API for
  // non-browser applications" makes accessToken mandatory on every request.
  const privateKey = Deno.env.get('EMAILJS_PRIVATE_KEY')
  if (!serviceId || !templateId || !publicKey || !privateKey) {
    throw new Error('Invitation email delivery is not configured')
  }

  // EmailJS requires a template on every send, so the dashboard template is a
  // thin shell: its subject line is {{subject}} and its body is {{{message}}},
  // with the actual HTML supplied here as a template parameter. Triple braces
  // are required because EmailJS escapes double-brace variables by default,
  // which would show the markup to the recipient as literal text. Every
  // interpolated value below is escaped by escapeHtml above.
  const response = await fetch(EMAILJS_ENDPOINT, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      service_id: serviceId,
      template_id: templateId,
      user_id: publicKey,
      accessToken: privateKey,
      template_params: {
        to_email: details.inviteeEmail,
        to_name: details.inviteeEmail,
        from_name: 'SentinelQHSE',
        subject: `You've been invited to ${details.organizationName} on SentinelQHSE`,
        message: renderInviteEmail(details),
      },
    }),
  })

  if (!response.ok) {
    const failure = await response.text().catch(() => '')
    throw new Error(`Invitation email could not be sent (${response.status})${failure ? `: ${failure}` : ''}`)
  }

  return { inviteUrl: details.inviteUrl }
}

export async function sendActionAssignmentEmail(details: ActionAssignmentEmailDetails) {
  const serviceId = Deno.env.get('EMAILJS_SERVICE_ID')
  const templateId = Deno.env.get('EMAILJS_TEMPLATE_ID')
  const publicKey = Deno.env.get('EMAILJS_PUBLIC_KEY')
  const privateKey = Deno.env.get('EMAILJS_PRIVATE_KEY')
  if (!serviceId || !templateId || !publicKey || !privateKey) {
    throw new Error('Action assignment email delivery is not configured')
  }

  const response = await fetch(EMAILJS_ENDPOINT, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      service_id: serviceId,
      template_id: templateId,
      user_id: publicKey,
      accessToken: privateKey,
      template_params: {
        to_email: details.assigneeEmail,
        to_name: details.assigneeName,
        from_name: 'SentinelQHSE',
        subject: `A ${details.actionType.toLowerCase()} action was assigned to you`,
        message: renderActionAssignmentEmail(details),
      },
    }),
  })

  if (!response.ok) {
    throw new Error(`Action assignment email could not be sent (HTTP ${response.status})`)
  }
}

export async function sendLegalComplianceExpiryEmail(details: LegalComplianceExpiryEmailDetails) {
  const serviceId = Deno.env.get('EMAILJS_SERVICE_ID')
  const templateId = Deno.env.get('EMAILJS_TEMPLATE_ID')
  const publicKey = Deno.env.get('EMAILJS_PUBLIC_KEY')
  const privateKey = Deno.env.get('EMAILJS_PRIVATE_KEY')
  if (!serviceId || !templateId || !publicKey || !privateKey) {
    throw new Error('Compliance reminder email delivery is not configured')
  }
  const response = await fetch(EMAILJS_ENDPOINT, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      service_id: serviceId,
      template_id: templateId,
      user_id: publicKey,
      accessToken: privateKey,
      template_params: {
        to_email: details.recipientEmail,
        to_name: details.recipientName,
        from_name: 'SentinelQHSE',
        subject: `Compliance obligation expires in ${details.daysBefore} days`,
        message: renderLegalComplianceExpiryEmail(details),
      },
    }),
  })
  if (!response.ok) throw new Error(`Compliance reminder email could not be sent (HTTP ${response.status})`)
}

function renderComplianceReminderEmail(details: ComplianceReminderEmailDetails) {
  const recipientName = escapeHtml(details.recipientName)
  const organizationName = escapeHtml(details.organizationName)
  const obligationName = escapeHtml(details.obligationName)
  const expiryDate = escapeHtml(details.expiryDate)
  const responsibleNames = escapeHtml(details.responsibleNames || 'the responsible persons')
  const itemUrl = escapeHtml(details.itemUrl)
  const isEscalation = details.type === 'escalation'
  const heading = isEscalation
    ? `${obligationName} has expired`
    : details.daysLeft === 0
      ? `${obligationName} expires today`
      : `${obligationName} expires in ${details.daysLeft} days`
  const body = isEscalation
    ? `${obligationName} expired on ${expiryDate} and has not been renewed. Responsible persons: ${responsibleNames}.`
    : details.daysLeft === 0
      ? `${obligationName} expires today, ${expiryDate}.`
      : `${obligationName} expires on ${expiryDate}, with ${details.daysLeft} ${details.daysLeft === 1 ? 'day' : 'days'} remaining.`

  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0;background:#eef2f6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;">
    <tr><td align="center"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;box-shadow:0 1px 3px rgba(16,32,48,0.08);">
      <tr><td style="background:#16212e;padding:24px 32px;"><div style="color:#ffffff;font-size:18px;font-weight:700;">SentinelQHSE</div><div style="color:#8fa3b8;font-size:11px;letter-spacing:0.14em;text-transform:uppercase;margin-top:4px;">Compliance reminder</div></td></tr>
      <tr><td style="padding:32px;"><h1 style="margin:0 0 12px;font-size:20px;line-height:1.3;color:#16212e;">${heading}</h1>
        <p style="margin:0 0 20px;font-size:15px;line-height:1.6;color:#3d4d5e;">Hello ${recipientName}, ${organizationName} requires action on this compliance item.</p>
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f6f8fa;border-radius:10px;padding:4px 16px;margin-bottom:24px;">
          <tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Compliance item</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${obligationName}</td></tr>
          <tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Expiry date</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${expiryDate}</td></tr>
          <tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Status</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${isEscalation ? 'Expired with no renewal' : details.daysLeft === 0 ? 'Expires today' : `${details.daysLeft} days left`}</td></tr>
        </table>
        <p style="margin:0 0 20px;font-size:14px;line-height:1.6;color:#3d4d5e;">${body}</p>
        <p style="margin:0 0 22px;font-size:14px;font-weight:600;line-height:1.6;color:#9f3a38;">Action needed: review the requirement and complete or upload the renewal without delay.</p>
        <a href="${itemUrl}" style="display:inline-block;background:#1f7a4d;color:#ffffff;text-decoration:none;font-size:15px;font-weight:600;padding:13px 28px;border-radius:8px;">Open compliance item</a>
      </td></tr>
      <tr><td style="background:#f6f8fa;padding:18px 32px;border-top:1px solid #e3e9ef;"><p style="margin:0;font-size:12px;color:#8fa3b8;">This ${isEscalation ? 'escalation' : 'reminder'} was sent according to your organization's compliance notification settings.</p></td></tr>
    </table></td></tr>
  </table>`
}

export async function sendComplianceReminderEmail(details: ComplianceReminderEmailDetails) {
  const serviceId = Deno.env.get('EMAILJS_SERVICE_ID')
  const templateId = Deno.env.get('EMAILJS_TEMPLATE_ID')
  const publicKey = Deno.env.get('EMAILJS_PUBLIC_KEY')
  const privateKey = Deno.env.get('EMAILJS_PRIVATE_KEY')
  if (!serviceId || !templateId || !publicKey || !privateKey) {
    throw new Error('Compliance reminder email delivery is not configured')
  }
  const subject = details.type === 'escalation'
    ? `${details.obligationName}: expired - action required`
    : details.daysLeft === 0
      ? `${details.obligationName}: expires today`
      : `${details.obligationName}: ${details.daysLeft} ${details.daysLeft === 1 ? 'day' : 'days'} left`
  const response = await fetch(EMAILJS_ENDPOINT, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      service_id: serviceId,
      template_id: templateId,
      user_id: publicKey,
      accessToken: privateKey,
      template_params: {
        to_email: details.recipientEmail,
        to_name: details.recipientName,
        from_name: 'SentinelQHSE',
        subject,
        message: renderComplianceReminderEmail(details),
      },
    }),
  })
  if (!response.ok) {
    throw new Error(`Compliance reminder email could not be sent (HTTP ${response.status})`)
  }
}

function renderInvestigationNotificationEmail(details: InvestigationNotificationEmailDetails) {
  const organizationName = escapeHtml(details.organizationName)
  const severity = details.severity ? escapeHtml(details.severity) : null
  const incidentReference = details.incidentReference ? escapeHtml(details.incidentReference) : null
  const dueAt = details.dueAt ? escapeHtml(details.dueAt) : null
  const title = details.eventType === 'team_member_added'
    ? `You were added to the ${severity || 'Investigation'} Severity Investigation Team`
    : details.eventType === 'incident_team_assigned'
      ? 'A new investigation incident is ready for your team'
      : details.eventType === 'incident_reporter_assigned'
        ? 'Your incident was assigned for investigation'
        : 'Your incident was closed'
  const body = details.eventType === 'team_member_added'
    ? `${organizationName} added you to its ${severity || 'assigned'} severity investigation team.`
    : details.eventType === 'incident_team_assigned'
      ? `A ${severity ? `${severity.toLowerCase()} severity ` : ''}incident is available to your investigation team.`
      : details.eventType === 'incident_reporter_assigned'
        ? 'The incident you reported has been assigned to the investigation team.'
        : 'The incident you reported has completed its close-out process.'
  const detailRows = [
    severity && `<tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Severity</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${severity}</td></tr>`,
    incidentReference && `<tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Reference</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${incidentReference}</td></tr>`,
    dueAt && `<tr><td style="padding:6px 0;color:#5b6b7c;font-size:14px;">Due</td><td style="padding:6px 0;color:#16212e;font-size:14px;font-weight:600;text-align:right;">${dueAt}</td></tr>`,
  ].filter(Boolean).join('')
  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0;background:#eef2f6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;">
    <tr><td align="center"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;box-shadow:0 1px 3px rgba(16,32,48,0.08);">
      <tr><td style="background:#16212e;padding:24px 32px;"><div style="color:#ffffff;font-size:18px;font-weight:700;">SentinelQHSE</div><div style="color:#8fa3b8;font-size:11px;letter-spacing:0.14em;text-transform:uppercase;margin-top:4px;">Investigation notification</div></td></tr>
      <tr><td style="padding:32px;"><h1 style="margin:0 0 12px;font-size:20px;line-height:1.3;color:#16212e;">${escapeHtml(title)}</h1>
        <p style="margin:0 0 20px;font-size:15px;line-height:1.6;color:#3d4d5e;">${escapeHtml(body)}</p>
        ${detailRows ? `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f6f8fa;border-radius:10px;padding:4px 16px;margin-bottom:24px;">${detailRows}</table>` : ''}
        <p style="margin:0;font-size:13px;color:#5b6b7c;">Sign in to SentinelQHSE to review your workspace.</p>
      </td></tr>
      <tr><td style="background:#f6f8fa;padding:18px 32px;border-top:1px solid #e3e9ef;"><p style="margin:0;font-size:12px;color:#8fa3b8;">This notification contains no reporter identity details.</p></td></tr>
    </table></td></tr>
  </table>`
}

export async function sendInvestigationNotificationEmail(details: InvestigationNotificationEmailDetails) {
  const serviceId = Deno.env.get('EMAILJS_SERVICE_ID')
  const templateId = Deno.env.get('EMAILJS_TEMPLATE_ID')
  const publicKey = Deno.env.get('EMAILJS_PUBLIC_KEY')
  const privateKey = Deno.env.get('EMAILJS_PRIVATE_KEY')
  if (!serviceId || !templateId || !publicKey || !privateKey) {
    throw new Error('Investigation email delivery is not configured')
  }
  const subject = details.eventType === 'team_member_added'
    ? 'You were added to an investigation team'
    : details.eventType === 'incident_team_assigned'
      ? 'New investigation incident for your team'
      : details.eventType === 'incident_reporter_assigned'
        ? 'Your incident was assigned for investigation'
        : 'Your incident was closed'
  const response = await fetch(EMAILJS_ENDPOINT, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      service_id: serviceId,
      template_id: templateId,
      user_id: publicKey,
      accessToken: privateKey,
      template_params: {
        to_email: details.recipientEmail,
        to_name: details.recipientName,
        from_name: 'SentinelQHSE',
        subject,
        message: renderInvestigationNotificationEmail(details),
      },
    }),
  })
  if (!response.ok) throw new Error(`Investigation notification email could not be sent (HTTP ${response.status})`)
}

export async function sendLessonNotificationEmail(details: LessonNotificationEmailDetails) {
  const serviceId = Deno.env.get('EMAILJS_SERVICE_ID')
  const templateId = Deno.env.get('EMAILJS_TEMPLATE_ID')
  const publicKey = Deno.env.get('EMAILJS_PUBLIC_KEY')
  const privateKey = Deno.env.get('EMAILJS_PRIVATE_KEY')
  if (!serviceId || !templateId || !publicKey || !privateKey) {
    throw new Error('Lessons Learned email delivery is not configured')
  }
  const recipientName = escapeHtml(details.recipientName)
  const organizationName = escapeHtml(details.organizationName)
  const lessonTitle = escapeHtml(details.lessonTitle)
  const notificationMessage = details.notificationMessage
    ? escapeHtml(details.notificationMessage)
    : `${organizationName} published a new lesson:`
  const message = `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0;background:#eef2f6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;">
    <tr><td align="center"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;">
      <tr><td style="background:#16212e;padding:24px 32px;color:#fff;font-size:18px;font-weight:700;">SentinelQHSE</td></tr>
      <tr><td style="padding:32px;"><h1 style="margin:0 0 12px;font-size:20px;color:#16212e;">New lesson learned</h1>
        <p style="margin:0 0 18px;font-size:15px;line-height:1.6;color:#3d4d5e;">Hello ${recipientName}, ${notificationMessage}</p>
        ${details.notificationMessage ? '' : `<p style="margin:0 0 22px;font-size:16px;font-weight:600;color:#16212e;">${lessonTitle}</p>`}
        <p style="margin:0;font-size:14px;color:#5b6b7c;">Sign in to SentinelQHSE to read and acknowledge it.</p>
      </td></tr>
    </table></td></tr>
  </table>`
  const response = await fetch(EMAILJS_ENDPOINT, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      service_id: serviceId,
      template_id: templateId,
      user_id: publicKey,
      accessToken: privateKey,
      template_params: {
        to_email: details.recipientEmail,
        to_name: details.recipientName,
        from_name: 'SentinelQHSE',
        subject: details.subject || `New lesson learned: ${details.lessonTitle}`,
        message,
      },
    }),
  })
  if (!response.ok) throw new Error(`Lessons Learned email could not be sent (HTTP ${response.status})`)
}

export type PlatformAccessTokenEmailDetails = {
  recipientEmail: string
  companyName: string
  token: string
  expiresInMinutes: number
}

export async function sendPlatformAccessTokenEmail(details: PlatformAccessTokenEmailDetails) {
  const serviceId = Deno.env.get('EMAILJS_SERVICE_ID')
  const templateId = Deno.env.get('EMAILJS_TEMPLATE_ID')
  const publicKey = Deno.env.get('EMAILJS_PUBLIC_KEY')
  const privateKey = Deno.env.get('EMAILJS_PRIVATE_KEY')
  if (!serviceId || !templateId || !publicKey || !privateKey) {
    throw new Error('Platform access email delivery is not configured')
  }
  const companyName = escapeHtml(details.companyName)
  const token = escapeHtml(details.token)
  const message = `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0;background:#eef2f6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;">
    <tr><td align="center"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;">
      <tr><td style="background:#16212e;padding:24px 32px;color:#fff;font-size:18px;font-weight:700;">SentinelQHSE</td></tr>
      <tr><td style="padding:32px;"><h1 style="margin:0 0 12px;font-size:20px;color:#16212e;">Platform access token for ${companyName}</h1>
        <p style="margin:0 0 18px;font-size:15px;line-height:1.6;color:#3d4d5e;">A SentinelQHSE platform administrator has requested temporary access to ${companyName}&rsquo;s anonymous reports. Only share this token with them if the company approves that access.</p>
        <div style="margin:0 0 20px;padding:18px 20px;border-radius:10px;background:#f6f8fa;text-align:center;">
          <div style="font-size:11px;letter-spacing:0.14em;text-transform:uppercase;color:#5b6b7c;margin-bottom:8px;">One-time access token</div>
          <div style="font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:26px;font-weight:700;letter-spacing:0.08em;color:#16212e;">${token}</div>
        </div>
        <p style="margin:0 0 12px;font-size:14px;line-height:1.6;color:#3d4d5e;">The token can be used once, expires in ${details.expiresInMinutes} minutes if unused, and unlocks the company&rsquo;s anonymous reports for 2 hours after redemption.</p>
        <p style="margin:0;font-size:13px;color:#5b6b7c;">If you did not expect this request, do not share the token. It will expire on its own.</p>
      </td></tr>
      <tr><td style="background:#f6f8fa;padding:18px 32px;"><p style="margin:0;font-size:12px;color:#8fa3b8;">Sent to every active Super Administrator of ${companyName}.</p></td></tr>
    </table></td></tr>
  </table>`
  const response = await fetch(EMAILJS_ENDPOINT, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      service_id: serviceId,
      template_id: templateId,
      user_id: publicKey,
      accessToken: privateKey,
      template_params: {
        to_email: details.recipientEmail,
        to_name: details.recipientEmail,
        from_name: 'SentinelQHSE',
        subject: `Platform access token for ${details.companyName}`,
        message,
      },
    }),
  })
  if (!response.ok) throw new Error(`Platform access email could not be sent (HTTP ${response.status})`)
}

export type PlatformAdminInviteEmailDetails = {
  recipientEmail: string
  inviteUrl: string
  expiresInHours: number
  fullName?: string | null
}

export async function sendPlatformAdminInviteEmail(details: PlatformAdminInviteEmailDetails) {
  const serviceId = Deno.env.get('EMAILJS_SERVICE_ID')
  const templateId = Deno.env.get('EMAILJS_TEMPLATE_ID')
  const publicKey = Deno.env.get('EMAILJS_PUBLIC_KEY')
  const privateKey = Deno.env.get('EMAILJS_PRIVATE_KEY')
  if (!serviceId || !templateId || !publicKey || !privateKey) {
    throw new Error('Platform administrator invite email delivery is not configured')
  }
  const inviteUrl = escapeHtml(details.inviteUrl)
  const greeting = details.fullName?.trim() ? `Hello ${escapeHtml(details.fullName.trim())},` : 'Hello,'
  const message = `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0;background:#eef2f6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;">
    <tr><td align="center"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;">
      <tr><td style="background:#16212e;padding:24px 32px;color:#ffffff;font-size:18px;font-weight:700;">SentinelQHSE</td></tr>
      <tr><td style="padding:32px;">
        <h1 style="margin:0 0 12px;font-size:20px;line-height:1.3;color:#16212e;">You have been invited as a platform administrator</h1>
        <p style="margin:0 0 18px;font-size:15px;line-height:1.6;color:#3d4d5e;">${greeting} You have been invited to join the SentinelQHSE platform console. Set a password to activate your platform-only account.</p>
        <p style="margin:0 0 22px;"><a href="${inviteUrl}" style="display:inline-block;background:#1f7a4d;color:#ffffff;text-decoration:none;font-size:15px;font-weight:600;padding:13px 28px;border-radius:8px;">Set up platform admin account</a></p>
        <p style="margin:0 0 12px;font-size:13px;color:#5b6b7c;">This invitation link expires in ${details.expiresInHours} hours. Platform administrator accounts never belong to a company.</p>
        <p style="margin:0;font-size:12px;color:#8fa3b8;line-height:1.5;word-break:break-all;">If the button does not work, copy this link into your browser:<br />${inviteUrl}</p>
      </td></tr>
      <tr><td style="background:#f6f8fa;padding:18px 32px;"><p style="margin:0;font-size:12px;color:#8fa3b8;">You are receiving this because a SentinelQHSE platform administrator invited this address.</p></td></tr>
    </table></td></tr>
  </table>`
  const response = await fetch(EMAILJS_ENDPOINT, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      service_id: serviceId,
      template_id: templateId,
      user_id: publicKey,
      accessToken: privateKey,
      template_params: {
        to_email: details.recipientEmail,
        to_name: details.fullName?.trim() || details.recipientEmail,
        from_name: 'SentinelQHSE',
        subject: 'You have been invited to the SentinelQHSE platform console',
        message,
      },
    }),
  })
  if (!response.ok) {
    const failure = await response.text().catch(() => '')
    throw new Error(`Platform administrator invite email could not be sent (HTTP ${response.status})${failure ? `: ${failure}` : ''}`)
  }
}
