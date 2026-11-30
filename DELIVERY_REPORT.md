# Project Sentinel - Delivery Report

**Status**: Investigation report workflow restored and integrated locally; live deployment and signed-in UI testing remain pending.

## Scope delivered

- Four database migrations for investigation fields, timeline events, team assignments, and deadline settings.
- Three settings components: `InvestigationTeamsSection`, `InvestigationDeadlinesSection`, and `VerifiersSection`.
- Investigation service utilities for team members, deadlines, and timeline events.
- SQL schema coverage in `supabase/tests/investigation_schema.sql`.
- Integration of the settings sections in `src/features/settings/SettingsPage.tsx`.
- Investigation implementation documentation.
- Investigation report fields for incident analysis, practical recommendations/actions, and Learning from Incident (LFI).
- An atomic, authorization-checked save RPC for investigation records and report fields.
- SQL regression coverage for report persistence/reload, failed-close rollback, field length limits, and unauthorized access.

## Verification

- Run `npm run build` to verify the frontend.
- Run `npx supabase test db supabase/tests/investigation_record_workflow.sql` against a freshly migrated local Supabase database.
- Do not push migrations to the linked project until its target is confirmed to be a staging project and the dry run has been reviewed.

## Local database checks

Use a local Supabase stack; resetting it deletes data in that local database:

```powershell
npx supabase start
npx supabase db reset --local
npx supabase test db supabase/tests/investigation_record_workflow.sql --local
```

## Manual investigation test

1. Apply migrations `202611300001` through `202611300003` to a staging project, after confirming the selected project and reviewing `npx supabase db push --dry-run`.
2. Sign in as an investigator assigned to the incident severity and open an investigation.
3. Enter data-gathering details, immediate causes, and a root-cause analysis; add the required PDF/Word report.
4. Enter and save Incident Analysis / Evaluation.
5. Enter Practical Recommendations and optional Practical Actions.
6. Enter Learning from Incident lessons.
7. Select **Save progress**, close and reopen the investigation, and verify every field and attachment persists.
8. Sign in as an unrelated organization user and verify the investigation is not visible or editable. A verifier may view the investigation but must not be able to edit it.

Run the same end-to-end checks in staging before production deployment. Live migrations and signed-in browser testing have not been run from this workspace.
