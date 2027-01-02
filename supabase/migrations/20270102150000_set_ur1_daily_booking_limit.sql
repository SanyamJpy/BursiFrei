create or replace function public.enforce_daily_room_booking_limit()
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
  v_daily_limit_seconds integer;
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

  v_daily_limit_seconds :=
    case when new.room_id = 'room-1' then 4 * 60 * 60 else 2 * 60 * 60 end;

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

    if v_new_seconds + v_existing_seconds > v_daily_limit_seconds then
      if new.room_id = 'room-1' then
        raise exception
          'You have reached the four-hour daily booking limit for Ür 1.'
          using errcode = '22023';
      else
        raise exception
          'You have reached the two-hour daily booking limit for this room.'
          using errcode = '22023';
      end if;
    end if;

    v_day := v_day + 1;
  end loop;

  return new;
end;
$$;

revoke all on function public.enforce_daily_room_booking_limit()
  from public, anon, authenticated;
