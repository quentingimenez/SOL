'use strict';
// Charger les vrais handlers CommonJS sans installer discord.js ni ouvrir de connexion.
const fs = require('node:fs');
const path = require('node:path');
const { createRequire } = require('node:module');
const { compileFunction } = require('node:vm');

const ID = '123456789012345678';
const AUTRE = '223456789012345678';
const MESSAGE = '323456789012345678';
const rien = async () => {};
const erreur = async () => { throw new Error('envoi refusé'); };
const attendre = () => new Promise((resolve) => setImmediate(resolve));

function charger(nom, options = {}) {
  const fichier = path.resolve(__dirname, '../../discord-bot/src', nom + '.js');
  const local = createRequire(fichier);
  const discord = {
    ChannelType: { GuildText: 0 }, MessageFlags: { Ephemeral: 64 },
    PermissionFlagsBits: { ViewChannel: 1024n, SendMessages: 2048n, ReadMessageHistory: 65536n },
    Client: class { constructor() { return options.client; } },
    Events: { GuildMemberAdd: 'arrivee', InteractionCreate: 'commande' },
    Partials: {}, GatewayIntentBits: {},
  };
  const module = { exports: {} };
  const contexte = {
    module, __dirname: path.dirname(fichier),
    require(id) {
      if (id === 'discord.js') return discord;
      if (id.startsWith('./') && !id.startsWith('./lib/')) return charger(id.slice(2), options);
      return local(id);
    },
    setTimeout: options.setTimeout || ((fn) => fn()),
    setInterval: (fn) => fn,
    process: { env: options.env, on() {}, exit(code) { throw new Error('arrêt ' + code); } },
    console: { log: options.journal || (() => {}) },
  };
  compileFunction(fs.readFileSync(fichier, 'utf8'), Object.keys(contexte), { filename: fichier })(...Object.values(contexte));
  return module.exports;
}

module.exports = { ID, AUTRE, MESSAGE, charger, rien, erreur, attendre };
