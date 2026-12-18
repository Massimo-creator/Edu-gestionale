-- 18/12/2026: categorie "ricorso" e "sicid" per gli atti collegati alla scheda dell'ospite
-- (prima ricorsi e SICID dell'avv. Urbinati finivano come "decreto_tribunale").
alter table pec_atti drop constraint pec_atti_tipo_atto_check;
alter table pec_atti add constraint pec_atti_tipo_atto_check
  check (tipo_atto in ('decreto_commissione', 'decreto_tribunale', 'convocazione', 'annullamento', 'revoca', 'cessazione', 'ricorso', 'sicid'));
