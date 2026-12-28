create table public.resident_suggestions (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  message text not null
    check (
      pg_catalog.char_length(pg_catalog.btrim(message)) between 1 and 1000
    ),
  created_at timestamptz not null default pg_catalog.now()
);

alter table public.resident_suggestions enable row level security;

create policy resident_suggestions_insert_own
  on public.resident_suggestions
  for insert to authenticated
  with check (user_id = (select auth.uid()));

revoke all on table public.resident_suggestions from anon, authenticated;
grant insert (user_id, message)
  on table public.resident_suggestions to authenticated;
