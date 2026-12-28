alter table public.bookings
  drop constraint bookings_maximum_four_hours;

create function public.enforce_booking_limits()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_today date := (v_now at time zone 'Europe/Berlin')::date;
  v_iso_weekday integer := extract(
    isodow from (v_now at time zone 'Europe/Berlin')
  )::integer;
  v_last_allowed_date date;
  v_grandfathered_early_release boolean := false;
begin
  if new.ends_at - new.starts_at > interval '3 hours' then
    if tg_op = 'UPDATE' then
      v_grandfathered_early_release :=
        new.status = 'released_early'
        and old.status = 'booked'
        and new.starts_at = old.starts_at
        and new.ends_at < old.ends_at;
    end if;

    if not v_grandfathered_early_release then
      raise exception 'A booking cannot be longer than three hours.'
        using errcode = '22023';
    end if;
  end if;

  if v_iso_weekday >= 4 then
    v_last_allowed_date := v_today + (14 - v_iso_weekday);
  else
    v_last_allowed_date := v_today + (7 - v_iso_weekday);
  end if;

  if (new.starts_at at time zone 'Europe/Berlin')::date >
     v_last_allowed_date then
    raise exception 'Bookings are only open through %.',
      v_last_allowed_date
      using errcode = '22023';
  end if;

  return new;
end;
$$;

create trigger bookings_enforce_booking_limits
before insert or update of starts_at, ends_at on public.bookings
for each row execute function public.enforce_booking_limits();

revoke all on function public.enforce_booking_limits()
  from public, anon, authenticated;
