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
