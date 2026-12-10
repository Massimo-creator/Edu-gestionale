-- Schermata dedicata a Max: "Manutentore e responsabile della sicurezza".
-- Nuovo ruolo, storico delle note sulle segnalazioni, scadenze di sicurezza per struttura,
-- lavori programmati / in corso / conclusi, segnalazioni inviate da Max ai responsabili.

-- 1. Ruolo
alter table public.utenti drop constraint if exists utenti_ruolo_check;
alter table public.utenti add constraint utenti_ruolo_check check (ruolo = any (array[
  'Coordinatore','Educatore','Amministratore','Amministrazione','Tirocinante','Borsista',
  'Volontario','SuperAdmin','Segreteria','Responsabile RU','Manutentore']));
update public.utenti set ruolo = 'Manutentore' where lower(email) = 'm.ceccaroli@coopmetis.com';

-- Predicato comune: utente CAS di Metis con accesso fatto
create or replace function public.utente_cas_metis()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.utenti u
                 where lower(u.email) = lower(auth.jwt() ->> 'email') and u.comunita_id is null)
$$;
create or replace function public.utente_cas_ruolo(p_ruolo text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.utenti u
                 where lower(u.email) = lower(auth.jwt() ->> 'email') and u.comunita_id is null and u.ruolo = p_ruolo)
$$;
grant execute on function public.utente_cas_metis() to authenticated;
grant execute on function public.utente_cas_ruolo(text) to authenticated;

-- 2. Note sulle segnalazioni di manutenzione (storico, al posto del campo unico note_manutentore)
create table if not exists public.manutenzioni_note (
  id uuid primary key default gen_random_uuid(),
  manutenzione_id uuid not null references public.manutenzioni_cas(id) on delete cascade,
  autore_email text,
  autore_nome text,
  testo text not null,
  created_at timestamptz not null default now()
);
create index if not exists manutenzioni_note_man_idx on public.manutenzioni_note(manutenzione_id);
-- le note già scritte nel vecchio campo diventano la prima nota dello storico
insert into public.manutenzioni_note (manutenzione_id, autore_email, autore_nome, testo, created_at)
select m.id, 'm.ceccaroli@coopmetis.com', 'Max', m.note_manutentore, coalesce(m.updated_at, m.created_at)
from public.manutenzioni_cas m
where coalesce(trim(m.note_manutentore), '') <> ''
  and not exists (select 1 from public.manutenzioni_note n where n.manutenzione_id = m.id);

-- 3. Scadenze di sicurezza per struttura (estintori, cassetta pronto soccorso, caldaia...)
create table if not exists public.sicurezza_controlli (
  id uuid primary key default gen_random_uuid(),
  struttura_id uuid not null references public.strutture_cas(id) on delete cascade,
  voce text not null,
  periodicita_mesi integer,
  ultimo_controllo date,
  prossima_scadenza date,
  note text,
  foto_url text,
  aggiornato_da text,
  aggiornato_da_nome text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists sicurezza_controlli_str_idx on public.sicurezza_controlli(struttura_id);

-- voci di partenza per ogni struttura attiva, senza date e senza periodicità (le fissano Massimo e Max)
insert into public.sicurezza_controlli (struttura_id, voce)
select s.id, v.voce
from public.strutture_cas s
cross join (values ('Estintori'), ('Cassetta pronto soccorso'), ('Caldaia'), ('Manutenzione caldaia')) v(voce)
where s.attiva is true
  and not exists (select 1 from public.sicurezza_controlli c where c.struttura_id = s.id and c.voce = v.voce);

-- 4. Lavori per struttura
create table if not exists public.lavori_cas (
  id uuid primary key default gen_random_uuid(),
  struttura_id uuid references public.strutture_cas(id) on delete set null,
  titolo text not null,
  descrizione text,
  stato text not null default 'Programmato' check (stato in ('Programmato','In corso','Concluso')),
  data_prevista date,
  data_conclusione date,
  manutenzione_id uuid references public.manutenzioni_cas(id) on delete set null,
  creato_da text,
  creato_da_nome text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists lavori_cas_str_idx on public.lavori_cas(struttura_id);

-- 5. Segnalazioni inviate da Max ai responsabili delle strutture
create table if not exists public.segnalazioni_manutentore (
  id uuid primary key default gen_random_uuid(),
  struttura_id uuid references public.strutture_cas(id) on delete set null,
  nota text not null,
  destinatari text[] not null default '{}',
  destinatari_nomi text[] not null default '{}',
  foto_urls text[] not null default '{}',
  autore_email text,
  autore_nome text,
  created_at timestamptz not null default now()
);
create index if not exists segnalazioni_manutentore_str_idx on public.segnalazioni_manutentore(struttura_id);

-- Regole di accesso
alter table public.manutenzioni_note enable row level security;
alter table public.sicurezza_controlli enable row level security;
alter table public.lavori_cas enable row level security;
alter table public.segnalazioni_manutentore enable row level security;

-- Note: leggono e scrivono tutti gli utenti CAS; cancella chi l'ha scritta o il coordinatore
create policy manutenzioni_note_lettura on public.manutenzioni_note for select to authenticated using (public.utente_cas_metis());
create policy manutenzioni_note_inserimento on public.manutenzioni_note for insert to authenticated
  with check (public.utente_cas_metis() and lower(autore_email) = lower(auth.jwt() ->> 'email'));
create policy manutenzioni_note_cancellazione on public.manutenzioni_note for delete to authenticated
  using (lower(autore_email) = lower(auth.jwt() ->> 'email') or public.utente_cas_ruolo('Coordinatore'));

-- Sicurezza e lavori: leggono tutti gli utenti CAS; scrivono il manutentore e il coordinatore
create policy sicurezza_lettura on public.sicurezza_controlli for select to authenticated using (public.utente_cas_metis());
create policy sicurezza_scrittura on public.sicurezza_controlli for all to authenticated
  using (public.utente_cas_ruolo('Manutentore') or public.utente_cas_ruolo('Coordinatore'))
  with check (public.utente_cas_ruolo('Manutentore') or public.utente_cas_ruolo('Coordinatore'));

create policy lavori_lettura on public.lavori_cas for select to authenticated using (public.utente_cas_metis());
create policy lavori_scrittura on public.lavori_cas for all to authenticated
  using (public.utente_cas_ruolo('Manutentore') or public.utente_cas_ruolo('Coordinatore'))
  with check (public.utente_cas_ruolo('Manutentore') or public.utente_cas_ruolo('Coordinatore'));

-- Segnalazioni del manutentore: leggono tutti gli utenti CAS; scrive il manutentore (e il coordinatore)
create policy segn_man_lettura on public.segnalazioni_manutentore for select to authenticated using (public.utente_cas_metis());
create policy segn_man_inserimento on public.segnalazioni_manutentore for insert to authenticated
  with check ((public.utente_cas_ruolo('Manutentore') or public.utente_cas_ruolo('Coordinatore'))
              and lower(autore_email) = lower(auth.jwt() ->> 'email'));
create policy segn_man_cancellazione on public.segnalazioni_manutentore for delete to authenticated
  using (public.utente_cas_ruolo('Coordinatore'));

grant select, insert, delete on public.manutenzioni_note to authenticated;
grant select, insert, update, delete on public.sicurezza_controlli to authenticated;
grant select, insert, update, delete on public.lavori_cas to authenticated;
grant select, insert, delete on public.segnalazioni_manutentore to authenticated;

-- Registro attività sulle nuove tabelle
do $$
declare t text;
begin
  foreach t in array array['manutenzioni_note','sicurezza_controlli','lavori_cas','segnalazioni_manutentore']
  loop
    execute format('drop trigger if exists registro_attivita_trg on public.%I', t);
    execute format('create trigger registro_attivita_trg after insert or update or delete on public.%I
                    for each row execute function public.registra_modifica()', t);
  end loop;
end $$;
