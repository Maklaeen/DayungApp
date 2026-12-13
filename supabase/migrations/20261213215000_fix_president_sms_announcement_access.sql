revoke all on public.sms_announcements from authenticated;

grant select (
  sender_name,
  recipient,
  message,
  status,
  sent_at,
  sent_by,
  dayung_unit_id
) on public.sms_announcements to authenticated;

grant insert (
  recipient,
  message,
  message_length,
  source,
  type,
  status,
  dayung_unit_id,
  sent_by
) on public.sms_announcements to authenticated;

drop policy if exists "Presidents can read SMS announcements for their unit"
  on public.sms_announcements;

create policy "Presidents can read SMS announcements for their unit"
  on public.sms_announcements
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.dayung_units as unit
      where unit.id = sms_announcements.dayung_unit_id
        and unit.president_id = (select auth.uid())
    )
  );
