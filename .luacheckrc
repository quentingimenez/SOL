-- Configuration luacheck du dépôt SOL.
--
-- Le code Lua est exécuté par FiveM (Lua 5.4 côté serveur) et s'appuie sur des
-- centaines de fonctions natives et de globales fournies par le runtime, que
-- luacheck ne connaît pas. La liste exhaustive de ces natives est un travail
-- ultérieur : en attendant, l'accès à une globale non définie (W113) est
-- ignoré pour éviter des centaines de faux positifs. Les affectations de
-- globales inconnues (W111/W112) restent contrôlées : une faute de frappe sur
-- une globale est donc toujours signalée.

std = "lua54"

ignore = {
  -- W113 : accès à une globale non définie (natives FiveM, cf. en-tête).
  "113",
  -- W212 : argument de callback non utilisé. Les événements FiveM imposent
  -- souvent une signature complète ; garder le paramètre documente l'API.
  "212",
}

-- Table de configuration partagée, déclarée puis complétée par les fichiers
-- config.lua des ressources SOL.
globals = {
  "Config",
  -- Modules chargés par fxmanifest.lua et exposés volontairement en globales
  -- (pas de `return` : FiveM les partage entre fichiers de la ressource).
  "AttackChrono",
  "Dom",
  "AttackRules",
  "GfAttackBilan", "GfAttackVisites", "GfParticipants", "GfVisites",
  "GfStockage", "GfMapsValidation",
  "io.readdir", -- lecture native des dossiers de ressources Cfx
  "AuditPosition",
  "AuditVie",
  "Base64",
  "GFAdminCommands",
  -- Règle d'accès Discord (gf_discord/acces.lua).
  "GFDiscordAcces",
  -- Module partagé des morceaux de clip de la killcam (gf_killcam/parts.lua) :
  -- chargé côté client et côté serveur (shared_scripts).
  "GFKillcamParts",
  -- Débit d'envoi latent de la killcam (gf_killcam/debit.lua) : module pur, chargé
  -- côté client et côté serveur (shared_scripts).
  "GFKillcamDebit",
  -- Validation et budgets du direct admin (gf_screen/flux.lua).
  "GFScreenFlux",
  -- Magasin mémoire des clips de la killcam (gf_killcam/store.lua) : serveur.
  "GFKillcamStore",
  -- Dégâts de chute coupés (gf_core/chute.lua).
  "GFChute",
  -- Choix de la voiture des modes (gf_core/vehicule_mode.lua).
  "GFVehiculeMode",
  -- Liste des photos livrées avec gf_thumbs (index.lua).
  "ThumbsIndex",
  -- Règle des coloris de gf_inventory (coloris.lua).
  "GFInventaireColoris",
  -- Sessions du menu CUSTOM de voiture (gf_inventory/custom.lua).
  "GFInventaireCustom",
  -- Fonctions internes du casier utilisées par les dons (gf_inventory/dons.lua).
  "GFInventaireServeur",
  -- Garage de gf_inventory (garage.lua), lu par server.lua pour le casier.
  "GFGarage",
  "GFLobbyAppearance",
  "GFLobbyAppearanceSchema",
  "GFLobbyBackdrop",
  "GFLobbyScene",
  "GFLobbyWeather",
  -- Accès de client.lua et petit message de file (gf_lobby/file_client.lua).
  "GFLobbyClient",
  "GFLobbyFile",
  -- Touches montrées dans Paramètres > COMMANDES (gf_lobby/touches.lua).
  "GFTouches",
  -- Préférences d'affichage du joueur (gf_ui/prefs.lua).
  "GFPrefs",
  -- Personnages en base (gf_lobby/character_store.lua).
  "GFLobbyCharacterStore",
  -- Profil Cfx.re du lobby (gf_lobby/cfx.lua) : photo, pseudo, inscription.
  "GFLobbyCfx",
  -- Modules de chargement de gf_lobby server (découpage de server.lua).
  "GfLobbyEscouade",
  "GfLobbyEtat",
  "GfLobbyFichier",
  "GfLobbyLancement",
  "GFMapsCamera",
  "GFMenuState",
  -- Classement et amis du lobby (gf_stats/social.lua) et aides partagées de gf_stats.
  "GFSocial",
  "GFStats",
  -- Règles des trèfles (gf_stats/economie.lua) : gains, multiplicateur, caisses.
  "GFEconomie",
  "GFReglement",
  -- Règles du pass de combat (gf_pass/regles.lua) : saison, paliers, pistes.
  "GFPass",
  -- Règle de dégâts de la redzone, partagée serveur / client (gf_redzone/regles.lua).
  "GFRedzoneRegles",
  -- Tableau des scores de la redzone (gf_redzone/tableau.lua).
  "GFRedzoneTableau",
  -- Anti-écrasement en redzone et en attaque (gf_core/ecrasement.lua).
  "GfEcrasement",
  -- Crosshair du menu pause : formes et profils (gf_menu/crosshair_regles.lua).
  "GFCrosshairRegles",
  -- Modules partagés de la passerelle de test NUI (gf_testbridge).
  "GfTestbridge",
  "GfTestbridgeGuard",
  "GfModes",
  "GardeEtat",
  -- Garde réseau de gf_core (net_guard.lua).
  "GardeReseau",
  -- Rejeu d'une apparition ratée (gf_core/apparition.lua).
  "Apparition",
  -- Globale fournie par le runtime FiveM (W112 sur les champs mutés).
  "GlobalState",
  "Journal",
  "MigrationPlan",
  "Migrations",
  "MySQL",
  "RateLimit",
  "Validation",
  -- Règle pure du départ en combat et du crédit du tueur (gf_core/depart_combat.lua, SEC-21).
  "DepartCombat",
  "WeaponAccessories",
  "ShotValidation",
  -- Droits et bannissements (gf_core : droits.lua, bans_pur.lua, roles.lua, bans.lua).
  "Droits",
  "BansPur",
  "GfRoles",
  "GfBans",
  -- Journal d'administration et sa file mémoire (gf_admin : audit.lua, file_journal.lua).
  "GfAudit",
  "FileJournal",
  "TexteAdmin",
  "GfSanctions",
  "GfDroitsAdmin", "GfDemandesAdmin",
  "Service",
  "TerrassePrete",
  -- Victimes d'un weaponDamageEvent (gf_core/victimes.lua).
  "Victimes",
}

-- Le code vendorisé de [cfx-default] provient des ressources Cfx par défaut.
-- Il n'est pas maintenu ici et n'a pas à être corrigé par ce dépôt : on
-- l'exclut de l'analyse plutôt que d'ignorer globalement ses avertissements.
exclude_files = {
  "server-data/resources/**/baseevents/**",
  "server-data/resources/**/mapmanager/**",
  "server-data/resources/**/spawnmanager/**",
  -- Ressource tierce vendorisée, comme [cfx-default] : non maintenue ici.
  "server-data/resources/**/oxmysql/**",
}

-- Les lignes longues restantes sont héritées du code SOL existant. La
-- limite est fixée à 200 colonnes pour laisser passer l'existant tout en
-- signalant les nouvelles lignes déraisonnables.
max_line_length = 200
