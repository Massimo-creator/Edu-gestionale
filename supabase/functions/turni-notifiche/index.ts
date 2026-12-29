import { createClient } from "npm:@supabase/supabase-js@2";

// Avviso "Cambio turno / Cambio turni" (28/11/2026). Chiamata ogni 15 minuti dal job pianificato (pg_cron).
// Legge la coda turni_modifiche_coda (riempita dai trigger su turni_cas e reperibilita_cas) e, se dall'ultima
// modifica sono passati almeno 30 minuti, manda UNA mail a tutti con le modifiche, solo per i mesi pubblicati.
// Per ogni giorno conta solo com'era prima della prima modifica e com'è dopo l'ultima: se torna uguale, niente.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const NOME_CHIAVE = "turni_notifiche";
const DESTINATARI = ["educatori@coopmetis.com"];
const ATTESA_MINUTI = 30;

const supabase = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);

type Voce = {
  id: number; creato_il: string; genere: "turno" | "reperibilita"; data: string;
  operatore_email: string | null; operatore_nome: string | null; prima: string | null; dopo: string | null; autore_email: string | null;
};

function risposta(corpo: unknown, stato = 200): Response {
  return new Response(JSON.stringify(corpo), { status: stato, headers: { "Content-Type": "application/json" } });
}
function esc(s: string): string {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}
const GIORNI = ["domenica", "lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato"];
const MESI = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"];
function ggmm(d: string): string { const [, m, g] = d.split("-"); return `${g}/${m}`; }
function giornoSett(d: string): string { return GIORNI[new Date(d + "T12:00:00Z").getUTCDay()]; }
function giornoDopo(d: string): string { const x = new Date(d + "T12:00:00Z"); x.setUTCDate(x.getUTCDate() + 1); return x.toISOString().slice(0, 10); }
function cambio(prima: string | null, dopo: string | null): string {
  if (prima && dopo) return `da ${prima} a ${dopo}`;
  if (dopo) return dopo;
  return `turno tolto (era ${prima ?? "?"})`;
}

async function invia(to: string[], subject: string, html: string): Promise<boolean> {
  try {
    const res = await fetch(`${SUPABASE_URL}/functions/v1/send-email`, {
      method: "POST",
      headers: { Authorization: `Bearer ${SERVICE_ROLE_KEY}`, apikey: SERVICE_ROLE_KEY, "Content-Type": "application/json" },
      body: JSON.stringify({ to, subject, html }),
    });
    return res.ok;
  } catch (_e) {
    return false;
  }
}

Deno.serve(async (req: Request) => {
  const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: valida, error: errChiave } = await supabase.rpc("verifica_chiave_cron", { p_nome: NOME_CHIAVE, p_valore: token });
  if (errChiave) return risposta({ status: "errore", errore: `controllo chiave non riuscito: ${errChiave.message}` }, 500);
  if (valida !== true) return new Response("Unauthorized", { status: 401 });

  // prova=1: non invia e non segna niente, restituisce la mail che partirebbe (anche senza aspettare i 30 minuti).
  const prova = new URL(req.url).searchParams.get("prova") === "1";

  const { data: coda, error } = await supabase.from("turni_modifiche_coda")
    .select("*").is("gestita_il", null).order("creato_il").order("id");
  if (error) return risposta({ status: "errore", errore: error.message }, 500);
  const voci = (coda ?? []) as Voce[];
  if (!voci.length) return risposta({ status: "ok", inviate: 0, motivo: "nessuna modifica" });

  const ultima = new Date(voci[voci.length - 1].creato_il).getTime();
  const attesa = Date.now() - ultima < ATTESA_MINUTI * 60_000;
  if (attesa && !prova) return risposta({ status: "ok", inviate: 0, motivo: `ultima modifica da meno di ${ATTESA_MINUTI} minuti` });

  // Mesi pubblicati
  const { data: pub, error: errPub } = await supabase.from("turni_pubblicazioni").select("anno, mese, pubblicato");
  if (errPub) return risposta({ status: "errore", errore: errPub.message }, 500);
  const pubblicati = new Set((pub ?? []).filter((p) => p.pubblicato).map((p) => `${p.anno}-${p.mese}`));
  const mesePubblicato = (d: string) => { const [a, m] = d.split("-"); return pubblicati.has(`${Number(a)}-${Number(m)}`); };

  // Stato iniziale e finale per ogni giorno (operatore + data, oppure reperibilità + posto 1-3 + data)
  const perCella = new Map<string, { genere: Voce["genere"]; data: string; nome: string; prima: string | null; dopo: string | null }>();
  const autori = new Set<string>();
  for (const v of voci) {
    if (!mesePubblicato(v.data)) continue;
    const chiave = v.genere === "turno" ? `t|${v.operatore_email}|${v.data}` : `r|${v.operatore_nome ?? "1"}|${v.data}`;
    const c = perCella.get(chiave);
    if (c) { c.dopo = v.dopo; if (v.operatore_nome) c.nome = v.operatore_nome; }
    else perCella.set(chiave, { genere: v.genere, data: v.data, nome: v.operatore_nome ?? "", prima: v.prima, dopo: v.dopo });
    if (v.autore_email) autori.add(v.autore_email.toLowerCase());
  }
  const celle = [...perCella.values()].filter((c) => c.prima !== c.dopo);

  // Righe: giorni consecutivi con lo stesso cambio si uniscono (es. "15-17/12: Permesso")
  const ordina = (a: typeof celle[number], b: typeof celle[number]) => a.nome.localeCompare(b.nome) || a.data.localeCompare(b.data);
  const righe: { genere: string; testo: string; mese: string }[] = [];
  for (const genere of ["turno", "reperibilita"] as const) {
    const lista = celle.filter((c) => c.genere === genere).sort(ordina);
    let i = 0;
    while (i < lista.length) {
      const primo = lista[i];
      let j = i;
      while (j + 1 < lista.length && lista[j + 1].nome === primo.nome && lista[j + 1].prima === primo.prima &&
        lista[j + 1].dopo === primo.dopo && lista[j + 1].data === giornoDopo(lista[j].data)) j++;
      const ultimo = lista[j];
      const quando = i === j ? `${giornoSett(primo.data)} ${ggmm(primo.data)}` : `dal ${ggmm(primo.data)} al ${ggmm(ultimo.data)}`;
      const testo = genere === "turno"
        ? `<b>${esc(primo.nome)}</b>, ${quando}: ${esc(cambio(primo.prima, primo.dopo))}`
        : `<b>Reperibilità${primo.nome ? " " + esc(primo.nome) : ""}</b> ${quando}: ${esc(primo.prima && primo.dopo ? `da ${primo.prima} a ${primo.dopo}` : primo.dopo ?? `tolta (era ${primo.prima})`)}`;
      righe.push({ genere, testo, mese: primo.data.slice(0, 7) });
      i = j + 1;
    }
  }

  const ids = voci.map((v) => v.id);
  const segnaGestite = async () => {
    for (let k = 0; k < ids.length; k += 500) {
      await supabase.from("turni_modifiche_coda").update({ gestita_il: new Date().toISOString() }).in("id", ids.slice(k, k + 500));
    }
  };

  if (!righe.length) {
    if (!prova) await segnaGestite();
    return risposta({ status: "ok", inviate: 0, motivo: "nessun cambio effettivo nei mesi pubblicati", voci: ids.length });
  }

  // Chi ha fatto le modifiche
  let firma = "";
  if (autori.size) {
    const { data: ute } = await supabase.from("utenti").select("nome, email").in("email", [...autori]);
    const nomi = [...autori].map((e) => (ute ?? []).find((u) => String(u.email).toLowerCase() === e)?.nome || e);
    firma = `<p style="color:#64748b;font-size:13px;">Modifiche fatte da ${esc(nomi.join(", "))}.</p>`;
  }
  const mesi = [...new Set(righe.map((r) => r.mese))].sort()
    .map((m) => `${MESI[Number(m.slice(5)) - 1]} ${m.slice(0, 4)}`);
  const oggetto = righe.length === 1 ? "Cambio turno" : "Cambio turni";
  const html = `<div style="font-family:Arial,sans-serif;font-size:15px;line-height:1.5;">
<p>Sono stati modificati i turni di ${esc(mesi.join(" e "))}:</p>
<ul>${righe.map((r) => `<li>${r.testo}</li>`).join("")}</ul>
${firma}
<p>I turni aggiornati sono su <a href="https://approdocas.it">Approdo</a>.</p>
</div>`;

  if (prova) return risposta({ status: "ok", prova: true, inAttesa: attesa, a: DESTINATARI, oggetto, html });

  const ok = await invia(DESTINATARI, oggetto, html);
  if (!ok) return risposta({ status: "errore", errore: "invio non riuscito, si riprova al prossimo giro" }, 502);
  await segnaGestite();
  return risposta({ status: "ok", inviate: 1, righe: righe.length });
});
