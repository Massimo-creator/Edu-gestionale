-- Segnalazioni di manutenzione: chi ha fatto la segnalazione può eliminarla
-- (per esempio un doppione), e il coordinatore può eliminarle tutte.
drop policy if exists manutenzioni_elimina_autore_o_coordinatore on public.manutenzioni_cas;
create policy manutenzioni_elimina_autore_o_coordinatore on public.manutenzioni_cas
  for delete to authenticated
  using (
    lower(segnalato_da) = lower(auth.jwt() ->> 'email')
    or exists (
      select 1 from public.utenti u
      where lower(u.email) = lower(auth.jwt() ->> 'email')
        and u.ruolo = 'Coordinatore'
        and u.comunita_id is null
    )
  );
