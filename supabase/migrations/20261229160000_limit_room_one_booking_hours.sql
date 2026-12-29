create function public.enforce_room_one_booking_hours()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_local_start timestamp without time zone;
  v_local_end timestamp without time zone;
begin
  if new.room_id = 'room-1' then
    v_local_start := new.starts_at at time zone 'Europe/Berlin';
    v_local_end := new.ends_at at time zone 'Europe/Berlin';

    if v_local_start::date <> v_local_end::date
       or v_local_start::time < time '09:00'
       or v_local_end::time > time '22:00' then
      raise exception
        'Ür 1 bookings must start at or after 09:00 and end by 22:00 Europe/Berlin time.'
        using errcode = '22023';
    end if;
  end if;

  return new;
end;
$$;

create trigger bookings_enforce_room_one_hours
before insert or update of room_id, starts_at, ends_at
on public.bookings
for each row execute function public.enforce_room_one_booking_hours();

revoke all on function public.enforce_room_one_booking_hours()
  from public, anon, authenticated;
