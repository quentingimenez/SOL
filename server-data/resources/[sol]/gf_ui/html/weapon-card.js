// Fiche commune au casier, à la sélection, aux gains et au catalogue.
(function () {
  'use strict';
  const profiles = window.SolWeapons || {};
  const names = new Map(Object.values(profiles).map(p => [p.name, p]));
  const ranks = {
    commun: ['Commune', '#52e68c'], rare: ['Rare', '#5ab8ff'],
    epique: ['Épique', '#ba99ff'], legendaire: ['Légendaire', '#f5d63d'],
    mythique: ['Mythique', '#ff5679']
  };
  const style = document.createElement('style');
  style.textContent = `
    .sol-rank { display:inline-flex; align-items:center; gap:6px; font:700 12px/1.3 sans-serif; letter-spacing:.04em; text-transform:uppercase; }
    .sol-rank::before { content:""; width:7px; height:7px; border-radius:50%; background:currentColor; box-shadow:0 0 7px currentColor; }
    .sol-sheet { position:fixed; z-index:2147483647; box-sizing:border-box; width:min(310px,95vw); padding:16px 18px;
      color:#f4f7f6; background:#0b1111fa; border:1px solid #ffffff24; border-top:3px solid var(--rank);
      border-radius:7px; box-shadow:0 14px 40px #0009; pointer-events:none; font:14px/1.45 Arial,sans-serif; text-align:left; }
    .sol-sheet strong { display:block; font:italic 800 21px/1.15 var(--gf-font-display,Arial); margin:6px 0; overflow-wrap:anywhere; }
    .sol-sheet small { display:block; color:#bac6c5; font:12px/1.5 Arial,sans-serif; }
    .sol-sheet div { display:flex; justify-content:space-between; gap:10px; padding:5px 0; border-top:1px solid #ffffff14; }
    .sol-sheet b { color:var(--rank); font-variant-numeric:tabular-nums; }
    .sol-sheet small:first-of-type { margin-bottom:10px; }
    .sol-sheet small:last-child { margin-top:8px; }
  `;

  let sheet, active;
  let pending = false;
  let duration;
  function seconds(value) {
    if (!duration) duration = new Intl.NumberFormat('fr-FR', {maximumFractionDigits: 3});
    return duration.format(value) + ' s';
  }
  function hide() {
    if (sheet) sheet.remove();
    sheet = active = null;
  }
  function node(tag, text) {
    const n = document.createElement(tag);
    n.textContent = text;
    return n;
  }
  function move(e) {
    if (!sheet) return;
    const x = e.clientX + 16;
    const width = sheet.offsetWidth, height = sheet.offsetHeight;
    sheet.style.left = Math.max(6, x + width < innerWidth ? x : x - width - 32) + 'px';
    sheet.style.top = Math.max(6, Math.min(e.clientY + 12, innerHeight - height - 8)) + 'px';
  }
  // Plusieurs cartes peuvent se succéder avant l'image suivante.
  // Le contrôle déjà prévu s'applique à la dernière carte survolée.
  function scheduleWatch() {
    if (pending) return;
    pending = true;
    requestAnimationFrame(watch);
  }
  function watch() {
    pending = false;
    if (!active) return;
    if (!active.isConnected || !active.matches(':hover') || !active.getClientRects().length) hide();
    else scheduleWatch();
  }
  window.SolCard = function (card, w, badge = true) {
    if (!w || w.kind === 'vehicule') return;
    const p = profiles[w.id] || names.get(w.name || w.gta);
    if (!p || !ranks[p.rarity]) return;
    if (!style.isConnected) document.head.appendChild(style);
    const [label, color] = ranks[p.rarity];
    card.style.setProperty('--rarity', color);
    const rank = node('span', label);
    rank.className = 'sol-rank';
    rank.style.color = color;
    if (badge) {
      const meta = card.querySelector('.weapon-category,.hub-card-meta,.shop-kind,.lo-card-name,.pass-card-tier');
      if (meta) {
        rank.style.marginLeft = '8px';
        meta.appendChild(rank);
      }
    }
    card.addEventListener('mouseenter', e => {
      hide();
      active = card;
      sheet = node('aside', '');
      sheet.className = 'sol-sheet';
      sheet.setAttribute('role', 'tooltip');
      sheet.style.setProperty('--rank', color);
      const title = rank.cloneNode(true);
      title.style.marginLeft = '0';
      sheet.append(title, node('strong', w.label || p.name.slice(7).replaceAll('_', ' ')),
        node('small', [w.category, p.style, '100 PV + 100 kevlar'].filter(Boolean).join(' · ')));
      function row(key, value) {
        const line = node('div', key);
        line.appendChild(node('b', value));
        sheet.appendChild(line);
        return line.lastChild;
      }
      const clip = (w.selections && w.selections.clip) || w.clipComponent;
      const premium = p.rarity === 'legendaire' || p.rarity === 'mythique';
      const defaut = premium && p.clips['GF_' + p.name.slice(7) + '_CLIP_60'];
      const capacity = (clip ? p.clips[clip.toUpperCase()] : defaut) || p.clip;
      row('Chargeur', capacity);
      row('Tirs au torse', p.pellets > 1 ? '2 à 3' : p.shots);
      row('Dégâts', p.pellets > 1 ? p.pellets + ' × ' + p.damage : p.damage);
      if (p.interval && p.shots > 1) row('Cadence', Math.round(60 / p.interval) + ' tirs/min');
      if (p.range) row('Portée maximale', p.range + ' m');
      if (p.shots > 1 && p.interval && p.pellets === 1) {
        row('Temps pour éliminer :', seconds((p.shots - 1) * p.interval));
      }
      const time = row('Recharge à vide', '≈ ' + seconds(p.reloadSeconds));
      if (typeof GetParentResourceName === 'function') {
        fetch('https://gf_ui/reloadTime', {
          method: 'POST', headers: {'Content-Type': 'application/json'},
          body: JSON.stringify({name: p.name, capacity})
        }).then(res => res.json()).then(ms => {
          if (ms > 0 && time.isConnected) time.textContent = seconds(ms / 1000);
        }).catch(() => {}); // La fiche garde son estimation hors connexion.
      }
      sheet.appendChild(node('small', p.pellets > 1 ?
        'À moins de ' + p.full + ' m, 2 tirs si les 16 plombs touchent, 3 avec 6 plombs par tir. Au-delà, les dégâts diminuent.' :
        p.shots === 1 ? 'Un tir au torse. Recharge après chaque tir.' :
        p.full ? 'Dégâts pleins jusqu’à ' + p.full + ' m. Plus de tirs nécessaires à distance.' : 'Estimation à courte distance.'));
      document.body.appendChild(sheet);
      move(e);
      scheduleWatch();
    });
    card.addEventListener('mousemove', move);
    card.addEventListener('mouseleave', hide);
  };
  window.SolCard.customizable = w => w.accessories && Object.values(w.accessories).some(group => !group.hidden);
  window.SolCard.accessoryLabel = function accessoryLabel(kind, name, index) {
    if (kind === 'clip' && /^GF_[A-Z0-9_]+_CLIP_60$/.test(name)) return 'Chargeur 60 balles';
    if (kind === 'clip') return index === 0 ? 'Chargeur standard' : index === 1 ? 'Chargeur allongé' : 'Chargeur grande capacité';
    if (kind === 'sight' && name.indexOf('MACRO') >= 0) return 'Viseur compact';
    if (kind === 'sight' && name === 'SCARH_AIMPOINT') return 'Viseur Aimpoint';
    if (kind === 'sight' && name === 'SCARH_EOTECH') return 'Viseur EOTech';
    if (kind === 'sight' && (name === 'COMPONENT_AT_SCOPE_MAX' || name === 'GF_SCARH_SCOPE_TALL')) return 'Lunette de sniper';
    if (kind === 'sight' && name.indexOf('LARGE') >= 0) return 'Lunette longue portée';
    if (kind === 'sight' && name.indexOf('MEDIUM') >= 0) return 'Viseur moyen';
    return (kind === 'sight' ? 'Viseur' : kind === 'grip' ? 'Poignée' : kind === 'light' ? 'Lampe' : kind === 'laser' ? 'Laser' : 'Silencieux') + (index ? ' ' + (index + 1) : '');
  };

  window.addEventListener('blur', hide);
  window.addEventListener('keydown', hide);
  window.addEventListener('mousedown', hide);
})();
