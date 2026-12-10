// Vykuben (som i appen) och sparade vyer. Ren logik: kubens sidor som CSS-matriser för en kamera, och en sparad
// vy från appen (SceneKit-kamerans 4×4, kolumnvis, i modellens mm-ram) → visarens yaw/pitch/avstånd/mål.
import { cross, len, norm, sub } from "./vektor.js";

/** Kubens sidor med Z upp. r = textens höger, d = textens ned (sett utifrån), n = utåt. vy = standardvyn vid klick. */
export const SIDOR = [
  { vy: "Topp", text: "TOPP", r: [1, 0, 0], d: [0, -1, 0], n: [0, 0, 1] },
  { vy: "Botten", text: "BOTTEN", r: [1, 0, 0], d: [0, 1, 0], n: [0, 0, -1] },
  { vy: "+X", text: "HÖGER\n+X", r: [0, 1, 0], d: [0, 0, -1], n: [1, 0, 0] },
  { vy: "−X", text: "VÄNSTER\n−X", r: [0, -1, 0], d: [0, 0, -1], n: [-1, 0, 0] },
  { vy: "+Y", text: "BAK\n+Y", r: [-1, 0, 0], d: [0, 0, -1], n: [0, 1, 0] },
  { vy: "−Y", text: "FRAM\n−Y", r: [1, 0, 0], d: [0, 0, -1], n: [0, -1, 0] },
];

/** CSS matrix3d (kolumnvis) för en sida i en kub med kantlängden s px, sedd med kamerabasen b = {hoger, upp, bak}.
 *  Skärmen: x höger, y ned, z mot betraktaren. → {matris, syns} där syns = sidan vetter mot kameran. */
export function sidMatris(sida, b, s) {
  const skarm = (v) => [v[0] * b.hoger[0] + v[1] * b.hoger[1] + v[2] * b.hoger[2],
    -(v[0] * b.upp[0] + v[1] * b.upp[1] + v[2] * b.upp[2]),
    v[0] * b.bak[0] + v[1] * b.bak[1] + v[2] * b.bak[2]];
  const x = skarm(sida.r), y = skarm(sida.d), z = skarm(sida.n);
  const h = s / 2;
  const t = [z[0] * h, z[1] * h, z[2] * h];
  return {
    matris: [x[0], x[1], x[2], 0, y[0], y[1], y[2], 0, z[0], z[1], z[2], 0, t[0], t[1], t[2], 1],
    syns: z[2] > 1e-3,
  };
}

/** Sparad vy (appens kamera) → {yaw, pitch, dist, target} för visarens Kamera, eller null om den är trasig. */
export function kameraFranVy(vy) {
  const k = vy && vy.kamera, m = vy && vy.mal;
  if (!Array.isArray(k) || k.length !== 16 || !Array.isArray(m) || m.length !== 3) return null;
  if (![...k, ...m].every((x) => typeof x === "number" && isFinite(x))) return null;
  const pos = [k[12], k[13], k[14]];
  const d = sub(pos, m);
  const dist = len(d);
  if (!(dist > 1e-6)) return null;
  const bak = norm(d);
  const pitch = Math.asin(Math.max(-1, Math.min(1, bak[2])));
  let yaw;
  if (Math.abs(bak[2]) < 0.999) {
    yaw = Math.atan2(bak[1], bak[0]);
  } else {
    // rakt upp/ned: kamerans höger (första kolumnen) bestämmer vridningen, som i visaren (höger = (−sin yaw, cos yaw, 0))
    const hoger = [k[0], k[1], k[2]];
    yaw = Math.atan2(-hoger[0], hoger[1]);
    if (!isFinite(yaw) || len(cross(hoger, [0, 0, 1])) < 1e-6) yaw = -Math.PI / 2;
  }
  return { yaw, pitch, dist, target: [...m] };
}

/** Flyttarna i en sparad vy → Map(id → [x, y, z]). */
export function flyttKarta(o) {
  const ut = new Map();
  if (!o || typeof o !== "object") return ut;
  for (const [k, v] of Object.entries(o)) {
    if (Array.isArray(v) && v.length === 3 && v.every((x) => typeof x === "number" && isFinite(x))) ut.set(k, [...v]);
  }
  return ut;
}

/** Paketets vyer, städade: bara de med en användbar kamera. */
export function lasVyer(paket) {
  const ut = [];
  for (const v of Array.isArray(paket?.vyer) ? paket.vyer : []) {
    const kamera = kameraFranVy(v);
    if (!kamera) continue;
    ut.push({
      id: String(v.id ?? ut.length), namn: typeof v.namn === "string" && v.namn ? v.namn : `Vy ${ut.length + 1}`, kamera,
      dolda: new Set((Array.isArray(v.dolda) ? v.dolda : []).filter((x) => typeof x === "string")),
      flytt: flyttKarta(v.flyttade), sprangFlytt: flyttKarta(v.sprangflyttade),
      t: typeof v.explode === "number" && isFinite(v.explode) ? Math.max(0, Math.min(1, v.explode)) : 0,
      klipp: klippFranSnitt(v.snitt),
    });
  }
  return ut;
}

/** Ett snittplan från appen ({axel 0/1/2, lage mm, tecken ±1}) → [nx, ny, nz, d] för ritaren, eller null.
 *  Samma som appen: normalen = axeln × tecken, och det på normalens sida (dot(n, p) − d > 0) tas bort. */
export function klippFranSnitt(s) {
  if (!s || typeof s !== "object" || ![0, 1, 2].includes(s.axel) || typeof s.lage !== "number" || !isFinite(s.lage)) return null;
  const t = s.tecken < 0 ? -1 : 1;
  const n = [0, 0, 0];
  n[s.axel] = t;
  return [n[0], n[1], n[2], t * s.lage];
}

/** Paketets sparade snitt → [{id, namn, klipp, kamera | null}]. */
export function lasSnitt(paket) {
  const ut = [];
  for (const s of Array.isArray(paket?.snitt) ? paket.snitt : []) {
    const klipp = klippFranSnitt(s);
    if (!klipp) continue;
    ut.push({
      id: String(s.id ?? ut.length), namn: typeof s.namn === "string" && s.namn ? s.namn : `Snitt ${ut.length + 1}`,
      klipp, kamera: kameraFranVy(s), arSnitt: true,
    });
  }
  return ut;
}
