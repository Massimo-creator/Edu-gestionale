// Etichetta di un allegato dell'avvocata, letta dal nome del file (26/12/2026).
// "Atto del Tribunale" solo se il nome, o l'esito letto dalla mail, lo dice davvero. Delega, ricevute di
// deposito, screening e nomi non riconosciuti sono "documento_avvocato": prima finivano tutti come
// "decreto_tribunale" e in chat sembrava che il giudice avesse già deciso.
export function etichettaAllegato(nomeFile: string, conEsito: boolean): string | null {
  const nome = nomeFile.toLowerCase();
  const pdf = /\.pdf$/.test(nome);
  if (pdf && /sicid/.test(nome)) return "sicid";
  if (pdf && /delega|\bprocura\b|screening|esito controlli|deposito|accettazione|patrocinio/.test(nome)) return "documento_avvocato";
  if (/udienz|audizion|fissazion|rinvio|convoc/.test(nome)) return "convocazione";
  if (pdf && /ricors/.test(nome)) return "ricorso";
  if (!pdf) return null;
  return conEsito || /decret|sentenz|ordinanz|sospensiv/.test(nome) ? "decreto_tribunale" : "documento_avvocato";
}
