create or replace function public.enforce_booking_limits()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_local_now timestamp without time zone :=
    v_now at time zone 'Europe/Berlin';
  v_today date := v_local_now::date;
  v_last_allowed_date date;
  v_unchanged_existing_booking boolean := false;
  v_grandfathered_existing_booking boolean := false;
  v_grandfathered_early_release boolean := false;
begin
  if tg_op = 'UPDATE' then
    v_unchanged_existing_booking :=
      new.owner_id = old.owner_id
      and new.room_id = old.room_id
      and new.starts_at = old.starts_at
      and new.ends_at = old.ends_at
      and new.status = old.status;
    v_grandfathered_early_release :=
      new.status = 'released_early'
      and old.status = 'booked'
      and new.starts_at = old.starts_at
      and new.ends_at < old.ends_at;
    v_grandfathered_existing_booking :=
      old.ends_at - old.starts_at > interval '2 hours'
      and v_unchanged_existing_booking;
  end if;

  if new.ends_at - new.starts_at > interval '2 hours' then
    if not v_grandfathered_existing_booking
       and not v_grandfathered_early_release then
      raise exception 'A booking cannot be longer than two hours.'
        using errcode = '22023';
    end if;
  end if;

  v_last_allowed_date := v_today +
    case
      when v_local_now::time >= time '12:00' then 7
      else 6
    end;

  if (new.starts_at at time zone 'Europe/Berlin')::date >
       v_last_allowed_date
     and not v_unchanged_existing_booking
     and not v_grandfathered_early_release then
    raise exception 'Bookings are only open through %.',
      v_last_allowed_date
      using errcode = '22023';
  end if;

  return new;
end;
$$;
