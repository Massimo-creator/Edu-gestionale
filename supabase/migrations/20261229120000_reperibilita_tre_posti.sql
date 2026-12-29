-- Tre reperibili per giorno (29/12/2026, richiesta di Massimo): la colonna "posto" (1, 2, 3) distingue le tre righe dei Turni.
-- Le reperibilità già inserite restano al posto 1.
alter table public.reperibilita_cas add column if not exists posto smallint not null default 1;
alter table public.reperibilita_cas drop constraint if exists reperibilita_cas_posto_check;
alter table public.reperibilita_cas add constraint reperibilita_cas_posto_check check (posto between 1 and 3);
alter table public.reperibilita_cas drop constraint if exists reperibilita_cas_data_key;
alter table public.reperibilita_cas drop constraint if exists reperibilita_cas_data_posto_key;
alter table public.reperibilita_cas add constraint reperibilita_cas_data_posto_key unique (data, posto);

-- La coda dell'avviso "Cambio turni" riceve anche il posto (in operatore_nome, che per la reperibilità era vuoto).
create or replace function public.accoda_modifica_reperibilita()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_prima text; v_dopo text; v_data date; v_posto text;
begin
  if tg_op in ('UPDATE','DELETE') then v_prima := old.operatore_nome; end if;
  if tg_op in ('INSERT','UPDATE') then v_dopo := new.operatore_nome; end if;
  if v_prima is not distinct from v_dopo then return null; end if;
  if tg_op = 'DELETE' then v_data := old.data; v_posto := old.posto::text;
  else v_data := new.data; v_posto := new.posto::text; end if;
  insert into turni_modifiche_coda (genere, data, operatore_nome, prima, dopo, autore_email)
  values ('reperibilita', v_data, v_posto, v_prima, v_dopo, email_corrente());
  return null;
end $$;

notify pgrst, 'reload schema';
