import { createClient } from "npm:@supabase/supabase-js@2";
import PostalMime from "npm:postal-mime@2.4.3";

// Avviso PEC dell'Anagrafe di Misano (29/12/2026). Chiamata ogni 15 minuti dal job pianificato (pg_cron).
// Legge la casella profughi.metis@pec.it in SOLA LETTURA (EXAMINE + BODY.PEEK) e, per ogni PEC che arriva da
// demograficimisano@legalmail.it, manda a Massimo una mail con oggetto, testo e allegati. Una PEC per giro.
// È separata da pec-imap: un errore qui non tocca la lettura dei decreti. Il cursore è in pec_stato, riga "anagrafe:<casella>"
// (ultimo_uid = ultima PEC inoltrata, uidvalidity = tentativi falliti sulla prossima).

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const CASELLA = Deno.env.get("PEC_PROFUGHI_USER") ?? "profughi.metis@pec.it";
const PASSWORD = Deno.env.get("PEC_PROFUGHI_PASSWORD") ?? "";
const CERCA = "demograficimisano";
const DA = "16-Dec-2026";
const AVVISO_A = "m.andreoni@coopmetis.com";
const MAX_BYTE = 8 * 1024 * 1024;
const CHIAVE = `anagrafe:${CASELLA}`;

const supabase = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
const enc = new TextEncoder();
const lat = new TextDecoder("latin1");
// "latin1" qui è windows-1252: tabella per tornare ai byte originali senza perdere le accentate.
const INVERSO = new Map<number, number>();
for (let b = 0; b < 256; b++) INVERSO.set(lat.decode(Uint8Array.of(b)).charCodeAt(0), b);

function risposta(corpo: unknown, stato = 200): Response {
  return new Response(JSON.stringify(corpo), { status: stato, headers: { "Content-Type": "application/json" } });
}
function esc(s: string): string {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

// Connessione IMAP minima: ogni comando restituisce i byte della risposta.
class Imap {
  private n = 0;
  private scadenza = Date.now() + 50000;
  private constructor(private c: Deno.TlsConn) {}
  static async apri(): Promise<Imap> {
    const i = new Imap(await Deno.connectTls({ hostname: "imaps.pec.aruba.it", port: 993 }));
    await i.c.read(new Uint8Array(4096));
    return i;
  }
  async comando(testo: string): Promise<string> {
    const tag = `x${++this.n}`;
    const dati = enc.encode(`${tag} ${testo}\r\n`);
    for (let o = 0; o < dati.length;) o += await this.c.write(dati.subarray(o));
    const pezzi: string[] = [];
    let coda = "";
    const p = new Uint8Array(131072);
    const fine = new RegExp(`(?:^|\\r\\n)${tag} (OK|NO|BAD)[^\\r\\n]*\\r\\n$`);
    while (true) {
      if (Date.now() > this.scadenza) throw new Error("tempo scaduto");
      const letti = await this.c.read(p);
      if (letti === null) throw new Error("connessione chiusa");
      const s = lat.decode(p.subarray(0, letti));
      pezzi.push(s);
      coda = (coda + s).slice(-600);
      const m = coda.match(fine);
      if (m) {
        if (m[1] !== "OK") throw new Error(`IMAP: comando ${testo.split(" ")[0]} rifiutato`);
        return pezzi.join("");
      }
    }
  }
  chiudi() { try { this.c.close(); } catch { /* */ } }
}
const citato = (s: string) => '"' + s.replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"';

// Il contenuto di un letterale {N} della risposta, come byte.
function letterale(r: string): Uint8Array {
  const m = r.match(/\{(\d+)\}\r\n/);
  if (!m) return new Uint8Array(0);
  const da = m.index! + m[0].length;
  const testo = r.slice(da, da + Number(m[1]));
  const out = new Uint8Array(testo.length);
  for (let i = 0; i < testo.length; i++) out[i] = INVERSO.get(testo.charCodeAt(i)) ?? 63;
  return out;
}

Deno.serve(async (req: Request) => {
  const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: valida, error: errChiave } = await supabase.rpc("verifica_chiave_cron", { p_nome: "pec_anagrafe", p_valore: token });
  if (errChiave) return risposta({ status: "errore", errore: `controllo chiave non riuscito: ${errChiave.message}` }, 500);
  if (valida !== true) return new Response("Unauthorized", { status: 401 });
  if (!PASSWORD) return risposta({ status: "errore", errore: "password della casella PEC non impostata" }, 500);

  // prova=1: elenca le PEC trovate, senza inviare e senza spostare il cursore.
  const prova = new URL(req.url).searchParams.get("prova") === "1";
  const { data: st, error: errSt } = await supabase.from("pec_stato").select("uidvalidity, ultimo_uid").eq("casella", CHIAVE).maybeSingle();
  if (errSt) return risposta({ status: "errore", errore: errSt.message }, 500);
  const ultimo = Number(st?.ultimo_uid ?? 0);
  const tentativi = Number(st?.uidvalidity ?? 0);
  const salva = async (uid: number, tent: number) => {
    const { error } = await supabase.from("pec_stato").upsert({ casella: CHIAVE, ultimo_uid: uid, uidvalidity: tent, aggiornato: new Date().toISOString() });
    if (error) throw new Error(error.message);
  };

  let imap: Imap | null = null;
  try {
    imap = await Imap.apri();
    await imap.comando(`LOGIN ${citato(CASELLA)} ${citato(PASSWORD)}`);
    await imap.comando("EXAMINE INBOX");
    const trovate = await imap.comando(`UID SEARCH SINCE ${DA} FROM "${CERCA}"`);
    const uids = (trovate.match(/\* SEARCH([ \d]*)/)?.[1] ?? "").trim().split(/\s+/).filter(Boolean).map(Number).sort((a, b) => a - b);

    if (prova) {
      const elenco = [];
      for (const uid of uids) {
        const r = await imap.comando(`UID FETCH ${uid} (RFC822.SIZE BODY.PEEK[HEADER.FIELDS (SUBJECT DATE FROM)])`);
        const h = await PostalMime.parse(letterale(r));
        elenco.push({ uid, byte: Number(r.match(/RFC822\.SIZE (\d+)/)?.[1] ?? 0), oggetto: h.subject, data: h.date, da: h.from?.name });
      }
      return risposta({ status: "ok", prova: true, cursore: ultimo, elenco });
    }

    const nuove = uids.filter((u) => u > ultimo);
    if (!nuove.length) {
      await supabase.rpc("registra_automazione", { p_nome: "pec-anagrafe", p_esito: "ok", p_messaggio: "nessuna nuova", p_evento: false });
      return risposta({ status: "ok", inviate: 0 });
    }
    const uid = nuove[0];
    const r0 = await imap.comando(`UID FETCH ${uid} (RFC822.SIZE BODY.PEEK[HEADER.FIELDS (SUBJECT DATE FROM)])`);
    const testata = await PostalMime.parse(letterale(r0));
    const byte = Number(r0.match(/RFC822\.SIZE (\d+)/)?.[1] ?? 0);
    // Troppo pesante, o fallita già 2 volte: parte solo l'avviso, senza testo né allegati.
    const soloAvviso = byte > MAX_BYTE || tentativi >= 2;
    await salva(ultimo, tentativi + 1);

    let oggetto = (testata.subject ?? "").replace(/^POSTA CERTIFICATA:\s*/i, "").trim() || "(senza oggetto)";
    let testo = "";
    const allegati: { filename: string; content: string }[] = [];
    if (!soloAvviso) {
      const busta = await PostalMime.parse(letterale(await imap.comando(`UID FETCH ${uid} (BODY.PEEK[])`)), { forceRfc822Attachments: true });
      const interno = busta.attachments.find((a) => a.mimeType === "message/rfc822" || /postacert\.eml$/i.test(a.filename ?? ""));
      const msg = interno ? await PostalMime.parse(interno.content as ArrayBuffer, { attachmentEncoding: "base64" }) : await PostalMime.parse("");
      if (msg.subject) oggetto = msg.subject.trim();
      testo = (msg.text ?? (msg.html ?? "").replace(/<(style|script)[\s\S]*?<\/\1>/gi, "").replace(/<br\s*\/?>|<\/p>|<\/div>/gi, "\n").replace(/<[^>]+>/g, "").replace(/&nbsp;/g, " ")).trim().slice(0, 8000);
      for (const a of msg.attachments) if (a.filename && typeof a.content === "string") allegati.push({ filename: a.filename, content: a.content });
      if (!interno) testo = "Il messaggio originale non è stato trovato nella busta: aprire la PEC dalla casella.";
    }
    imap.chiudi();

    const quando = testata.date ? new Date(testata.date).toLocaleString("it-IT", { timeZone: "Europe/Rome", dateStyle: "short", timeStyle: "short" }) : "-";
    const html = `<div style="font-family:Arial,sans-serif;font-size:15px;line-height:1.5;">` +
      `<p>È arrivata una PEC dall'Anagrafe di Misano nella casella ${esc(CASELLA)}.</p>` +
      `<p><b>Oggetto:</b> ${esc(oggetto)}<br><b>Arrivata:</b> ${esc(quando)}<br><b>Allegati:</b> ${esc(allegati.map((a) => a.filename).join(", ") || "nessuno riportato")}</p>` +
      (soloAvviso ? `<p>Testo e allegati non riportati (PEC di ${(byte / 1048576).toFixed(1)} MB o lettura non riuscita): va aperta dalla casella.</p>` : `<hr><p style="white-space:pre-wrap;">${esc(testo || "(senza testo)")}</p>`) +
      `</div>`;
    const { error: errInvio } = await supabase.functions.invoke("send-email", {
      body: { to: AVVISO_A, subject: `PEC Anagrafe Misano: ${oggetto}`.slice(0, 180), html, attachments: allegati },
    });
    if (errInvio) throw new Error(`invio non riuscito: ${errInvio.message}`);
    await salva(uid, 0);
    await supabase.rpc("registra_automazione", { p_nome: "pec-anagrafe", p_esito: "ok", p_messaggio: `inoltrata UID ${uid}`, p_evento: true });
    return risposta({ status: "ok", inviate: 1, uid, oggetto, allegati: allegati.map((a) => a.filename), restanti: nuove.length - 1 });
  } catch (e) {
    const errore = String((e as Error)?.message ?? e);
    await supabase.rpc("registra_automazione", { p_nome: "pec-anagrafe", p_esito: "errore", p_messaggio: errore });
    return risposta({ status: "errore", errore }, 500);
  } finally {
    imap?.chiudi();
  }
});
