// Génère deux graphiques SVG (1600x860) pour la présentation, d'après les données du document d'analyse.
const fs = require("fs");
const path = require("path");
const out = process.argv[2];

const c1 = [0,0,0,0,0,0,0,0,0,1,2,2,2,6,7,11,13,19,23,24,26,31,32,32,30,29,27,22,25,24,28,29,29,28,30,33,36,36,34,35,29,28,28,27,33,31,34,34,35,35,36,36,35,37,34,34,33,32,33,32,32,31,31,33,35,35,38,39,41,40,39,39,38,37,38,33,33,30,28,28,28,28,31,30,29,30,30,28,27,26];
const c0 = [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,0,0,0,1,1,1,1,1,3,5,6,6,6,7,9,11,12,20,21,17,19,22,23,27,35,37,37,38,45,44,49,48,45,45,38,42,38,43,44,40,43,40,39,40,40,41,44,43,49,47,46,45,48,45,47,45,43,39,39,43,41,36,33,35,35,35,38,37,35,32,27,30,32,33];

const NAVY = "#1E2747", ORANGE = "#E8743B", GRIS = "#5B6475", GRILLE = "#E6DDCF", FOND = "#FFFFFF";
const FONT = "Segoe UI, Arial, sans-serif";
const W = 1600, H = 860;
const t = (x, y, s, o = {}) =>
  `<text x="${x}" y="${y}" font-size="${o.size ?? 22}" fill="${o.fill ?? NAVY}" font-weight="${o.weight ?? 400}" text-anchor="${o.anchor ?? "start"}"${o.style ? ` font-style="${o.style}"` : ""}>${s}</text>`;

// ---------- 1. Adoption et phases ----------
{
  const L = 90, R = 1380, T = 200, B = 740, YMAX = 60;
  const x = (j) => L + ((j - 1) / 89) * (R - L);
  const y = (v) => B - (v / YMAX) * (B - T);
  let s = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" font-family="${FONT}">`;
  s += `<rect width="${W}" height="${H}" rx="24" fill="${FOND}"/>`;
  s += t(L, 62, "Porteurs du produit chaque jour : LLM (C1) contre règles (C0)", { size: 34, weight: 700 });
  s += t(L, 100, "Nombre de porteurs sur 60 agents, 90 jours simulés, même monde et même graine (42) · une seule graine par condition", { size: 22, fill: GRIS });
  // phases du run LLM
  const phases = [
    { a: 1, b: 13.5, nom: "Latence", sous: "J1 – J13", c: "#FBEFE6" },
    { a: 13.5, b: 22, nom: "Décollage", sous: "J14 – J22", c: "#F8DCC9" },
    { a: 22, b: 69, nom: "Plateau", sous: "J22 – J69", c: "#FBEFE6" },
    { a: 69, b: 90, nom: "Déclin", sous: "J69 – J90", c: "#F8DCC9" },
  ];
  s += t(L, 140, "PHASES DU RUN LLM", { size: 16, fill: GRIS, weight: 600 });
  for (const p of phases) {
    s += `<rect x="${x(p.a)}" y="${T - 48}" width="${x(p.b) - x(p.a)}" height="${B - T + 48}" fill="${p.c}"/>`;
    const cx = (x(p.a) + x(p.b)) / 2;
    s += t(cx, T - 22, p.nom, { size: 21, weight: 700, anchor: "middle" });
    s += t(cx, T - 2, p.sous, { size: 16, fill: GRIS, anchor: "middle" });
  }
  // grille et axes
  for (const v of [0, 10, 20, 30, 40, 50, 60]) {
    s += `<line x1="${L}" x2="${R}" y1="${y(v)}" y2="${y(v)}" stroke="${GRILLE}" stroke-width="${v === 0 ? 2 : 1}"/>`;
    s += t(L - 14, y(v) + 7, v, { size: 19, fill: GRIS, anchor: "end" });
  }
  for (const j of [1, 15, 30, 45, 60, 75, 90]) s += t(x(j), B + 32, `J${j}`, { size: 19, fill: GRIS, anchor: "middle" });
  // événements concurrents
  for (const [j, lab] of [[21, "J21 promotion concurrente"], [45, "J45 article concurrent"]]) {
    s += `<line x1="${x(j)}" x2="${x(j)}" y1="${y(57)}" y2="${B}" stroke="${GRIS}" stroke-width="1.5" stroke-dasharray="5 6"/>`;
    s += t(x(j) + 8, y(57) + 6, lab, { size: 17, fill: GRIS });
  }
  const ligne = (d, c, w) => `<polyline fill="none" stroke="${c}" stroke-width="${w}" stroke-linejoin="round" points="${d.map((v, i) => `${x(i + 1).toFixed(1)},${y(v).toFixed(1)}`).join(" ")}"/>`;
  s += ligne(c0, "#8C93A3", 3.5);
  s += ligne(c1, ORANGE, 5);
  // repères
  const point = (j, v, c) => `<circle cx="${x(j)}" cy="${y(v)}" r="9" fill="${c}" stroke="${FOND}" stroke-width="3"/>`;
  s += point(16, c1[15], ORANGE) + t(x(16) - 14, y(c1[15]) + 6, "10 porteurs à J16", { size: 20, weight: 700, anchor: "end" });
  s += point(32, c0[31], "#8C93A3") + t(x(32) + 16, y(c0[31]) + 30, "10 porteurs à J32", { size: 20, fill: GRIS, weight: 600 });
  s += point(69, 41, ORANGE) + `<line x1="${x(69)}" x2="${x(69)}" y1="${y(41) - 10}" y2="${y(52)}" stroke="${NAVY}" stroke-width="1.5"/>` + t(x(69), y(52) - 10, "pic 41 (J69)", { size: 20, weight: 700, anchor: "middle" });
  s += point(47, 49, "#8C93A3") + t(x(47) + 16, y(49) - 14, "pic 49 (J47)", { size: 20, fill: GRIS, weight: 600 });
  // −37 %
  s += `<line x1="${x(88)}" x2="${x(88)}" y1="${y(41)}" y2="${y(27)}" stroke="${NAVY}" stroke-width="2" marker-end="url(#f)"/>`;
  s = s.replace("<rect", `<defs><marker id="f" viewBox="0 0 10 10" refX="5" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0 0 L10 5 L0 10 z" fill="${NAVY}"/></marker></defs><rect`);
  s += t(x(88), y(41) - 14, "−37 %", { size: 22, weight: 700, anchor: "middle" });
  // fins de séries
  s += t(R + 16, y(26) + 22, "LLM (C1) : 26", { size: 22, weight: 700, fill: ORANGE });
  s += t(R + 16, y(33) - 4, "Règles (C0) : 33", { size: 22, weight: 600, fill: GRIS });
  s += t(L, H - 30, "Source : runs 20261217-160036-soutenance-60ag-s42 et 20261217-165125-baseline-soutenance-60ag-s42 (replay.comparaison)", { size: 16, fill: GRIS });
  s += "</svg>";
  fs.writeFileSync(path.join(out, "adoption.svg"), s);
}

// ---------- 2. Sens par rôle ----------
{
  const sens = ["efficace", "tendance", "banal", "dépassé"];
  const coul = { efficace: "#00A3AD", tendance: "#D9485F", banal: "#C98A1E", "dépassé": "#4A5AA8" };
  const roles = [
    ["Baigneur occasionnel", "1.7b", { efficace: 8, tendance: 3, banal: 2, "dépassé": 4 }, { tendance: 13, "dépassé": 4 }],
    ["Sceptique", "1.7b", { efficace: 1, tendance: 1, banal: 6 }, { tendance: 6, "dépassé": 2 }],
    ["Habitué du soin", "4b", { efficace: 1, tendance: 6, banal: 1 }, { tendance: 5, "dépassé": 3 }],
    ["Créateur de contenu", "4b", { tendance: 2, banal: 1 }, { "dépassé": 3 }],
    ["Journaliste", "4b", { tendance: 1, banal: 1 }, { tendance: 2 }],
    ["Pharmacien", "8b", { tendance: 1, banal: 2 }, { tendance: 2, "dépassé": 1 }],
  ];
  const L = 420, R = 1480, T = 200, BH = 34, GAP = 6, BLOC = 98, H = 960;
  const sc = (R - L - 60) / 17;
  let s = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" font-family="${FONT}">`;
  s += `<rect width="${W}" height="${H}" rx="24" fill="${FOND}"/>`;
  s += t(90, 62, "Sens donné au produit à J90, par rôle tenu par un LLM", { size: 34, weight: 700 });
  s += t(90, 100, "Nombre d'agents par sens ; barre du haut : LLM (C1), barre du bas : même rôle joué par règles (C0)", { size: 22, fill: GRIS });
  sens.forEach((k, i) => {
    const lx = L + i * 190;
    s += `<rect x="${lx}" y="132" width="22" height="22" rx="4" fill="${coul[k]}"/>` + t(lx + 32, 151, k, { size: 21 });
  });
  roles.forEach(([nom, modele, a, b], k) => {
    const y0 = T + k * BLOC;
    s += t(90, y0 + 30, nom, { size: 23, weight: 700 }) + t(90, y0 + 58, `modèle ${modele}`, { size: 17, fill: GRIS });
    [[a, "C1"], [b, "C0"]].forEach(([d, cond], ci) => {
      const yy = y0 + ci * (BH + GAP);
      s += t(L - 14, yy + BH - 9, cond, { size: 18, fill: GRIS, anchor: "end", weight: cond === "C1" ? 700 : 400 });
      let acc = 0;
      for (const k2 of sens) {
        const n = d[k2];
        if (!n) continue;
        const x0 = L + acc * sc, w = n * sc - 3;
        s += `<rect x="${x0}" y="${yy}" width="${w}" height="${BH}" rx="4" fill="${coul[k2]}"${cond === "C0" ? ' fill-opacity="0.55"' : ""}/>`;
        if (w > 24) s += t(x0 + w / 2, yy + BH - 9, n, { size: 18, weight: 700, fill: "#FFFFFF", anchor: "middle" });
        acc += n;
      }
    });
  });
  const yb = T + roles.length * BLOC + 6;
  s += `<line x1="90" x2="${R}" y1="${yb}" y2="${yb}" stroke="${GRILLE}" stroke-width="2"/>`;
  s += t(90, yb + 40, "Lien rôle × sens (information mutuelle, rôles LLM) :", { size: 22, weight: 700 });
  s += t(650, yb + 40, "C1 0,28 (p = 0,02, significatif)  ·  C0 0,18 (p = 0,13, non significatif)", { size: 22 });
  s += t(90, yb + 74, "« efficace » n'apparaît qu'avec les LLM. Sur toute la population, le lien est plus fort en C0 (0,48 contre 0,37), porté par les rôles à règles.", { size: 18, fill: GRIS });
  s += "</svg>";
  fs.writeFileSync(path.join(out, "sens-par-role.svg"), s);
}
console.log("ok");
