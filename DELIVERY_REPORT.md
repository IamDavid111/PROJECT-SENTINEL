# Project Sentinel - Delivery Report

**Status**: Investigation report workflow restored, deployed to linked project `gjonjomqbpdqrtwwptud`, and verified with signed-in UI and SQL workflow tests.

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

- Frontend build and focused type checks passed.
- Linked investigation migrations and schema/RLS behavior were verified on project `gjonjomqbpdqrtwwptud`.
- Signed-in workflow checks covered save, close, reload, evidence, authorization, and verifier access.

## Local database checks

Use a local Supabase stack; resetting it deletes data in that local database:

```powershell
npx supabase start
npx supabase db reset --local
npx supabase test db supabase/tests/investigation_record_workflow.sql --local
```

## Verified investigation workflow

1. Migrations `202611300001` through `202611300003` are applied to the linked project.
2. Sign in as an investigator assigned to the incident severity and open an investigation.
3. Enter data-gathering details, immediate causes, and a root-cause analysis; add the required PDF/Word report.
4. Enter and save Incident Analysis / Evaluation.
5. Enter Practical Recommendations and optional Practical Actions.
6. Enter Learning from Incident lessons.
7. Select **Save progress**, close and reopen the investigation, and verify every field and attachment persists.
8. Sign in as an unrelated organization user and verify the investigation is not visible or editable. A verifier may view the investigation but must not be able to edit it.

These end-to-end checks were completed against the linked project. The separate compliance-reminder scheduler migration remains outside this investigation-delivery scope until its dispatcher secrets are configured.
