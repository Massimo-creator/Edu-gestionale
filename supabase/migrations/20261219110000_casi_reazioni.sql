-- Reazioni con emoji sui messaggi della chat dei casi
create table if not exists public.casi_reazioni (
  id uuid primary key default gen_random_uuid(),
  messaggio_id uuid not null references public.casi_messaggi(id) on delete cascade,
  utente_email text not null,
  emoji text not null check (char_length(emoji) between 1 and 16),
  created_at timestamptz not null default now(),
  unique (messaggio_id, utente_email, emoji)
);

create index if not exists casi_reazioni_messaggio_idx on public.casi_reazioni (messaggio_id);

alter table public.casi_reazioni enable row level security;

drop policy if exists casi_reazioni_lettura on public.casi_reazioni;
create policy casi_reazioni_lettura on public.casi_reazioni
  for select to authenticated using (utente_cas());

drop policy if exists casi_reazioni_scrittura on public.casi_reazioni;
create policy casi_reazioni_scrittura on public.casi_reazioni
  for insert to authenticated with check (utente_cas() and lower(utente_email) = email_corrente());

drop policy if exists casi_reazioni_elimina on public.casi_reazioni;
create policy casi_reazioni_elimina on public.casi_reazioni
  for delete to authenticated using (lower(utente_email) = email_corrente());

do $$ begin
  alter publication supabase_realtime add table public.casi_reazioni;
exception when others then null; end $$;
