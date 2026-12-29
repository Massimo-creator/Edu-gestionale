-- Avviso PEC dell'Anagrafe di Misano (29/12/2026): chiave del job (Vault) e job ogni 15 minuti.
select vault.create_secret(encode(extensions.gen_random_bytes(24), 'hex'), 'cron_pec_anagrafe',
  'Chiave del job pec-anagrafe (pg_cron -> funzione Edge)')
where not exists (select 1 from vault.secrets where name = 'cron_pec_anagrafe');

select cron.schedule('pec-anagrafe', '7,22,37,52 * * * *', $cron$
  select net.http_post(
    url := 'https://nvwqykhosumrjkdlejtb.supabase.co/functions/v1/pec-anagrafe',
    headers := jsonb_build_object('Content-Type','application/json',
      'Authorization','Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'cron_pec_anagrafe')),
    body := '{}'::jsonb, timeout_milliseconds := 60000);
$cron$);
-- Per fermarlo: select cron.unschedule('pec-anagrafe');
