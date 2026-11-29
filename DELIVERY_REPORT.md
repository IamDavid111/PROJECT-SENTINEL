# Project Sentinel - Investigation Delivery Report

**Status**: Report workflow implemented; database deployment and live manual verification pending

## Changes delivered

- Added investigation report fields for recommendations, practical actions, and learning from the incident.
- Added a migration that returns and saves all six report fields, with server-side authorization and length validation.
- Report saving and investigation progress/closure now run in one database transaction.
- Closed investigations are read-only through both the dialog and direct authenticated table updates.
- Added SQL regression coverage for report persistence/reload, maximum length, failed-close rollback, and closed-report read access.

## Verification status

- `npm run build`: passed; Vite reported the existing large-chunk advisory.
- `npm run lint`: passed with existing warnings; none point to the changed investigation dialog.
- Staging migrations: applied successfully after confirmation. The staging migration history now matches the repository, and the six report columns plus both RPCs were verified.
- The investigation SQL file completed through the staging database query API and reported a 54-test plan. The standard `supabase test db --linked` runner could not start the tests because its login role lacks `USAGE` on the `extensions` schema.
- Local Supabase startup was attempted, but Docker could not resolve `public.ecr.aws` while pulling images.
- Manual browser verification and production deployment remain pending.

To unblock the standard pgTAP runner, run it with a database role that has `USAGE` on `extensions`, or grant that privilege temporarily to the exact test-runner role and revoke it afterward. Do not grant the schema to `PUBLIC`. To restore local testing, configure Docker Desktop DNS/HTTPS proxy access to `public.ecr.aws:443`, then retry `npx supabase start`.

## Migration and staging deployment

The new migration is `supabase/migrations/202611300002_investigation_report_fields.sql`. It follows `202611300001_investigation_report_template.sql`. Staging had a migration-history mismatch, so the reviewed catch-up applied 39 migrations (including both report migrations) with `--include-all`; no production database was changed.

For another environment, first review `npx supabase migration list --linked` and `npx supabase db push --dry-run --linked`. If the preview reports an out-of-order migration, stop and review the full `--include-all` plan before applying it. For local testing, start Docker Desktop and run `npx supabase start`, followed by `npx supabase migration up --local` and `npx supabase test db supabase/tests/investigation_record_workflow.sql`.

Before production promotion, review and apply the exact migration set through the normal production change process.

## Manual test instructions

Run these checks in the deployed staging app with an authorized investigation team member and a separate unauthorized account:

1. Open the incident register and choose an open incident with an investigation.
2. Open the investigation dialog and confirm the organization Safety Policy is displayed.
3. Confirm configured policy records are listed. For a record with a procedure document, download it as an authorized user; verify an unauthorized user cannot view or download it.
4. Enter unique test text in investigation scope, findings, conclusions, incident recommendations, practical actions, and Learning from Incident.
5. Select **Save progress**, close the dialog, reopen the investigation, and verify all six values persisted.
6. Confirm the form rejects report text over 10,000 characters, then verify the invalid save does not alter the stored report.
7. Complete the required investigation fields, attach a valid PDF or Word report, and select **Close investigation**.
8. Reopen the completed investigation and verify every report value and attachment remains readable, all editing and upload controls are disabled, and **Save progress** / **Close investigation** are unavailable.
9. Verify an attempted authenticated update through the client/API cannot change a completed investigation.

## Outstanding deployment dependency

The local Supabase database must be running to execute the SQL suite. Until the migration is applied and these staging checks pass, the new fields will not be available in a deployed database. No hosted database changes have been made.
