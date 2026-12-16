// Animationer mellan sparade vyer (paketets "animationer"). Samma räkning som app/Animation.swift (samma testfall i båda):
// delarnas flyttar interpoleras mellan vyerna, aldrig via sprängvyn, så rörelsen beror inte på vad som är dolt eller utfällt.
// Ren logik utan DOM.
import { lasVyer } from "./vykub.js";

const tal = (x, std, lo, hi) => (typeof x === "number" && isFinite(x) ? Math.min(hi, Math.max(lo, x)) : std);

/** Paketets animationer, med vyerna uppslagna: [{id, namn, steg: [{vy, sek}], paus, runt, kameraFast}]. Är vyn
 *  raderad används stegets egen kopia (vyn gäller före kopian, som i appen). Steg utan båda hoppas över; färre än två kvar = animationen visas inte. Äldre paket har inga animationer. */
export function lasAnimationer(paket, vyer) {
  const ut = [];
  for (const a of Array.isArray(paket?.animationer) ? paket.animationer : []) {
    if (!a || typeof a !== "object" || !Array.isArray(a.steg)) continue;
    const steg = [];
    for (const s of a.steg) {
      const vy = s && (vyer.find((v) => v.id === s.vy) || (s.kopia && lasVyer({ vyer: [{ ...s.kopia, id: s.vy }] })[0]));
      if (vy) steg.push({ vy, sek: tal(s.sek, 2, 0.1, 60) });
    }
    if (steg.length < 2) continue;
    ut.push({ id: String(a.id ?? ut.length), namn: typeof a.namn === "string" && a.namn ? a.namn : `Animation ${ut.length + 1}`,
      steg, paus: tal(a.paus, 0.5, 0, 30), runt: a.lage === "runt", kameraFast: a.kameraFast === true });
  }
  return ut;
}

export const mjuk = (x) => { const c = Math.min(1, Math.max(0, x)); return c * c * (3 - 2 * c); };

/** Läget vid tiden t (s): mellan steg fran och till, andelen u. Mjuk start och stopp gäller hela vägen mellan ändlägena;
 *  mellanliggande vyer passeras utan stopp. */
export function animLage(a, t) {
  const n = a.steg.length;
  const strackor = (a.runt ? a.steg : a.steg.slice(0, -1)).map((s) => s.sek);
  const T = strackor.reduce((x, y) => x + y, 0);
  const period = a.runt ? a.paus + T : 2 * (a.paus + T);
  const ph = t <= 0 ? 0 : t % period;
  let s;
  if (ph < a.paus) s = 0;
  else if (ph < a.paus + T) s = mjuk((ph - a.paus) / T) * T;
  else if (ph < 2 * a.paus + T) s = T;
  else s = (1 - mjuk((ph - 2 * a.paus - T) / T)) * T;
  for (let i = 0; i < strackor.length; i++) {
    const d = strackor[i];
    if (s <= d || i === strackor.length - 1) return { fran: i, till: (i + 1) % n, u: Math.min(1, Math.max(0, s / d)) };
    s -= d;
  }
  return { fran: 0, till: 0, u: 0 };
}

/** Flyttarna vid tiden t → Map(id → [x, y, z]); en del som saknas i en vy har flytten noll där. */
export function animFlytt(a, t) {
  const { fran, till, u } = animLage(a, t);
  const p = a.steg[fran].vy.flytt, q = a.steg[till].vy.flytt, ut = new Map(), noll = [0, 0, 0];
  for (const k of new Set([...p.keys(), ...q.keys()])) {
    const x = p.get(k) || noll, y = q.get(k) || noll;
    ut.set(k, x.map((v, i) => v + (y[i] - v) * u));
  }
  return ut;
}

const skiljer = (a, b) => Math.abs(a.yaw - b.yaw) > 1e-4 || Math.abs(a.pitch - b.pitch) > 1e-4 || Math.abs(a.dist - b.dist) > 1e-3
  || a.target.some((x, i) => Math.abs(x - b.target[i]) > 1e-3);

/** Har vyerna olika kamera? Annars lämnas kameran helt åt betraktaren. */
export const kameraRor = (a) => !a.kameraFast && a.steg.some((s) => skiljer(s.vy.kamera, a.steg[0].vy.kamera));

/** Kameran vid tiden t: {yaw, pitch, dist, target}, kortaste vägen runt. */
export function animKamera(a, t) {
  const { fran, till, u } = animLage(a, t);
  const p = a.steg[fran].vy.kamera, q = a.steg[till].vy.kamera;
  let dy = (q.yaw - p.yaw) % (2 * Math.PI);
  if (dy > Math.PI) dy -= 2 * Math.PI; else if (dy < -Math.PI) dy += 2 * Math.PI;
  return { yaw: p.yaw + dy * u, pitch: p.pitch + (q.pitch - p.pitch) * u, dist: p.dist * Math.pow(q.dist / p.dist, u),
    target: p.target.map((x, i) => x + (q.target[i] - x) * u) };
}

/** Kameran har ändrats av någon annan (betraktaren) sedan den sattes till k. */
export const kameraAndrad = (kamera, k) => kamera.orto != null || skiljer(kamera, k);
