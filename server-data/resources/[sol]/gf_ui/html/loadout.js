// =============================================================================
//  gf_ui - grille du choix des armes (mode attaque), comme le casier du lobby :
//  coloris d'une même arme réunis sur une carte (pastilles de couleur) et
//  catégories en onglets. Pas d'accessoires ici. Chargé avant app.js, qui
//  appelle LoadoutGrid.render() depuis renderLoadout().
//  Familles de coloris : gf_menu/html/data/coloris.json, lu par client.lua.
// =============================================================================
const LoadoutGrid = (() => {
    const ORDER = ["Fusil d'assaut", 'Mitraillette', 'Fusil à pompe', 'Pistolet', 'Précision'];
    const HEX = /^#[0-9a-f]{6}$/i;
    let coloris = {};
    let weapons = [];
    let category = '';
    const shown = {}; // famille -> id du coloris affiché

    function familyOf(weapon) {
        const entry = weapon && coloris[weapon.name];
        return entry && typeof entry.famille === 'string' && HEX.test(entry.couleur) ? entry.famille : null;
    }

    function byId(id) { return weapons.find(w => w.id === id); }

    // Deux coloris différents d'une même arme : on n'en garde qu'un dans le choix.
    function sameFamily(a, b) {
        if (a === b) return false;
        const fa = familyOf(byId(a));
        return fa !== null && fa === familyOf(byId(b));
    }

    // Clic sur une arme : elle remplace l'emplacement visé par le curseur, qui
    // alterne ensuite (1, 2, 1, 2…). Un emplacement vide se remplit d'abord.
    // Une arme déjà choisie n'est jamais retirée : dans l'autre emplacement,
    // elle échange sa place ; un autre coloris remplace sa jumelle sur place.
    // Fonction pure : renvoie { selected, cursor } sans modifier l'entrée.
    function place(selected, cursor, id, count, twins) {
        const out = (Array.isArray(selected) ? selected : []).slice(0, count);
        const c = Number.isInteger(cursor) && cursor >= 0 && cursor < count ? cursor : 0;
        const twin = out.findIndex(other => twins(other, id));
        if (twin >= 0) { out[twin] = id; return { selected: out, cursor: c }; }
        const at = out.indexOf(id);
        if (at >= 0 && out.length < count) return { selected: out, cursor: c };
        const target = out.length < count ? out.length : c;
        if (at >= 0 && at !== target) out[at] = out[target];
        out[target] = id;
        return { selected: out, cursor: (target + 1) % count };
    }

    function setData(list, colors) {
        weapons = Array.isArray(list) ? list : [];
        if (colors && typeof colors === 'object') coloris = colors;
    }

    function groups() {
        const list = [];
        const byFamily = {};
        weapons.forEach(weapon => {
            const fam = familyOf(weapon);
            if (fam && byFamily[fam]) { byFamily[fam].members.push(weapon); return; }
            const group = { family: fam, members: [weapon] };
            if (fam) byFamily[fam] = group;
            list.push(group);
        });
        return list;
    }

    function categoryOf(group) { return group.members[0].category || 'Autre'; }

    // grid : conteneur des cartes ; bar : conteneur des onglets ; selected : ids choisis
    function render({ grid, bar, selected, el, weaponIcon, onPick }) {
        const all = groups();
        const count = { '': all.length };
        const cats = [];
        all.forEach(g => {
            const c = categoryOf(g);
            if (!(c in count)) { count[c] = 0; cats.push(c); }
            count[c] += 1;
        });
        if (!(category in count)) category = '';
        cats.sort((a, b) => {
            const ia = ORDER.indexOf(a), ib = ORDER.indexOf(b);
            return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib) || a.localeCompare(b);
        });

        bar.replaceChildren();
        if (cats.length > 1) {
            [''].concat(cats).forEach(c => {
                const chip = el('button', 'lo-cat' + (c === category ? ' on' : ''), c || 'Toutes');
                chip.appendChild(el('span', 'lo-total', count[c]));
                chip.setAttribute('aria-pressed', String(c === category));
                chip.type = 'button';
                chip.onclick = () => { category = c; grid.scrollTop = 0; onPick(null); };
                bar.appendChild(chip);
            });
        }

        const scrollTop = grid.scrollTop;
        grid.replaceChildren();
        all.forEach(group => {
            if (category && categoryOf(group) !== category) return;
            const picked = group.members.find(w => selected.includes(w.id));
            const weapon = picked || group.members.find(w => w.id === shown[group.family]) || group.members[0];
            const index = selected.indexOf(weapon.id);
            const card = el('div', 'lo-card' + (index >= 0 ? ' on' : ''));
            card.setAttribute('role', 'button');
            card.setAttribute('aria-pressed', index >= 0 ? 'true' : 'false');
            if (index >= 0) card.appendChild(el('span', 'n', index + 1));
            card.appendChild(weaponIcon(weapon.name));
            card.appendChild(el('span', 'lo-card-name', weapon.label));
            if (window.SolCard) window.SolCard(card, weapon);
            const rank = card.querySelector('.sol-rank');
            if (rank) {
                card.style.setProperty('--rarity', rank.style.color);
                card.appendChild(rank);
            }
            card.onclick = () => onPick(weapon.id);
            if (group.members.length > 1) {
                const row = el('div', 'lo-swatches');
                group.members.forEach(other => {
                    const dot = el('button', 'lo-swatch' + (other === weapon ? ' on' : ''));
                    dot.type = 'button';
                    dot.style.backgroundColor = coloris[other.name].couleur;
                    dot.title = other.label;
                    dot.onclick = event => {
                        event.stopPropagation();
                        shown[group.family] = other.id;
                        // Arme déjà choisie : on change seulement sa couleur.
                        onPick(picked && picked !== other ? other.id : null);
                    };
                    row.appendChild(dot);
                });
                card.appendChild(row);
            }
            grid.appendChild(card);
        });
        grid.scrollTop = scrollTop;
    }

    return { setData, sameFamily, place, render };
})();

// Tests node (tests/js/loadout_place.test.js) : sans effet dans le jeu.
if (typeof module === 'object' && module.exports) module.exports = LoadoutGrid;
