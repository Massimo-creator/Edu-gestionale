-- Reperibilità a due fasce (28/11/2026): due posti per giorno, ognuno con operatore e orario.
alter table public.reperibilita_cas add column if not exists fascia smallint not null default 1 check (fascia in (1,2));
alter table public.reperibilita_cas add column if not exists ora_inizio time;
alter table public.reperibilita_cas add column if not exists ora_fine time;
alter table public.reperibilita_cas drop constraint if exists reperibilita_cas_data_key;
alter table public.reperibilita_cas drop constraint if exists reperibilita_cas_data_fascia_key;
alter table public.reperibilita_cas add constraint reperibilita_cas_data_fascia_key unique (data, fascia);
