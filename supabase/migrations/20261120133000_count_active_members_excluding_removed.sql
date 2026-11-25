create or replace function public.count_active_members_excluding_removed(
  p_dayung_unit_id bigint
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_uid uuid := auth.uid();
  active_count bigint;
begin
  if current_uid is null then
    raise exception 'Not authenticated';
  end if;

  if not exists (
    select 1
    from public.dayung_units d
    where d.id = p_dayung_unit_id
      and (
        d.president_id = current_uid
        or d.secretary_id = current_uid
        or d.treasurer_id = current_uid
        or exists (
          select 1
          from public.dayung_collectors dc
          where dc.user_id = current_uid
            and dc.dayung_unit_id = p_dayung_unit_id
        )
        or exists (
          select 1
          from public.applications own_application
          where own_application.user_id = current_uid
            and own_application.dayung_unit_id = p_dayung_unit_id
            and own_application.status = 'approved'
            and own_application."isRemovedInDayung" is not true
        )
      )
  ) then
    raise exception 'Not allowed to view active member count for this Dayung unit';
  end if;

  select count(distinct a.user_id)
  into active_count
  from public.applications a
  where a.dayung_unit_id = p_dayung_unit_id
    and a.status = 'approved'
    and a."isRemovedInDayung" is not true;

  return active_count;
end;
$$;

revoke all on function public.count_active_members_excluding_removed(bigint)
  from public;
grant execute on function public.count_active_members_excluding_removed(bigint)
  to authenticated;

notify pgrst, 'reload schema';
