// Studio photo : capture l'image du jeu, détoure le fond vert, recadre l'objet.
//
// Capture : technique de screenshot-basic (citizenfx/screenshot-basic, licence MIT).
// Une texture WebGL 1x1 suivie d'une séquence précise de texParameterf est reliée
// par FiveM à l'image du jeu (sans l'interface NUI). On la dessine dans une
// texture hors écran, puis on lit les pixels.

const RES = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'gf_thumbs';

const VERT = `
attribute vec2 a_pos;
varying vec2 v_uv;
void main() {
    v_uv = vec2((a_pos.x + 1.0) / 2.0, 1.0 - (a_pos.y + 1.0) / 2.0);
    gl_Position = vec4(a_pos, 0.0, 1.0);
}`;
const FRAG = `
precision mediump float;
varying vec2 v_uv;
uniform sampler2D u_tex;
void main() { gl_FragColor = texture2D(u_tex, v_uv); }`;

let gl = null;
let prog = null;
let gameTex = null;

function setup() {
    const canvas = document.createElement('canvas');
    gl = canvas.getContext('webgl', { preserveDrawingBuffer: true, antialias: false });
    if (!gl) throw new Error('WebGL indisponible');

    const sh = (type, src) => {
        const s = gl.createShader(type);
        gl.shaderSource(s, src);
        gl.compileShader(s);
        return s;
    };
    prog = gl.createProgram();
    gl.attachShader(prog, sh(gl.VERTEX_SHADER, VERT));
    gl.attachShader(prog, sh(gl.FRAGMENT_SHADER, FRAG));
    gl.linkProgram(prog);

    const buf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, -1, 1, 1, -1, 1, 1]), gl.STATIC_DRAW);

    // Texture « jeu » : même séquence que CfxTexture de @citizenfx/three
    gameTex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, gameTex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 1, 1, 0, gl.RGB, gl.UNSIGNED_BYTE, new Uint8Array(3));
    gl.texParameterf(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texParameterf(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.MIRRORED_REPEAT);
    gl.texParameterf(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.REPEAT);
}

// Image du jeu en RGBA (lignes de haut en bas)
function grabFrame() {
    const w = window.innerWidth;
    const h = window.innerHeight;
    gl.canvas.width = w;
    gl.canvas.height = h;
    gl.viewport(0, 0, w, h);
    gl.useProgram(prog);
    const loc = gl.getAttribLocation(prog, 'a_pos');
    gl.enableVertexAttribArray(loc);
    gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, gameTex);
    gl.uniform1i(gl.getUniformLocation(prog, 'u_tex'), 0);
    gl.drawArrays(gl.TRIANGLES, 0, 6);
    const px = new Uint8Array(w * h * 4);
    gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, px);
    return { w, h, px };
}

// Fond vert -> transparent, avec atténuation du reflet vert sur les bords
function keyOut(img) {
    const p = img.px;
    for (let i = 0; i < p.length; i += 4) {
        const r = p[i], g = p[i + 1], b = p[i + 2];
        const other = Math.max(r, b);
        const excess = g - other;
        if (excess > 90) {
            p[i + 3] = 0;
        } else if (excess > 25) {
            // bord : semi-transparent, vert ramené au niveau des autres couleurs
            p[i + 3] = Math.round(255 * (1 - (excess - 25) / 65));
            p[i + 1] = other;
        } else {
            if (excess > 0) p[i + 1] = other;
            p[i + 3] = 255;
        }
    }
}

// Boîte englobante des pixels visibles, cherchée seulement dans la zone de l'objet
// (region en fractions de l'écran, calculée par le client à partir du modèle 3D)
function bounds(img, region) {
    const { w, h, px } = img;
    const r = region || { x0: 0, y0: 0, x1: 1, y1: 1 };
    const rx0 = Math.max(0, Math.floor(r.x0 * w)), rx1 = Math.min(w - 1, Math.ceil(r.x1 * w));
    const ry0 = Math.max(0, Math.floor(r.y0 * h)), ry1 = Math.min(h - 1, Math.ceil(r.y1 * h));
    const count = (x0, x1, y0, y1, vertical) => {
        const n = new Uint32Array(vertical ? h : w);
        for (let y = y0; y <= y1; y++) {
            for (let x = x0; x <= x1; x++) {
                if (px[(y * w + x) * 4 + 3] > 20) n[vertical ? y : x]++;
            }
        }
        return n;
    };
    const xs = span(count(rx0, rx1, ry0, ry1, false), rx0, rx1);
    if (!xs) return null;
    const ys = span(count(xs[0], xs[1], ry0, ry1, true), ry0, ry1);
    if (!ys) return null;
    return { x: xs[0], y: ys[0], w: xs[1] - xs[0] + 1, h: ys[1] - ys[0] + 1 };
}

// Le fond vert doit occuper tout le pourtour de l'écran. Sinon, le décor du jeu
// (ciel, montagnes) passerait dans la photo : elle est refusée et reprise.
function studioVisible(img) {
    const { w, h, px } = img;
    let seen = 0, total = 0;
    const check = (x, y) => { total++; if (px[(y * w + x) * 4 + 3] > 20) seen++; };
    for (let x = 0; x < w; x += 2) { check(x, 0); check(x, h - 1); }
    for (let y = 0; y < h; y += 2) { check(0, y); check(w - 1, y); }
    return seen <= total * 0.02;
}

// Plus grande bande « pleine » d'un profil (pixels visibles par colonne ou par
// ligne). Un rayon laser, son point sur le fond ou un pixel isolé n'ont que
// quelques pixels d'épaisseur : ils sont écartés, et l'objet remplit l'image.
function span(n, a, b) {
    let peak = 0;
    for (let i = a; i <= b; i++) peak = Math.max(peak, n[i]);
    if (peak === 0) return null;
    const solid = Math.max(4, peak * 0.025);
    const gap = Math.max(4, Math.round((b - a + 1) * 0.02));
    let best = null, bestMass = 0, start = -1, end = -1, mass = 0;
    for (let i = a; i <= b; i++) {
        const full = n[i] >= solid;
        if (full) {
            if (start < 0 || i - end > gap) {
                if (start >= 0 && mass > bestMass) { best = [start, end]; bestMass = mass; }
                start = i; mass = 0;
            }
            end = i; mass += n[i];
        }
    }
    if (start >= 0 && mass > bestMass) best = [start, end];
    return best;
}

// Éclaircit un objet trop sombre (arme noire) : correction gamma calculée pour
// amener sa luminosité moyenne vers une valeur lisible, sans brûler les reflets.
function brighten(img, box) {
    const { w, px } = img;
    let sum = 0, n = 0;
    for (let y = box.y; y < box.y + box.h; y++) {
        for (let x = box.x; x < box.x + box.w; x++) {
            const i = (y * w + x) * 4;
            if (px[i + 3] > 200) { sum += 0.299 * px[i] + 0.587 * px[i + 1] + 0.114 * px[i + 2]; n++; }
        }
    }
    const mean = n ? sum / n / 255 : 0;
    const target = 0.42;
    if (mean <= 0.01 || mean >= target) return;
    const exponent = Math.max(0.45, Math.log(target) / Math.log(mean));
    const lut = new Uint8Array(256);
    for (let v = 0; v < 256; v++) lut[v] = Math.round(255 * Math.pow(v / 255, exponent));
    for (let y = box.y; y < box.y + box.h; y++) {
        for (let x = box.x; x < box.x + box.w; x++) {
            const i = (y * w + x) * 4;
            px[i] = lut[px[i]]; px[i + 1] = lut[px[i + 1]]; px[i + 2] = lut[px[i + 2]];
        }
    }
}

// Objet centré dans une image width x height, marge de 2 %
function compose(img, box, width, height) {
    const src = document.createElement('canvas');
    src.width = img.w;
    src.height = img.h;
    src.getContext('2d').putImageData(new ImageData(new Uint8ClampedArray(img.px.buffer), img.w, img.h), 0, 0);

    const out = document.createElement('canvas');
    out.width = width;
    out.height = height;
    const ctx = out.getContext('2d');
    ctx.imageSmoothingQuality = 'high';
    const scale = Math.min(width * 0.98 / box.w, height * 0.98 / box.h);
    const dw = box.w * scale;
    const dh = box.h * scale;
    ctx.drawImage(src, box.x, box.y, box.w, box.h, (width - dw) / 2, (height - dh) / 2, dw, dh);
    // Le moteur peut livrer une trame noire pendant le chargement. Vérifier
    // le canevas réellement envoyé, y compris après recadrage par différence.
    const pixels = ctx.getImageData(0, 0, width, height).data;
    for (let i = 0; i < pixels.length; i += 4) {
        if (pixels[i + 3] >= 64 && (pixels[i] || pixels[i + 1] || pixels[i + 2])) {
            return out.toDataURL('image/png');
        }
    }
    throw new Error('miniature noire ou transparente');
}

function reply(req, data) {
    fetch(`https://${RES}/captured`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=UTF-8' },
        body: JSON.stringify({ ...data, requestId: req.requestId }),
    }).catch(() => {});
}

// Décor seul (arme cachée), pris juste avant la photo quand le fond vert manque.
let plate = null;
function takePlate(req) {
    const current = { requestId: req.requestId };
    plate = current;
    try {
        if (!gl) setup();
        requestAnimationFrame(() => requestAnimationFrame(() => {
            try {
                grabFrame();
                current.image = grabFrame();
                reply(req, { plate: true });
            } catch (e) {
                reply(req, { error: String(e && e.message || e) });
            }
        }));
    } catch (e) {
        reply(req, { error: String(e && e.message || e) });
    }
}

// Opacité d'après l'écart avec le décor seul : ce qui a changé est l'arme.
function diffMask(img, raw, background) {
    const p = img.px;
    for (let i = 0; i < p.length; i += 4) {
        const d = Math.max(Math.abs(raw[i] - background[i]), Math.abs(raw[i + 1] - background[i + 1]),
            Math.abs(raw[i + 2] - background[i + 2]));
        p[i] = raw[i]; p[i + 1] = raw[i + 1]; p[i + 2] = raw[i + 2];
        p[i + 3] = d > 45 ? 255 : d > 20 ? Math.round(255 * (d - 20) / 25) : 0;
    }
}

function capture(req) {
    const background = plate && plate.requestId === req.plateId ? plate.image : null;
    plate = null;
    try {
        if (!gl) setup();
        // deux images de rendu pour être sûr que la texture contient l'image actuelle
        requestAnimationFrame(() => requestAnimationFrame(() => {
            try {
                grabFrame();
                const img = grabFrame();
                const raw = img.px.slice();
                keyOut(img);
                if (!studioVisible(img)) {
                    // Fond vert absent : l'arme est isolée par différence avec le décor seul.
                    if (!req.plate || !background || background.w !== img.w || background.h !== img.h) {
                        return reply(req, { error: 'fond du studio absent (décor visible)' });
                    }
                    diffMask(img, raw, background.px);
                    // Un décor qui a changé entre les deux prises (par
                    // exemple après une trame noire) envahit aussi le bord.
                    if (!studioVisible(img)) return reply(req, { error: 'décor instable entre les prises' });
                }
                const box = bounds(img, req.region);
                if (!box) return reply(req, { error: 'objet introuvable sur l\'image' });
                brighten(img, box);
                reply(req, { url: compose(img, box, req.width || 512, req.height || 288) });
            } catch (e) {
                reply(req, { error: String(e && e.message || e) });
            }
        }));
    } catch (e) {
        reply(req, { error: String(e && e.message || e) });
    }
}

window.addEventListener('message', e => {
    const msg = e.data || {};
    if (msg.type === 'capture') capture(msg);
    if (msg.type === 'plate') takePlate(msg);
    if (msg.type === 'progress') {
        const box = document.getElementById('progress');
        box.textContent = msg.text || '';
        box.classList.toggle('hidden', !msg.text);
    }
});
