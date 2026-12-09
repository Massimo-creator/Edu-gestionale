-- Segnalazioni di manutenzione: regole di accesso nel database.
-- Prima: tutto permesso a tutti, anche a chi non aveva fatto l'accesso (anon).
-- Ora: leggono, inseriscono e aggiornano solo gli utenti CAS di Metis con accesso fatto;
-- cancella solo chi ha fatto la segnalazione oppure il coordinatore.
drop policy if exists anon_all on public.manutenzioni_cas;
drop policy if exists authenticated_all on public.manutenzioni_cas;

create policy manutenzioni_lettura on public.manutenzioni_cas
  for select to authenticated
  using (exists (select 1 from public.utenti u
                 where lower(u.email) = lower(auth.jwt() ->> 'email') and u.comunita_id is null));

create policy manutenzioni_inserimento on public.manutenzioni_cas
  for insert to authenticated
  with check (exists (select 1 from public.utenti u
                      where lower(u.email) = lower(auth.jwt() ->> 'email') and u.comunita_id is null));

create policy manutenzioni_aggiornamento on public.manutenzioni_cas
  for update to authenticated
  using (exists (select 1 from public.utenti u
                 where lower(u.email) = lower(auth.jwt() ->> 'email') and u.comunita_id is null))
  with check (exists (select 1 from public.utenti u
                      where lower(u.email) = lower(auth.jwt() ->> 'email') and u.comunita_id is null));

create policy manutenzioni_cancellazione on public.manutenzioni_cas
  for delete to authenticated
  using (
    lower(segnalato_da) = lower(auth.jwt() ->> 'email')
    or exists (select 1 from public.utenti u
               where lower(u.email) = lower(auth.jwt() ->> 'email')
                 and u.ruolo = 'Coordinatore' and u.comunita_id is null)
  );
