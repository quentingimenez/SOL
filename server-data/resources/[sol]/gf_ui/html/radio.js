function anchorRadio(x, y) {
    if (!Number.isFinite(x) || !Number.isFinite(y)) return;
    const hint = $('#radio-hint');
    hint.style.setProperty('--radar-right', (100 * x) + 'vw');
    hint.style.setProperty('--radar-bottom', Math.max(0, 100 * (1 - y)) + 'vh');
}

// Les quatre places sont visuelles uniquement : toutes les voix restent audibles.
function renderRadio(data) {
    const panel = $('#team-radio');
    const enabled = data?.team === 'A' || data?.team === 'B';
    const voices = enabled && Array.isArray(data.speakers) ? data.speakers : [];
    const hint = $('#radio-hint');
    hint.classList.toggle('hidden', !enabled);
    hint.classList.toggle('transmitting', voices.some(v => v.id === data.self));
    panel.classList.toggle('hidden', !voices.length);
    const list = $('.radio-names', panel);
    list.replaceChildren();
    if (!voices.length) return;
    const me = voices.find(v => v.id === data.self);
    const top = me ? [me, ...voices.filter(v => v !== me)] : voices;
    for (const voice of top.slice(0, 4)) {
        const row = el('div', voice === me ? 'radio-row radio-self' : 'radio-row');
        const avatar = el('span', 'radio-avatar', Array.from(voice.name.trim())[0]?.toUpperCase() || '?');
        if (/^https:\/\/(?:forum\.cfx\.re\/(?:user_avatar|letter_avatar_proxy)|avatars\.(?:[\w-]+\.)*steamstatic\.com|cdn\.discordapp\.com\/avatars)\//.test(voice.avatar)) {
            const img = el('img');
            img.alt = '';
            img.referrerPolicy = 'no-referrer';
            img.addEventListener('error', () => img.remove());
            img.src = voice.avatar;
            avatar.appendChild(img);
        }
        row.appendChild(avatar);
        row.appendChild(el('span', 'radio-name', voice.name));
        row.appendChild(el('span', 'radio-mic'));
        list.appendChild(row);
    }
    const extra = voices.length - 4;
    $('.radio-more', panel).textContent = extra > 0 ? '+ ' + extra + (extra === 1 ? ' autre' : ' autres') : '';
}
