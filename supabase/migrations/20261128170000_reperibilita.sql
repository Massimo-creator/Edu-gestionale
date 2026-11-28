-- Reperibilità (28/11/2026).
-- Una riga "Reperibilità" in fondo alla tabella Turni: per ogni giorno un solo operatore reperibile.
-- Il reperibile la vede anche nel proprio calendario personale.
-- Lettura: tutti gli utenti autenticati (la visibilità per mese segue la pubblicazione dei turni nel frontend).
-- Scrittura: Simona e coordinatore (stessa regola della pubblicazione turni).

create table if not exists public.reperibilita_cas (
  id uuid primary key default gen_random_uuid(),
  data date not null unique,
  operatore_email text not null,
  operatore_nome text not null,
  note text,
  aggiornato_il timestamptz not null default now()
);

alter table public.reperibilita_cas enable row level security;

drop policy if exists reperibilita_lettura on public.reperibilita_cas;
create policy reperibilita_lettura on public.reperibilita_cas
  for select to authenticated using (true);

drop policy if exists reperibilita_scrittura on public.reperibilita_cas;
create policy reperibilita_scrittura on public.reperibilita_cas
  for all to authenticated using (public.puo_pubblicare_turni()) with check (public.puo_pubblicare_turni());

drop trigger if exists registro_attivita_trg on public.reperibilita_cas;
create trigger registro_attivita_trg after insert or update or delete on public.reperibilita_cas
  for each row execute function public.registra_modifica();
