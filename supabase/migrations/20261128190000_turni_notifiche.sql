-- Avviso "Cambio turno / Cambio turni" (28/11/2026, decisione di Massimo).
-- Ogni modifica a mano ai turni (turni_cas) e alla reperibilità (reperibilita_cas) finisce in una coda.
-- La funzione Edge turni-notifiche, chiamata ogni 15 minuti, manda UNA mail a tutti (educatori@coopmetis.com)
-- quando dall'ultima modifica sono passati almeno 30 minuti; solo per i mesi pubblicati.
-- I giorni scritti dall'approvazione di ferie/permessi (origine = 'ferie') non entrano in coda:
-- per quelli parte subito la mail "Ferie approvate" / "Permesso concesso" dal frontend.

alter table public.turni_cas add column if not exists origine text;

create table if not exists public.turni_modifiche_coda (
  id bigserial primary key,
  creato_il timestamptz not null default now(),
  genere text not null check (genere in ('turno','reperibilita')),
  data date not null,
  operatore_email text,
  operatore_nome text,
  prima text,
  dopo text,
  autore_email text,
  gestita_il timestamptz
);
create index if not exists turni_modifiche_coda_aperte on public.turni_modifiche_coda (creato_il) where gestita_il is null;

alter table public.turni_modifiche_coda enable row level security;
-- Nessuna policy: la coda la legge e la scrive solo il database (trigger) e la funzione Edge (service role).

create or replace function public.turno_etichetta(p_tipo text, p_inizio time, p_fine time)
returns text language sql immutable as $$
  select case
    when p_tipo is null then null
    when p_inizio is not null then p_tipo || ' ' || to_char(p_inizio,'HH24:MI') || coalesce('-' || to_char(p_fine,'HH24:MI'), '')
    else p_tipo end
$$;

create or replace function public.accoda_modifica_turno()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_prima text; v_dopo text; v_data date; v_email text; v_nome text;
begin
  if tg_op in ('INSERT','UPDATE') and coalesce(new.origine,'') = 'ferie' then return null; end if;
  -- (una cancellazione a mano di un giorno di ferie è invece un cambio vero e va comunicata)
  if tg_op in ('UPDATE','DELETE') then v_prima := turno_etichetta(old.tipo, old.ora_inizio, old.ora_fine); end if;
  if tg_op in ('INSERT','UPDATE') then v_dopo := turno_etichetta(new.tipo, new.ora_inizio, new.ora_fine); end if;
  if v_prima is not distinct from v_dopo then return null; end if;
  if tg_op = 'DELETE' then v_data := old.data; v_email := old.operatore_email; v_nome := old.operatore_nome;
  else v_data := new.data; v_email := new.operatore_email; v_nome := new.operatore_nome; end if;
  insert into turni_modifiche_coda (genere, data, operatore_email, operatore_nome, prima, dopo, autore_email)
  values ('turno', v_data, v_email, v_nome, v_prima, v_dopo, email_corrente());
  return null;
end $$;

drop trigger if exists accoda_modifica_turno_trg on public.turni_cas;
create trigger accoda_modifica_turno_trg after insert or update or delete on public.turni_cas
  for each row execute function public.accoda_modifica_turno();

create or replace function public.accoda_modifica_reperibilita()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_prima text; v_dopo text; v_data date;
begin
  if tg_op in ('UPDATE','DELETE') then v_prima := old.operatore_nome; end if;
  if tg_op in ('INSERT','UPDATE') then v_dopo := new.operatore_nome; end if;
  if v_prima is not distinct from v_dopo then return null; end if;
  v_data := case when tg_op = 'DELETE' then old.data else new.data end;
  insert into turni_modifiche_coda (genere, data, prima, dopo, autore_email)
  values ('reperibilita', v_data, v_prima, v_dopo, email_corrente());
  return null;
end $$;

drop trigger if exists accoda_modifica_reperibilita_trg on public.reperibilita_cas;
create trigger accoda_modifica_reperibilita_trg after insert or update or delete on public.reperibilita_cas
  for each row execute function public.accoda_modifica_reperibilita();

-- Chiave del job (Vault) e job ogni 15 minuti.
select vault.create_secret(encode(extensions.gen_random_bytes(24), 'hex'), 'cron_turni_notifiche',
  'Chiave del job turni-notifiche (pg_cron -> funzione Edge)')
where not exists (select 1 from vault.secrets where name = 'cron_turni_notifiche');

select cron.schedule('turni-notifiche', '*/15 * * * *', $cron$
  select net.http_post(
    url := 'https://nvwqykhosumrjkdlejtb.supabase.co/functions/v1/turni-notifiche',
    headers := jsonb_build_object('Content-Type','application/json',
      'Authorization','Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'cron_turni_notifiche')),
    body := '{}'::jsonb, timeout_milliseconds := 60000);
$cron$);
