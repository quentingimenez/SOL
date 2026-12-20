// =============================================================================
//  gf_ui - classement (touche Z, fin de partie). Caché, rien n'est dessiné : on
//  garde le dernier tableau reçu. Visible, les lignes sont mises à jour sur
//  place au lieu d'être refaites. Chargé avant app.js ; testé par
//  tests/js/scoreboard.test.js.
//  Le texte (noms des joueurs) est toujours posé par textContent.
// =============================================================================
const ScoreboardView = (() => {
    // Garde exactement `count` enfants de ce type, sans toucher à ceux qui restent.
    function resize(parent, count, tag) {
        while (parent.children.length > count) parent.lastChild.remove();
        while (parent.children.length < count) parent.appendChild(document.createElement(tag));
    }

    function setText(node, value) {
        const text = value === undefined || value === null ? '' : String(value);
        if (node.textContent !== text) node.textContent = text;
    }

    function drawRows(parent, rows, tag, rank) {
        resize(parent, rows.length, 'tr');
        rows.forEach((row, i) => {
            const tr = parent.children[i];
            const cells = row.cells || [];
            tr.classList.toggle("self", !!rank && cells[0] === "#" + rank);
            resize(tr, cells.length, tag);
            cells.forEach((value, j) => setText(tr.children[j], value));
            if (tr.firstChild) tr.firstChild.style.borderLeftColor = row.color || '';
        });
    }

    function draw(root, d) {
        const rows = (d && d.rows) || [];
        const rz = !!d && Number.isInteger(d.total) && d.columns.length === 6;
        root.classList.toggle('rz-board', rz);
        const title = (d && d.title) ?? 'Classement';
        setText(root.querySelector('.sb-title'), rz ? 'Redzone' : title);
        root.querySelector('.sb-empty').classList.toggle('hidden', rows.length > 0);
        const podium = root.querySelector('.sb-podium');
        resize(podium, rz ? Math.min(rows.length, 3) : 0, 'div');
        if (rz) {
            setText(root.querySelector('.sb-map'), title.replace(/^Redzone\s*·\s*/i, ''));
            setText(root.querySelector('.sb-count'), d.total + (d.total > 1 ? ' joueurs' : ' joueur'));
            setText(root.querySelector('.sb-foot b'), (d.myRank || '—') + ' / ' + d.total);
            rows.slice(0, 3).forEach(({ cells }, i) => {
                const card = podium.children[i];
                resize(card, 4, 'span');
                card.classList.toggle('self', d.myRank === i + 1);
                setText(card.children[0], cells[0]);
                setText(card.children[1], cells[1]);
                setText(card.children[2], cells[2] + ' KILLS · ' + cells[3] + ' MORTS');
                setText(card.children[3], 'K/D ' + cells[4] + ' · SÉRIE MAX ' + cells[5]);
            });
        }
        const rest = rz ? rows.slice(3) : rows;
        drawRows(root.querySelector('thead'), d && (!rz || rest.length) ? [{ cells: d.columns }] : [], 'th');
        drawRows(root.querySelector('tbody'), rest, 'td', rz && d.myRank);
        if (rz) {
            const list = root.querySelector('.sb-list');
            root.classList.toggle('scrollable', list.scrollHeight > list.clientHeight);
        }
    }

    function create(root) {
        let data = null;
        let visible = false;
        let stale = false; // un tableau reçu n'est pas encore dessiné

        function refresh() {
            if (!visible || !stale) return;
            stale = false;
            draw(root, data);
        }

        return {
            set(d) {
                data = d;
                stale = true;
                refresh();
            },
            show(on) {
                visible = on;
                root.classList.toggle('hidden', !on);
                refresh();
                if (!on) root.querySelector('.sb-list').scrollTop = 0;
            },
            scroll(direction) {
                if (!visible || !root.classList.contains('scrollable')) return;
                const list = root.querySelector('.sb-list');
                list.scrollTop += direction * list.clientHeight * 0.75;
            },
        };
    }

    return { create };
})();
