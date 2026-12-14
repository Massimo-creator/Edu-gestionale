-- "Elimina" con archivio per segnalazioni, note, lavori e segnalazioni del manutentore.
-- La riga non si cancella: viene segnata con eliminato_il / eliminato_da e sparisce dalle viste.
-- Il registro attività (trigger già presenti) conserva chi l'ha eliminata e quando.
do $$
declare t text;
begin
  foreach t in array array['manutenzioni_cas','manutenzioni_note','lavori_cas','segnalazioni_manutentore']
  loop
    execute format('alter table public.%I add column if not exists eliminato_il timestamptz', t);
    execute format('alter table public.%I add column if not exists eliminato_da text', t);
  end loop;
end $$;

-- Note: può segnarle come eliminate chi le ha scritte o il coordinatore
drop policy if exists manutenzioni_note_aggiornamento on public.manutenzioni_note;
create policy manutenzioni_note_aggiornamento on public.manutenzioni_note for update to authenticated
  using (lower(autore_email) = lower(auth.jwt() ->> 'email') or public.utente_cas_ruolo('Coordinatore'))
  with check (lower(autore_email) = lower(auth.jwt() ->> 'email') or public.utente_cas_ruolo('Coordinatore'));
grant update on public.manutenzioni_note to authenticated;

-- Segnalazioni inviate dal manutentore: chi le ha inviate o il coordinatore
drop policy if exists segn_man_aggiornamento on public.segnalazioni_manutentore;
create policy segn_man_aggiornamento on public.segnalazioni_manutentore for update to authenticated
  using (lower(autore_email) = lower(auth.jwt() ->> 'email') or public.utente_cas_ruolo('Coordinatore'))
  with check (lower(autore_email) = lower(auth.jwt() ->> 'email') or public.utente_cas_ruolo('Coordinatore'));
grant update on public.segnalazioni_manutentore to authenticated;
-- manutenzioni_cas e lavori_cas: le regole di aggiornamento esistenti bastano
