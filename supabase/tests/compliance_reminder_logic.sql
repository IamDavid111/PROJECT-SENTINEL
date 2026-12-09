begin;
create extension if not exists pgtap with schema extensions;
select extensions.plan(7);

select extensions.is(
  (select selected_interval
    from public.determine_compliance_reminder_milestone(20, array[60, 45, 30, 15])),
  30,
  '20 days left selects the closest missed interval'
);

select extensions.is(
  (select skipped_intervals
    from public.determine_compliance_reminder_milestone(20, array[60, 45, 30, 15])),
  array[60, 45],
  'larger missed intervals are marked skipped'
);

select extensions.is(
  (select selected_milestone
    from public.determine_compliance_reminder_milestone(15, array[60, 45, 30, 15])),
  '15_days_before',
  'an exact interval match is selected on that day'
);

select extensions.is(
  (select selected_milestone
    from public.determine_compliance_reminder_milestone(0, array[60, 45, 30, 15, 7])),
  'expiry_day',
  'expiry day is always selected independently of configured intervals'
);

select extensions.is(
  (select selected_interval
    from public.determine_compliance_reminder_milestone(50, array[60, 45, 30, 15])),
  60,
  'a changed expiry date recalculates the closest applicable interval'
);

select extensions.is(
  (select count(*)::integer
    from public.determine_compliance_reminder_milestone(
      20,
      array[60, 45, 30, 15],
      array[60, 45, 30]
    )
    where selected_milestone is not null or cardinality(skipped_intervals) > 0),
  0,
  'a duplicate evaluation creates no reminder for an already processed milestone set'
);

select extensions.is(
  (select count(*)::integer
    from public.determine_compliance_reminder_milestone(-1, array[60, 45, 30, 15])
    where selected_milestone is not null or cardinality(skipped_intervals) > 0),
  0,
  'expired items do not create responsible-person reminders'
);

select * from extensions.finish();
rollback;
