-- 26/12/2026: categoria "documento_avvocato" per delega, ricevute di deposito, screening e altri PDF
-- dell'avv. Urbinati che non sono atti del Tribunale (prima finivano come "decreto_tribunale").
alter table pec_atti drop constraint pec_atti_tipo_atto_check;
alter table pec_atti add constraint pec_atti_tipo_atto_check
  check (tipo_atto in ('decreto_commissione', 'decreto_tribunale', 'convocazione', 'annullamento', 'revoca', 'cessazione', 'ricorso', 'sicid', 'documento_avvocato'));

-- Messaggio in chat: aggiunge il caso "documento_avvocato" a chat_da_pec, lasciando invariato il resto.
do $m$
declare
  def text := pg_get_functiondef('public.chat_da_pec'::regproc);
  segno text := $q$when 'revoca' then 'è arrivato un atto di revoca.'$q$;
begin
  if position('documento_avvocato' in def) > 0 then return; end if;
  if position(segno in def) = 0 then raise exception 'chat_da_pec diversa dal previsto'; end if;
  execute replace(def, segno, $q$when 'documento_avvocato' then 'è arrivato un documento dall''avvocata (non è un atto del Tribunale).'
      $q$ || segno);
end $m$;
