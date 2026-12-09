-- Segnalazioni SAI: elenco degli ospiti segnalati per l'inserimento in un progetto SAI.
-- Leggono tutti gli utenti CAS con accesso fatto; scrive solo il coordinatore.
create table if not exists public.segnalazioni_sai (
  id uuid primary key default gen_random_uuid(),
  ospite_id uuid references public.ospiti_cas(id) on delete set null,
  ospite_nome text not null,
  struttura_id uuid references public.strutture_cas(id) on delete set null,
  data_segnalazione date,
  id_segnalazione text,
  codice_progetto text,
  tipo_posto text,
  segnalato_da text,
  stato text not null default 'In lavorazione',
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.segnalazioni_sai enable row level security;
create policy segnalazioni_sai_lettura on public.segnalazioni_sai for select to authenticated
  using (exists (select 1 from public.utenti u where lower(u.email) = lower(auth.jwt() ->> 'email') and u.comunita_id is null));
create policy segnalazioni_sai_scrittura_coordinatore on public.segnalazioni_sai for all to authenticated
  using (exists (select 1 from public.utenti u where lower(u.email) = lower(auth.jwt() ->> 'email') and u.ruolo = 'Coordinatore' and u.comunita_id is null))
  with check (exists (select 1 from public.utenti u where lower(u.email) = lower(auth.jwt() ->> 'email') and u.ruolo = 'Coordinatore' and u.comunita_id is null));
grant select, insert, update, delete on public.segnalazioni_sai to authenticated;
