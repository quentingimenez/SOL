// =============================================================================
//  gf_ui - page HTML affichée par-dessus le jeu
// =============================================================================
const TEAM_COLORS = { A: '#ff5a5f', B: '#4ea8ff' };
const KILLFEED_MAX = 6;
const KILLFEED_TIME = 6000;
const NOTIFY_MAX = 5;
const NOTIFY_FADE = 200;

const $ = (sel, root = document) => root.querySelector(sel);

// Le texte vient du serveur (noms des joueurs) : on l'insère toujours
// comme texte, jamais comme HTML, pour éviter toute injection.
function el(tag, className, text) {
    const e = document.createElement(tag);
    if (className) e.className = className;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
}

function formatTime(sec) {
    sec = Math.max(0, Math.floor(sec));
    const m = Math.floor(sec / 60);
    const s = sec % 60;
    return `${m}:${String(s).padStart(2, '0')}`;
}

// ------------------------------------------------------------------ HUD
// Bandeau du haut : un côté = libellé, détail (joueurs en vie, série…) et score
// sur un bloc de la couleur du côté.
function renderSide(node, side) {
    if (!side) { node.classList.add('hidden'); return; }
    node.classList.remove('hidden');
    node.style.setProperty('--side', side.color || '#8d9a91');
    $('.side-label', node).textContent = side.label ?? '';
    $('.side-value', node).textContent = side.value ?? '';
    $('.side-sub', node).textContent = side.sub ?? '';
}

function renderHud(d) {
    const hud = $('#hud');
    if (!d) { hud.classList.add('hidden'); return; }
    hud.classList.remove('hidden');

    hud.classList.toggle('redzone', /^redzone/i.test(d.title || ''));
    $('.title', hud).textContent = d.title ?? '';
    $('.subtitle', hud).textContent = d.subtitle ?? '';

    const timer = $('.timer', hud);
    if (typeof d.timer === 'number') {
        timer.textContent = formatTime(d.timer);
        timer.classList.toggle('low', d.timer <= 10);
        timer.classList.remove('hidden');
    } else {
        timer.classList.add('hidden');
    }

    const badge = $('.badge', hud);
    badge.textContent = d.badge?.text ?? '';
    badge.style.setProperty('--badge', d.badge?.color || '#e9eeea');

    renderSide($('.side.left', hud), d.left);
    renderSide($('.side.right', hud), d.right);
    hud.classList.toggle('solo', !d.left && !d.right);
}

// ------------------------------------------------------------------ Kill feed
// « TUEUR [pistolet] VICTIME » : l'icône pointe vers la victime.
const SVG_NS = 'http://www.w3.org/2000/svg';
const KF_GUN = 'M1 3h20l1.5-1.5H27V5h-2.2l-.8 1.6h-4.5L18 11.5h-4.2l1-3.4H8.6L7.8 11H4.5l.9-3H1z';
const KF_SKULL = 'M8 0C3.6 0 0 3.2 0 7.2c0 2.4 1.3 4.5 3.2 5.8V16h2.4v-2h1.6v2h1.6v-2h1.6v2h2.4v-3c1.9-1.3 3.2-3.4 3.2-5.8C16 3.2 12.4 0 8 0zM5 9.6a1.8 1.8 0 110-3.6 1.8 1.8 0 010 3.6zm6 0a1.8 1.8 0 110-3.6 1.8 1.8 0 010 3.6z';
function svgIcon(d, box, cls) {
    const svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('viewBox', box);
    svg.setAttribute('class', cls);
    const p = document.createElementNS(SVG_NS, 'path');
    p.setAttribute('d', d);
    svg.appendChild(p);
    return svg;
}

function addKill(e) {
    const feed = $('#killfeed');
    const row = el('div', 'kf' + (e.involvesMe ? ' mine' : ''));

    if (e.killer) {
        const k = el('span', 'name', e.killer);
        k.style.color = TEAM_COLORS[e.killerTeam] || '#e9eeea';
        row.appendChild(k);
        const gun = el('span', 'kf-icon');
        gun.appendChild(svgIcon(KF_GUN, '0 0 28 12', 'gun'));
        if (e.weaponLabel) gun.title = e.weaponLabel;
        row.appendChild(gun);
    } else {
        const skull = el('span', 'kf-icon');
        skull.appendChild(svgIcon(KF_SKULL, '0 0 16 16', 'skull'));
        row.appendChild(skull);
    }
    const v = el('span', 'name victim', e.victim);
    v.style.color = TEAM_COLORS[e.victimTeam] || '#e9eeea';
    row.appendChild(v);

    feed.prepend(row);
    while (feed.children.length > KILLFEED_MAX) feed.lastChild.remove();

    setTimeout(() => row.classList.add('fade'), KILLFEED_TIME);
    setTimeout(() => row.remove(), KILLFEED_TIME + 500);
}

// ------------------------------------------------------------------ Notifications
// Le texte vient du serveur : posé uniquement via textContent (jamais innerHTML).
function dismiss(node, wanted) {
    let duration = typeof wanted === 'number' && isFinite(wanted) ? wanted : 5000;
    duration = Math.max(1500, Math.min(15000, duration));
    setTimeout(() => {
        node.classList.add('out');
        setTimeout(() => node.remove(), NOTIFY_FADE);
    }, duration);
}

function addToast(d) {
    if (!d || typeof d.text !== 'string') return;
    const gain = HudFmt.clovers(d);
    if (gain) { addClovers(gain, d.duration); return; }
    if (d.text === '') return;

    const box = $('#notify');
    const level = (d.level === 'success' || d.level === 'error') ? d.level : 'info';
    const toast = el('div', 'toast ' + level);
    toast.appendChild(el('div', 't-title', typeof d.title === 'string' ? d.title : 'SOL PVP'));
    toast.appendChild(el('div', 't-text', d.text));
    box.appendChild(toast);

    while (box.children.length > NOTIFY_MAX) box.firstChild.remove();
    dismiss(toast, d.duration);
}

// Trèfles gagnés : carte sur le côté droit, logo + quantité en grand.
const CLOVER_LEAF = 'M24 24C18.5 19.5 13 14.5 15.5 9.5 17.6 5.4 22.4 5.8 24 9.4 25.6 5.8 30.4 5.4 32.5 9.5 35 14.5 29.5 19.5 24 24z';
function cloverLogo() {
    const svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('viewBox', '0 0 48 48');
    svg.setAttribute('class', 'cl-logo');
    const stem = document.createElementNS(SVG_NS, 'path');
    stem.setAttribute('d', 'M25 25c3 5 6.5 9.5 12 13.5');
    stem.setAttribute('class', 'cl-stem');
    svg.appendChild(stem);
    [45, 135, 225, 315].forEach(angle => {
        const leaf = document.createElementNS(SVG_NS, 'path');
        leaf.setAttribute('d', CLOVER_LEAF);
        leaf.setAttribute('transform', `rotate(${angle} 24 24)`);
        svg.appendChild(leaf);
        const vein = document.createElementNS(SVG_NS, 'path');
        vein.setAttribute('d', 'M24 22.5V11');
        vein.setAttribute('class', 'cl-vein');
        vein.setAttribute('transform', `rotate(${angle} 24 24)`);
        svg.appendChild(vein);
    });
    return svg;
}

function addClovers(gain, duration) {
    const box = $('#clovers');
    const card = el('div', 'cl-card');
    card.appendChild(cloverLogo());
    const body = el('div', 'cl-body');
    const amount = el('div', 'cl-amount');
    amount.appendChild(el('span', 'cl-n', HudFmt.formatClovers(gain.amount)));
    amount.appendChild(el('span', 'cl-unit', gain.amount > 1 ? 'trèfles' : 'trèfle'));
    body.appendChild(amount);
    const reason = el('div', 'cl-reason');
    reason.appendChild(el('span', null, gain.reason));
    if (gain.mult) reason.appendChild(el('span', 'cl-mult', `x${gain.mult}`));
    body.appendChild(reason);
    card.appendChild(body);
    box.prepend(card);
    while (box.children.length > 3) box.lastChild.remove();
    dismiss(card, typeof duration === 'number' ? duration : 4500);
}

// ------------------------------------------------------------------ Annonces
let announceTimer = null;
function announce(d) {
    const box = $('#announce');
    $('.a-title', box).textContent = d.title ?? '';
    $('.a-sub', box).textContent = d.subtitle ?? '';
    // relance l'animation
    box.classList.add('hidden');
    void box.offsetWidth;
    box.classList.remove('hidden');
    clearTimeout(announceTimer);
    announceTimer = setTimeout(() => box.classList.add('hidden'), d.duration || 3000);
}

// ------------------------------------------------------------------ Classement
const scoreboardView = ScoreboardView.create($('#scoreboard'));

function renderMatchResults(data) {
    const screen = $('#match-results');
    screen.classList.toggle('hidden', !data);
    if (!data) return;

    const title = $('.results-title', screen);
    title.textContent = data.won ? 'VICTOIRE' : 'DÉFAITE';
    title.classList.toggle('won', data.won);
    $('.results-score', screen).textContent = data.score || '';
    const tables = $('.results-tables', screen);
    tables.replaceChildren();
    const rows = data.rows || [];
    const split = Math.ceil(rows.length / 2);
    [rows.slice(0, split), rows.slice(split)].forEach(group => {
        if (!group.length) return;
        const table = el('table');
        const header = el('tr');
        ['Joueur', 'Équipe', 'K', 'D'].forEach(label => header.appendChild(el('th', null, label)));
        table.appendChild(header);
        group.forEach(player => {
            const row = el('tr', (player.mine ? 'mine ' : '') + (player.best ? 'best' : ''));
            const name = el('td');
            if (player.best) {
                const crown = el('span', 'crown', '♛ ');
                crown.title = 'Plus grand nombre d’éliminations';
                name.appendChild(crown);
            }
            name.appendChild(document.createTextNode(player.name));
            row.appendChild(name);
            const team = el('td', 'results-team', player.team);
            team.style.color = player.color || '';
            row.appendChild(team);
            row.appendChild(el('td', null, player.kills));
            row.appendChild(el('td', null, player.deaths));
            table.appendChild(row);
        });
        tables.appendChild(table);
    });
}

// ------------------------------------------------------------------ Sons
const VOLUME = 0.35; // volume général des sons (0 à 1)
let audio = null;
let hitBuffer = null;

// Décoder une seule fois. Chaque impact a sa propre source, même en rafale.
async function preloadHit() {
    try {
        const response = await fetch('hitmarker.wav');
        if (!response.ok) return;
        const bytes = await response.arrayBuffer();
        audio = audio || new (window.AudioContext || window.webkitAudioContext)();
        hitBuffer = await audio.decodeAudioData(bytes);
    } catch (e) { /* Conserver le son synthétique si le fichier est indisponible. */ }
}
preloadHit();

// Chromium peut suspendre le contexte jusqu'au premier geste dans le menu.
function unlockHitAudio() {
    if (audio && audio.state === 'suspended') audio.resume();
}
window.addEventListener('pointerdown', unlockHitAudio, { once: true });
window.addEventListener('keydown', unlockHitAudio, { once: true });

function tone(freq, start, duration, type = 'sine', gain = 1, endFreq = null) {
    try {
        audio = audio || new (window.AudioContext || window.webkitAudioContext)();
        if (audio.state === 'suspended') audio.resume();
        const t0 = audio.currentTime + start;
        const osc = audio.createOscillator();
        const g = audio.createGain();
        osc.type = type;
        osc.frequency.setValueAtTime(freq, t0);
        if (endFreq) osc.frequency.exponentialRampToValueAtTime(endFreq, t0 + duration);
        g.gain.setValueAtTime(0.0001, t0);
        g.gain.exponentialRampToValueAtTime(VOLUME * gain, t0 + 0.005);
        g.gain.exponentialRampToValueAtTime(0.0001, t0 + duration);
        osc.connect(g).connect(audio.destination);
        osc.start(t0);
        osc.stop(t0 + duration + 0.02);
    } catch (e) { /* audio indisponible */ }
}

function playHit() {
    if (hitBuffer) {
        if (audio.state === 'suspended') audio.resume();
        const source = audio.createBufferSource();
        const gain = audio.createGain();
        source.buffer = hitBuffer;
        gain.gain.value = VOLUME;
        source.connect(gain).connect(audio.destination);
        source.start();
        return;
    }
    tone(1800, 0, 0.045, 'square', 0.25);
    tone(3200, 0, 0.03, 'sine', 0.2);
}

// « Ding » de kill, plus aigu à chaque kill enchaîné
function playKill(count) {
    const k = Math.pow(1.122, Math.min(count, 8) - 1); // +1 ton par kill
    tone(660 * k, 0, 0.12, 'triangle', 0.8);
    tone(990 * k, 0.07, 0.22, 'sine', 0.7);
    if (count >= 2) tone(1320 * k, 0.14, 0.25, 'sine', 0.5);
}

// ------------------------------------------------------------------ Hitmarker & dégâts
function showHit(d) {
    const hm = $('#hitmarker');
    hm.classList.remove('show', 'kill');
    void hm.offsetWidth;
    if (d.fatal) hm.classList.add('kill');
    hm.classList.add('show');

    if (d.damage > 0) {
        const n = el('div', 'dmg' + (d.fatal ? ' fatal' : ''), d.damage);
        n.style.left = `${18 + Math.random() * 26}px`;
        n.style.top = `${-34 + Math.random() * 22}px`;
        $('#damage').appendChild(n);
        setTimeout(() => n.remove(), 850);
    }
    playHit();
}

// ------------------------------------------------------------------ Multi-kills
const MULTI = {
    2: { text: 'DOUBLÉ',     color: '#ffd84d' },
    3: { text: 'TRIPLÉ',     color: '#ffa23d' },
    4: { text: 'QUADRUPLÉ',  color: '#ff6b3d' },
    5: { text: 'QUINTUPLÉ',  color: '#ff3b5c' },
    6: { text: 'SEXTUPLÉ',   color: '#e23bff' },
};

let medalTimer = null;
function showKill(d) {
    const medal = $('#medal');
    const count = d.count || 1;
    const m = count >= 7 ? { text: `INARRÊTABLE ×${count}`, color: '#b13bff' } : MULTI[count];

    $('.m-title', medal).textContent = m ? m.text : 'ÉLIMINÉ';
    $('.m-title', medal).style.color = m ? m.color : '#ffffff';
    $('.m-title', medal).style.fontSize = m ? '' : '24px';
    $('.m-sub', medal).textContent = d.victim ? `✖ ${d.victim}` : '';

    medal.classList.remove('hidden', 'pop');
    void medal.offsetWidth;
    medal.classList.add('pop');
    clearTimeout(medalTimer);
    medalTimer = setTimeout(() => medal.classList.add('hidden'), m ? 2600 : 1600);

    const hm = $('#hitmarker');
    hm.classList.remove('show');
    void hm.offsetWidth;
    hm.classList.add('kill', 'show');
    playKill(count);
}

// ------------------------------------------------------------------ Choix des armes
const RES = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'gf_ui';
function nui(name, data = {}) {
    return fetch(`https://${RES}/${name}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=UTF-8' },
        body: JSON.stringify(data),
    }).catch(() => {});
}

// ------------------------------------------------------------------ Préférences d'affichage
// Réglées dans les Paramètres du lobby, gardées par client.lua : la page masque
// le marqueur de touche ou le fil des éliminations par une classe sur <body>
// (style.css). Demandées au chargement, puis reçues à chaque changement.
function appliquerPrefs(prefs) {
    const classes = HudFmt.classesPrefs(prefs);
    Object.keys(classes).forEach((nom) => document.body.classList.toggle(nom, classes[nom]));
}
nui('prefs')
    .then((reponse) => (reponse && typeof reponse.json === 'function' ? reponse.json() : null))
    .then(appliquerPrefs)
    .catch(() => {});

const LO = { weapons: [], selected: [], cursor: 0, count: 2, endsAt: 0, total: 0, timer: null, done: false };

function weaponById(id) { return LO.weapons.find(w => w.id === id); }

function renderLoadout() {
    const slots = $('.lo-slots');
    slots.replaceChildren();
    // Emplacement que remplacera le prochain clic (même règle que LoadoutGrid.place)
    const next = LO.selected.length < LO.count ? LO.selected.length : LO.cursor;
    for (let i = 0; i < LO.count; i++) {
        const weapon = weaponById(LO.selected[i]);
        const target = !LO.done && i === next;
        const slot = el('div', 'lo-slot' + (weapon ? ' filled' : '') + (target ? ' next' : ''));
        slot.appendChild(el('span', 'lo-slot-n', i + 1));
        const media = el('div', 'lo-slot-media');
        if (weapon) media.appendChild(weaponIcon(weapon.name));
        else media.appendChild(el('span', 'lo-slot-empty', '+'));
        slot.appendChild(media);
        const caption = el('div', 'lo-slot-caption');
        caption.appendChild(el('small', null, target ? 'À modifier' : `Arme ${i + 1}`));
        caption.appendChild(el('span', null, weapon ? weapon.label : 'À choisir'));
        if (weapon && weapon.category) caption.appendChild(el('em', null, weapon.category));
        slot.appendChild(caption);
        if (weapon && window.SolCard) window.SolCard(slot, weapon, false);
        slots.appendChild(slot);
    }

    // Coloris réunis et catégories : loadout.js
    LoadoutGrid.render({
        grid: $('.lo-grid'), bar: $('.lo-cats'), selected: LO.selected, el, weaponIcon,
        onPick: id => (id ? pickWeapon(id) : renderLoadout()),
    });

    const ok = $('.lo-ok');
    ok.disabled = LO.selected.length !== LO.count;
    ok.classList.toggle('done', LO.done);
    ok.textContent = LO.done ? 'Armes validées ✔' : 'Valider';
}

// 1er clic : emplacement 1, 2e clic : emplacement 2, 3e : de nouveau le 1…
function pickWeapon(id) {
    const next = LoadoutGrid.place(LO.selected, LO.cursor, id, LO.count, LoadoutGrid.sameFamily);
    LO.selected = next.selected;
    LO.cursor = next.cursor;
    LO.done = false;
    nui('loadout', { ids: LO.selected });
    renderLoadout();
}

function tickLoadout() {
    const left = Math.max(0, Math.ceil((LO.endsAt - Date.now()) / 1000));
    const t = $('.lo-timer');
    $('.lo-timer-n', t).textContent = left;
    t.classList.toggle('low', left <= 3);
    const total = Math.max(1, LO.total);
    $('.lo-timer-bar i', t).style.width = Math.min(100, (Math.max(0, LO.endsAt - Date.now()) / total) * 100) + '%';
}

function openLoadout(d) {
    $('.lo-grid').scrollTop = 0;
    LO.weapons = d.weapons || [];
    LoadoutGrid.setData(LO.weapons, d.coloris);
    LO.selected = (d.selected || []).filter(id => weaponById(id)).slice(0, d.count || 2);
    LO.count = d.count || 2;
    LO.cursor = 0;
    LO.done = false;
    LO.total = (d.seconds || 10) * 1000;
    LO.endsAt = Date.now() + LO.total;
    $('.lo-title').textContent = d.title || 'Choisis tes armes';
    $('.lo-sub').textContent = 'Clique sur une arme pour remplacer celle en surbrillance.';
    renderLoadout();
    tickLoadout();
    clearInterval(LO.timer);
    LO.timer = setInterval(tickLoadout, 250);
    $('#loadout').classList.remove('hidden');
}

function closeLoadout() {
    clearInterval(LO.timer);
    $('#loadout').classList.add('hidden');
}

$('.lo-ok').onclick = () => {
    if (LO.selected.length !== LO.count) return;
    LO.done = true;
    nui('loadout', { ids: LO.selected });
    nui('loadout_done');
    renderLoadout();
};

// ------------------------------------------------------------------ Vie et kevlar
const VITALS = { health: null, armour: null };

function setRow(sel, value) {
    const row = $(sel);
    const v = Math.max(0, Math.min(100, Math.round(value)));
    $('.fill', row).style.width = v + '%';
    $('.val', row).textContent = v;
    row.classList.toggle('zero', v === 0);
    return v;
}

function flash(el, cls) {
    el.classList.remove(cls);
    void el.offsetWidth;
    el.classList.add(cls);
}

function renderVitals(d) {
    const box = $('#vitals');
    if (!d) { box.classList.add('hidden'); VITALS.health = VITALS.armour = null; return; }
    box.classList.remove('hidden');
    const h = setRow('#vitals .health', d.health);
    const a = setRow('#vitals .armour', d.armour);
    $('#vitals .health').classList.toggle('low', h <= 25);
    if (VITALS.health !== null && h < VITALS.health) flash($('#vitals .health'), 'hit');
    if (VITALS.armour !== null && a < VITALS.armour) flash($('#vitals .armour'), 'hit');
    VITALS.health = h;
    VITALS.armour = a;
}

// Objets de soin : [{ id, key, label, count }], ou null pour masquer.
// Une tuile par objet, à droite de la plaque : touche, icône, nombre restant.
const ITEM_COUNTS = {};
const ITEM_ICONS = {
    // Croix de soin pleine, droite et sans découpe : bords nets comme le
    // bouclier du kevlar (le pansement penché paraissait flou en jeu).
    bandage: { box: '0 0 24 24', d: 'M8.5 1.5h7v7h7v7h-7v7h-7v-7h-7v-7h7z' },
    kevlar: { box: '0 0 12 14', d: 'M6 0l6 2.2v4.6c0 3.4-2.5 6.1-6 7.2C2.5 12.9 0 10.2 0 6.8V2.2z' },
};
function renderItems(list) {
    const box = $('#items');
    if (!Array.isArray(list) || list.length === 0) { box.classList.add('hidden'); return; }
    box.classList.remove('hidden');
    box.replaceChildren();
    list.forEach(it => {
        const count = Math.max(0, it.count | 0);
        const tile = el('div', `item ${it.id}` + (count > 0 ? '' : ' empty'));
        tile.appendChild(el('span', 'key', it.key));
        const icon = ITEM_ICONS[it.id];
        if (icon) tile.appendChild(svgIcon(icon.d, icon.box, 'item-icon'));
        tile.appendChild(el('span', 'count', `×${count}`));
        tile.appendChild(el('span', 'label', it.label));
        box.appendChild(tile);
        if (ITEM_COUNTS[it.id] !== undefined && count > ITEM_COUNTS[it.id]) flash(tile, 'gain');
        ITEM_COUNTS[it.id] = count;
    });
}

// Armes : [{ key, name, label, clip, clipMax, active }], ou null pour masquer.
// Les photos viennent de gf_thumbs ; une silhouette sert de repli pendant leur chargement.
const WEAPON_PHOTOS = {};
let LAST_WEAPONS = null;
const GUN_SVG = 'M2 9h17l2-2h7v3h-3l-1 2h-4l-2 6h-4l1-4H9l-1 3H5l1-3H2z';
function weaponIcon(name) {
    const box = el('div', 'w-img');
    const img = new Image();
    img.onerror = () => {
        const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
        svg.setAttribute('viewBox', '0 0 30 20');
        const p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
        p.setAttribute('d', GUN_SVG);
        svg.appendChild(p);
        box.replaceChildren(svg);
    };
    img.src = WEAPON_PHOTOS[name] || `img/weapons/${encodeURIComponent(name)}.png`;
    box.appendChild(img);
    return box;
}

let WEAPONS_SIG = '';
function renderWeapons(list) {
    LAST_WEAPONS = list;
    const box = $('#weapons');
    if (!Array.isArray(list) || list.length === 0) { box.classList.add('hidden'); WEAPONS_SIG = ''; return; }
    box.classList.remove('hidden');
    // On ne reconstruit les cercles (et les images) que si les armes ou l'arme en main changent
    const sig = list.map(w => `${w.key}:${w.name}:${w.active}`).join('|');
    if (sig !== WEAPONS_SIG) {
        WEAPONS_SIG = sig;
        box.replaceChildren();
        // Petits cercles d'abord (à gauche), grand cercle de l'arme en main à droite
        const ordered = list.filter(w => !w.active).concat(list.filter(w => w.active));
        ordered.forEach(w => {
            const c = el('div', 'w-circle' + (w.active ? ' active' : ''));
            c.dataset.key = w.key;
            c.appendChild(el('span', 'w-key', w.key));
            c.appendChild(weaponIcon(w.name));
            if (w.active) {
                const ammo = el('div', 'w-ammo');
                ammo.appendChild(el('span', 'w-clip'));
                ammo.appendChild(el('span', 'w-inf', '/ ∞'));
                c.appendChild(ammo);
            }
            box.appendChild(c);
        });
    }
    const active = list.find(w => w.active);
    const c = active && box.querySelector('.w-circle.active');
    if (c) {
        const clip = Math.max(0, active.clip | 0);
        $('.w-clip', c).textContent = clip;
        c.classList.toggle('low', active.clipMax > 0 && clip <= Math.ceil(active.clipMax * 0.25));
        c.classList.toggle('empty', clip === 0);
    }
}

// ------------------------------------------------------------------ Messages du jeu
window.addEventListener('message', (event) => {
    const msg = event.data || {};
    switch (msg.type) {
        case 'hud': renderHud(msg.data); break;
        case 'vitals': renderVitals(msg.data); break;
        case 'items': renderItems(msg.data); break;
        case 'weapons': renderWeapons(msg.data); break;
        case 'weapon_photos':
            Object.assign(WEAPON_PHOTOS, msg.data || {});
            WEAPONS_SIG = '';
            renderWeapons(LAST_WEAPONS);
            if (!$('#loadout').classList.contains('hidden')) renderLoadout();
            break;
        case 'killfeed': addKill(msg.data); break;
        case 'killfeed_clear': $('#killfeed').replaceChildren(); break;
        case 'loadout_open': openLoadout(msg.data || {}); break;
        case 'loadout_close': closeLoadout(); break;
        case 'hit': showHit(msg.data || {}); break;
        case 'kill': showKill(msg.data || {}); break;
        case 'announce': announce(msg.data); break;
        case 'notify': addToast(msg.data); break;
        case 'scoreboard': scoreboardView.set(msg.data); break;
        case 'match_results': renderMatchResults(msg.data); break;
        case 'scoreboard_scroll': scoreboardView.scroll(msg.direction); break;
        case 'scoreboard_visible': scoreboardView.show(Boolean(msg.visible)); break;
        case 'prefs': appliquerPrefs(msg.data); break;
    }
});
