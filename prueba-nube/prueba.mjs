// Prueba de factibilidad: ¿los sitios aceptan conexiones desde la nube de GitHub?
// Solo abre las páginas públicas de ingreso. No usa claves ni datos de clientes.
import { chromium } from 'playwright';
import fs from 'node:fs';

const SITIOS = [
  ['ARCA - ingreso', 'https://auth.afip.gob.ar/contribuyente_/login.xhtml'],
  ['ARCA - portal', 'https://portalcf.cloud.afip.gob.ar/portal/app/'],
  ['ARCA - apócrifos', 'https://servicioscf.afip.gob.ar/Facturacion/facturasApocrifas/default.aspx'],
  ['ATP Chaco - web', 'https://atp.chaco.gob.ar/'],
  ['ATP Chaco - contribuyente', 'https://atp.ecom.com.ar/ATPWeb/servlet/iniciocontribuyente'],
  ['NBCH - autogestión', 'https://nbch.com.ar/autogestion-web/'],
];
const SENALES = /captcha|recaptcha|hcaptcha|turnstile|cf-challenge|access denied|acceso denegado|forbidden|bloquead|unusual traffic/i;

fs.mkdirSync('capturas', { recursive: true });
const nav = await chromium.launch();
const ctx = await nav.newContext({ locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires' });
const filas = [];
for (const [nombre, url] of SITIOS) {
  const p = await ctx.newPage();
  const t0 = Date.now();
  let estado = '-', titulo = '-', alerta = '', campos = 0, error = '';
  try {
    const r = await p.goto(url, { waitUntil: 'domcontentloaded', timeout: 60000 });
    await p.waitForTimeout(4000);
    estado = r ? r.status() : '-';
    titulo = (await p.title()).slice(0, 60);
    const html = await p.content();
    const m = html.match(SENALES);
    alerta = m ? m[0] : '';
    campos = await p.locator('input:visible').count();
    await p.screenshot({ path: `capturas/${nombre.replace(/[^a-z0-9]+/gi, '_')}.png`, fullPage: false });
  } catch (e) { error = String(e.message).split('\n')[0].slice(0, 120); }
  filas.push({ nombre, estado, segundos: ((Date.now() - t0) / 1000).toFixed(1), titulo, campos, alerta, error });
  await p.close();
}
await nav.close();
let md = '| Sitio | HTTP | Seg. | Título | Campos visibles | Señal de bloqueo | Error |\n|---|---|---|---|---|---|---|\n';
for (const f of filas) md += `| ${f.nombre} | ${f.estado} | ${f.segundos} | ${f.titulo} | ${f.campos} | ${f.alerta || 'ninguna'} | ${f.error} |\n`;
console.log(md);
if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, '## Prueba de acceso desde la nube\n\n' + md);
fs.writeFileSync('capturas/resultado.json', JSON.stringify(filas, null, 2));
