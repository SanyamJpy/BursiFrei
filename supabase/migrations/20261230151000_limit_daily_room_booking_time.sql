create or replace function public.enforce_booking_limits()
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
  v_grandfathered_existing_booking boolean := false;
  v_grandfathered_early_release boolean := false;
begin
  if new.ends_at - new.starts_at > interval '2 hours' then
    if tg_op = 'UPDATE' then
      v_grandfathered_existing_booking :=
        old.ends_at - old.starts_at > interval '2 hours'
        and new.owner_id = old.owner_id
        and new.room_id = old.room_id
        and new.starts_at = old.starts_at
        and new.ends_at = old.ends_at
        and new.status = old.status;
      v_grandfathered_early_release :=
        new.status = 'released_early'
        and old.status = 'booked'
        and new.starts_at = old.starts_at
        and new.ends_at < old.ends_at;
    end if;

    if not v_grandfathered_existing_booking
       and not v_grandfathered_early_release then
      raise exception 'A booking cannot be longer than two hours.'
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

create function public.enforce_daily_room_booking_limit()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_day date;
  v_last_day date;
  v_day_start timestamptz;
  v_day_end timestamptz;
  v_new_seconds numeric;
  v_existing_seconds numeric;
begin
  if new.status = 'cancelled' then
    if tg_op = 'UPDATE'
       and old.status = 'booked'
       and old.starts_at <= pg_catalog.clock_timestamp() then
      raise exception
        'A booking cannot be cancelled after it has already started. End it instead.'
        using errcode = '22023';
    end if;

    return new;
  end if;

  if tg_op = 'UPDATE'
     and new.owner_id = old.owner_id
     and new.room_id = old.room_id
     and new.starts_at = old.starts_at
     and new.ends_at = old.ends_at
     and new.status = old.status then
    return new;
  end if;

  if tg_op = 'UPDATE'
     and new.status = 'released_early'
     and old.status = 'booked'
     and new.owner_id = old.owner_id
     and new.room_id = old.room_id
     and new.starts_at = old.starts_at
     and new.ends_at < old.ends_at then
    return new;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtext(new.owner_id::text),
    pg_catalog.hashtext(new.room_id)
  );

  v_day := (new.starts_at at time zone 'Europe/Berlin')::date;
  v_last_day :=
    ((new.ends_at - interval '1 microsecond') at time zone 'Europe/Berlin')::date;

  while v_day <= v_last_day loop
    v_day_start := v_day::timestamp at time zone 'Europe/Berlin';
    v_day_end := (v_day + 1)::timestamp at time zone 'Europe/Berlin';
    v_new_seconds := extract(
      epoch from (
        least(new.ends_at, v_day_end)
        - greatest(new.starts_at, v_day_start)
      )
    );

    select coalesce(
      sum(
        extract(
          epoch from (
            least(b.ends_at, v_day_end)
            - greatest(b.starts_at, v_day_start)
          )
        )
      ),
      0
    )
    into v_existing_seconds
    from public.bookings as b
    where b.owner_id = new.owner_id
      and b.room_id = new.room_id
      and b.id is distinct from new.id
      and b.status <> 'cancelled'
      and b.starts_at < v_day_end
      and b.ends_at > v_day_start;

    if v_new_seconds + v_existing_seconds > 2 * 60 * 60 then
      raise exception
        'You have reached the two-hour daily booking limit for this room.'
        using errcode = '22023';
    end if;

    v_day := v_day + 1;
  end loop;

  return new;
end;
$$;

create trigger bookings_enforce_daily_room_limit
before insert or update of owner_id, room_id, starts_at, ends_at, status
on public.bookings
for each row execute function public.enforce_daily_room_booking_limit();

revoke all on function public.enforce_daily_room_booking_limit()
  from public, anon, authenticated;
