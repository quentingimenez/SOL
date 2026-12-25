"""Tests du registre des contrats entre ressources SOL.

Couvre les extracteurs purs de `scripts/contrats.py` (exports fournis et
consommés, événements, state bags, dépendances), le calcul de la dette
(cycles de longueur deux et dépendances cachées), le déterminisme de la
documentation générée, et une vérification d'intégration sur le vrai dépôt.

Lancement local :  python -m unittest tests.test_contrats -v
"""

from __future__ import annotations

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

RACINE = Path(__file__).resolve().parents[1]


def charger_script(nom: str):
    """Charge un script du dossier `scripts/` comme module importable."""
    chemin = RACINE / "scripts" / f"{nom}.py"
    spec = importlib.util.spec_from_file_location(nom, chemin)
    module = importlib.util.module_from_spec(spec)
    sys.modules[nom] = module
    spec.loader.exec_module(module)
    return module


contrats = charger_script("contrats")


def contrat(
    ressource: str,
    *,
    consomme: list[str] | None = None,
    dures: list[str] | None = None,
    optionnelles: list[str] | None = None,
) -> dict:
    """Fabrique un contrat complet en mémoire, avec des listes vides par défaut."""
    return {
        "ressource": ressource,
        "exports": [],
        "consomme": list(consomme or []),
        "emet": [],
        "ecoute": [],
        "state_bags": {"ecrit": [], "lit": []},
        "dependances": {
            "dures": list(dures or []),
            "optionnelles": list(optionnelles or []),
        },
        "dette": [],
    }


class VerificationDuDepot(unittest.TestCase):
    """Le registre et la documentation du vrai dépôt sont à jour."""

    def test_publications_du_garage(self) -> None:
        chemin = RACINE / "server-data" / "resources" / "[sol]" / "gf_inventory" / "garage.lua"
        state = contrats.extraire_state_bags(chemin.read_text(encoding="utf-8"))
        self.assertIn("gf_vehicle", state["ecrit"])
        self.assertIn("gf_vehicle_custom", state["ecrit"])

    def test_verifier_ne_signale_aucun_ecart(self) -> None:
        messages = contrats.verifier(RACINE)
        self.assertEqual(
            messages,
            [],
            "Écarts de contrats dans le dépôt :\n" + "\n".join(messages),
        )

    def test_domination_declare_les_exports_de_core(self) -> None:
        consomme = contrats.extraire_contrat(RACINE, "gf_domination")["consomme"]
        self.assertNotIn("gf_core:GetEquippedWeapons", consomme)  # ResolveSelection lit déjà le casier
        for nom in ("BuildWeaponList", "GetMode", "Peut", "RegisterMode",
                    "ResolveSelection", "SetMode", "SetTeam", "Spawn", "UpdateWeapons"):
            self.assertIn(f"gf_core:{nom}", consomme)
        for nom in ("Session", "MemeSession", "Route"):
            self.assertIn(f"gf_db:{nom}", consomme)
        self.assertEqual(
            ["gf:matchAborted", "gf:matchEnded", "gf:matchResults", "gf:matchStarted",
             "gf:modeKill", "gf:participationRetiree"],
            contrats.extraire_contrat(RACINE, "gf_domination")["emet"],
        )

    def test_le_pass_execute_le_reglement_partage(self) -> None:
        extrait = contrats.extraire_contrat(RACINE, "gf_pass")
        for nom in ("gf_db:Session", "gf_db:MemeSession", "gf_db:Pret", "gf_db:Route",
                    "gf_inventory:ColorisArme", "gf_inventory:ActualiserCasier",
                    "gf_stats:EnregistrerRecu"):
            self.assertIn(nom, extrait["consomme"])
        self.assertEqual(["gf_stats:reglementIncertain", "gf_stats:soldeModifie"], extrait["emet"])
        self.assertEqual(["gf:matchEnded", "gf:modeKill", "gf_db:sessionRouverte"], extrait["ecoute"])

    def test_seuls_les_scripts_sol_importes_sont_attribues_a_la_ressource(self) -> None:
        with tempfile.TemporaryDirectory() as temporaire:
            racine = Path(temporaire)
            sol = racine / "server-data/resources/[sol]"
            a, b = sol / "gf_a", sol / "gf_b"
            a.mkdir(parents=True)
            b.mkdir()
            (a / "fxmanifest.lua").write_text(
                "server_scripts {'@oxmysql/lib/MySQL.lua','@gf_b/reglement.lua'}\n"
                "client_script('@gf_b/client.lua')\n"
                "shared_script '@gf_b/commun.lua'\n"
                "-- server_script '@gf_b/absent.lua'\n"
                "files { '@gf_b/ignore.lua' }\n",
                encoding="utf-8",
            )
            (a / "code.lua").write_text("c:Fantome()", encoding="utf-8")
            (b / "reglement.lua").write_text("local c=exports.gf_core\nc:Peut()", encoding="utf-8")
            (b / "client.lua").write_text("exports.gf_ui:Ouvrir()", encoding="utf-8")
            (b / "commun.lua").write_text("TriggerEvent('gf_b:trace')", encoding="utf-8")
            (b / "ignore.lua").write_text("exports.gf_core:Ignore()", encoding="utf-8")
            extrait = contrats.extraire_contrat(racine, "gf_a")
            self.assertEqual(["gf_core:Peut", "gf_ui:Ouvrir"], extrait["consomme"])
            self.assertEqual(["gf_b:trace"], extrait["emet"])
            for chemin in ("@gf_b/absent.lua", "@gf_b/../gf_a/code.lua", "@gf_b//absolu.lua"):
                with self.subTest(chemin=chemin), self.assertRaises(OSError):
                    (a / "fxmanifest.lua").write_text(f"server_script '{chemin}'", encoding="utf-8")
                    contrats.extraire_contrat(racine, "gf_a")

    def test_un_alias_ne_sort_pas_de_son_fichier(self) -> None:
        with tempfile.TemporaryDirectory() as temporaire:
            racine = Path(temporaire)
            dossier = racine / "server-data/resources/[sol]/gf_a"
            dossier.mkdir(parents=True)
            (dossier / "fxmanifest.lua").write_text("", encoding="utf-8")
            (dossier / "a.lua").write_text("local c=exports.gf_core\nc:Peut()", encoding="utf-8")
            (dossier / "b.lua").write_text("c:Fantome()", encoding="utf-8")
            self.assertEqual(["gf_core:Peut"], contrats.extraire_contrat(racine, "gf_a")["consomme"])


class ExtracteursLua(unittest.TestCase):
    """Les extracteurs agissent sur de petites chaînes Lua, sans fichier."""

    def test_export_fourni(self) -> None:
        texte = "exports('Donne', function(src) return src end)"
        self.assertEqual(contrats.extraire_exports(texte), ["Donne"])

    def test_exports_consommes_sous_les_trois_formes(self) -> None:
        texte = "local equipe = exports.gf_core:GetTeam(1)\nlocal cartes = exports.gf_maps.GetActiveMaps('attack')\nexports['gf_ui']:Notify(src, 'salut')\nlocal equipe2 = exports.gf_core:GetTeam(src)"
        self.assertEqual(
            contrats.extraire_consommes(texte, "gf_attack"),
            ["gf_core:GetTeam", "gf_maps:GetActiveMaps", "gf_ui:Notify"],
        )

    def test_export_de_la_propre_ressource_ignore(self) -> None:
        texte = "exports.gf_self:Interne()\nexports['gf_self']:Interne()"
        self.assertEqual(contrats.extraire_consommes(texte, "gf_self"), [])

    def test_alias_et_reaffectation(self) -> None:
        texte = """
            local core = exports.gf_core
            core:Peut(1)
            local resultat = exports.gf_core:GetMode(1)
            resultat:Faux()
            core = {}
            core:Ignore()
            core = exports["gf_lobby"]
            core.Lire()
            local interne = exports.gf_self
            interne:Ignore()
        """
        self.assertEqual(contrats.extraire_consommes(texte, "gf_self"),
                         ["gf_core:GetMode", "gf_core:Peut", "gf_lobby:Lire"])

    def test_livraisons_attaque_alias_en_troisieme_position(self) -> None:
        texte = """
            local L, V, core = GfAttackLivraisons, GfAttackVisites, exports.gf_core
            L:Interne()
            V:Interne()
            local armes = core:GetOwnedWeapons(p.route)
            core:GiveWeapons(p.route, choix, nil, actuelle)
            core:Spawn(p.route, opts)
        """
        self.assertEqual(contrats.extraire_consommes(texte, "gf_attack"),
                         ["gf_core:GetOwnedWeapons", "gf_core:GiveWeapons", "gf_core:Spawn"])

    def test_alias_multiples_et_valeurs_manquantes(self) -> None:
        texte = """
            local a <const>, b, c, d = exports["gf_core"], choisir(1, {2, 3}), exports.gf_ui
            a:Mode() b:Ignore() c:Ouvrir() d:Ignore()
            local compte, jeton = exports.gf_db:Session(1)
            compte:Ignore() jeton:Ignore()
            do local a, c a:Ignore() c:Ignore() end
            a:Final()
        """
        self.assertEqual(contrats.extraire_consommes(texte, "gf_a"),
                         ["gf_core:Final", "gf_core:Mode", "gf_db:Session", "gf_ui:Ouvrir"])

    def test_expressions_lua_avant_un_alias_local(self) -> None:
        for expression in ("0xFF", "0x1.Ap-2", "1e3", ".5E+2", "tostring 'outil'", 'tostring "x"',
                           "tostring [=[outil]=]", "type {1, 2}"):
            with self.subTest(expression=expression):
                texte = f"local mask, core = {expression}, exports.gf_core; core:GetMode(3)"
                self.assertEqual(["gf_core:GetMode"], contrats.extraire_consommes(texte, "gf_test"))

    def test_affectations_melant_noms_et_champs(self) -> None:
        for affectation in ("c, t.c = exports.gf_ui, 1", "t.c, c = 1, exports.gf_ui",
                            "c, t[1] = exports.gf_ui, 1", "t[1], c = 1, exports.gf_ui",
                            "t.obj[1].c, c, t.a = 1, exports.gf_ui, 3"):
            with self.subTest(affectation=affectation):
                texte = f"local c=exports.gf_core; local t={{}}; {affectation}; c:Open()"
                self.assertEqual(["gf_ui:Open"], contrats.extraire_consommes(texte, "gf_test"))
        texte = "local c=exports.gf_core; local t={}; t[c:Index()], c = c:Avant(), exports.gf_ui; c:Open()"
        self.assertEqual(["gf_core:Avant", "gf_core:Index", "gf_ui:Open"], contrats.extraire_consommes(texte, "gf_test"))

    def test_champ_apres_appel_dans_une_reaffectation_groupee(self) -> None:
        prelude = (
            "local c = exports.gf_core; local t = {}; "
            "function t:obtenir() return self end; local function obtenir() return t end; "
        )
        for champ in ("t:obtenir().c", "obtenir().c", "t:obtenir()[1]", "obtenir().sous.c"):
            for action in (f"{champ}, c = 1, exports.gf_ui", f"c, {champ} = exports.gf_ui, 1"):
                with self.subTest(action=action):
                    texte = prelude + action + "; c:Open()"
                    self.assertEqual(["gf_ui:Open"], contrats.extraire_consommes(texte, "gf_test"))

    def test_self_implicite_limite_a_la_methode(self) -> None:
        texte = """
            local self = exports.gf_core
            function t:test() self:Ignore() end
            function t.test() self:Peut() end
            self:GetMode()
        """
        self.assertEqual(["gf_core:GetMode", "gf_core:Peut"], contrats.extraire_consommes(texte, "gf_test"))

    def test_declaration_groupee_ne_masque_rien_pendant_les_initialisations(self) -> None:
        texte = """
            local core = exports.gf_core
            do
                local core, exports, resultat = exports.gf_ui, {}, core:Peut(1)
                core:Fermer()
                exports.gf_faux:Ignore()
                resultat:Ignore()
            end
            do local core, autre = {}, 1, core:GetMode(2) core:Ignore() end
            core:Suite()
        """
        self.assertEqual(contrats.extraire_consommes(texte, "gf_a"),
                         ["gf_core:GetMode", "gf_core:Peut", "gf_core:Suite", "gf_ui:Fermer"])

    def test_reaffectation_groupee_des_alias(self) -> None:
        texte = """
            local c = exports.gf_core
            local autre
            c, autre = {}, exports.gf_ui
            c:Ignore() autre:Ouvrir()
            c, autre = exports.gf_maps, autre:Fermer()
            c:Cartes() autre:Ignore()
        """
        self.assertEqual(contrats.extraire_consommes(texte, "gf_a"),
                         ["gf_maps:Cartes", "gf_ui:Fermer", "gf_ui:Ouvrir"])

    def test_initialisation_par_fonction_avec_alias_exterieur(self) -> None:
        texte = """
            local core = exports.gf_core
            do
                local core, ui = function(src)
                    if src then return core:GetMode(src), core:GetTeam(src) end
                end, exports.gf_ui
                ui:Ouvrir() core:Ignore()
            end
            core:Final()
        """
        self.assertEqual(contrats.extraire_consommes(texte, "gf_a"),
                         ["gf_core:Final", "gf_core:GetMode", "gf_core:GetTeam", "gf_ui:Ouvrir"])

    def test_noms_masques_et_blocs_imbriques(self) -> None:
        texte = """
            local c = exports.gf_core
            local function f(c) c:Non() end
            for c in pairs(t) do c:Non() end
            if a then local c = {} c:Non()
            elseif b then local c=exports.gf_ui c:Ferme()
            else c:Mode() end
            do local c end
            local function h() return c:Appel() end
            do local c = {} c:Non() end
            c:Final()
        """
        self.assertEqual(contrats.extraire_consommes(texte, "gf_a"),
                         ["gf_core:Appel", "gf_core:Final", "gf_core:Mode", "gf_ui:Ferme"])

    def test_faux_alias_dans_les_textes_et_commentaires(self) -> None:
        texte = """
            local core = exports.gf_core
            -- core:Commentaire()
            --[=[ core:CommentaireLong() ]=]
            local texte = [==[core:Chaine() exports.gf_core:Autre()]==]
            print('core:Chaine() -- texte')
            local objet = { core = 1 }
            objet.core:Champ()
            core:Vrai()
        """
        self.assertEqual(contrats.extraire_consommes(texte, "gf_a"), ["gf_core:Vrai"])

    def test_boucle_numerique_et_constante_lua(self) -> None:
        texte = """
            local c = exports.gf_core
            for c = 1, 3 do c:Non() end
            c:Vrai()
            local inv <const> = exports['gf_inventory']
            inv:Lire()
            do
                local exports = {}
                local masque = exports.gf_faux
                masque:Non()
            end
        """
        self.assertEqual(contrats.extraire_consommes(texte, "gf_a"),
                         ["gf_core:Vrai", "gf_inventory:Lire"])

    def test_valeur_de_droite_lue_avant_reecriture_ou_masquage(self) -> None:
        for texte, attendu in (
            ("c=c:GetMode(1) c:Non()", ["gf_core:GetMode"]),
            ("do local c=c:GetMode(1) c:Non() end c:Peut(2)", ["gf_core:GetMode", "gf_core:Peut"]),
            ("c = choisir(c:Peut(1), c:GetMode(1)) c:Non()", ["gf_core:GetMode", "gf_core:Peut"]),
            ("local c = c:Peut(1) or c:GetMode(1) c:Non()", ["gf_core:GetMode", "gf_core:Peut"]),
        ):
            with self.subTest(texte=texte):
                self.assertEqual(contrats.extraire_consommes("local c=exports.gf_core; " + texte, "gf_a"), attendu)

    def test_portee_de_repeat_inclut_la_condition_until(self) -> None:
        texte = """
            local c = exports.gf_ui
            repeat local c = exports.gf_core until c:Peut(1) and c:GetMode(1) == 'lobby'
            c:Ferme()
            repeat local seul = exports.gf_core until seul:Valide(1)
            seul:Non()
        """
        self.assertEqual(contrats.extraire_consommes(texte, "gf_a"),
                         ["gf_core:GetMode", "gf_core:Peut", "gf_core:Valide", "gf_ui:Ferme"])

    def test_evenements_emis_et_ecoutes(self) -> None:
        texte = "TriggerEvent('gf:bus')\nTriggerClientEvent('gf_ui:notify', -1, 'salut')\nRegisterNetEvent('gf:busEchange')\nAddEventHandler('gf_autre:evt', handler)\nTriggerServerEvent(nomDynamique)"
        self.assertEqual(
            contrats.extraire_evenements_emis(texte, "gf_core"),
            ["gf:bus", "gf_ui:notify"],
        )
        self.assertEqual(
            contrats.extraire_evenements_ecoutes(texte, "gf_core"),
            ["gf:busEchange", "gf_autre:evt"],
        )

    def test_prefixe_propre_ignore(self) -> None:
        texte = "TriggerEvent('gf_self:interne')\nAddEventHandler('gf_self:interne', handler)"
        self.assertEqual(contrats.extraire_evenements_emis(texte, "gf_self"), [])
        self.assertEqual(contrats.extraire_evenements_ecoutes(texte, "gf_self"), [])

    def test_state_bags_ecrits_et_lus(self) -> None:
        """Une clé écrite reste aussi une lecture quand le code la relit."""
        texte = "Player(src).state:set('gf_team', 'a', true)\nGlobalState:set('gf_base', 'x', true)\nGlobalState.gf_version = 2\nlocal mode = LocalPlayer.state.gf_mode\nif LocalPlayer.state.gf_alive then return end\nlocal base = GlobalState.gf_base"
        state = contrats.extraire_state_bags(texte)
        self.assertEqual(state["ecrit"], ["gf_base", "gf_team", "gf_version"])
        self.assertEqual(
            state["lit"],
            ["gf_alive", "gf_base", "gf_mode"],
            "gf_base est écrite puis relue : la lecture ne doit pas disparaître",
        )


class DetteSurDonneesMemoire(unittest.TestCase):
    """Cycles et dépendances cachées calculés sans toucher au dépôt."""

    def test_cycle_de_longueur_deux(self) -> None:
        contrats_du_cycle = {
            "gf_a": contrat("gf_a", consomme=["gf_b:Fournit"]),
            "gf_b": contrat("gf_b", consomme=["gf_a:Autre"]),
        }
        self.assertEqual(contrats.cycles_deux(contrats_du_cycle), [("gf_a", "gf_b")])
        dette = contrats.dette_attendue(contrats_du_cycle)
        self.assertIn("cycle:gf_b", dette["gf_a"])
        self.assertIn("cycle:gf_a", dette["gf_b"])

    def test_cycle_par_dependance_dure(self) -> None:
        contrats_du_cycle = {
            "gf_a": contrat("gf_a", dures=["gf_b"]),
            "gf_b": contrat("gf_b", consomme=["gf_a:Autre"]),
        }
        self.assertEqual(contrats.cycles_deux(contrats_du_cycle), [("gf_a", "gf_b")])

    def test_dependance_cachee_selon_les_dependances(self) -> None:
        sans_dependance = contrat("gf_a", consomme=["gf_b:Fournit"])
        self.assertEqual(
            contrats.dependances_cachees(sans_dependance),
            ["dependance-cachee:gf_b"],
        )
        with self.subTest(dependance="dure"):
            avec_dure = contrat(
                "gf_a", consomme=["gf_b:Fournit"], dures=["gf_b"]
            )
            self.assertEqual(contrats.dependances_cachees(avec_dure), [])
        with self.subTest(dependance="optionnelle"):
            avec_optionnelle = contrat(
                "gf_a", consomme=["gf_b:Fournit"], optionnelles=["gf_b"]
            )
            self.assertEqual(contrats.dependances_cachees(avec_optionnelle), [])

    def test_dette_attendue_triee_et_complete(self) -> None:
        contrats_avec_dette = {
            "gf_a": contrat("gf_a", consomme=["gf_b:Fournit"]),
            "gf_b": contrat("gf_b", consomme=["gf_a:Autre"]),
            "gf_c": contrat("gf_c", consomme=["gf_z:Manquant"]),
        }
        self.assertEqual(
            contrats.dette_attendue(contrats_avec_dette),
            {
                "gf_a": ["cycle:gf_b", "dependance-cachee:gf_b"],
                "gf_b": ["cycle:gf_a", "dependance-cachee:gf_a"],
                "gf_c": ["dependance-cachee:gf_z"],
            },
        )


class DocumentationGeneree(unittest.TestCase):
    """Le générateur de documentation est déterministe et sans effet de bord."""

    def test_generation_deterministe_et_newline_final(self) -> None:
        premier = {
            "gf_a": contrat("gf_a", consomme=["gf_b:Fournit"]),
            "gf_b": contrat("gf_b"),
        }
        inverse = {"gf_b": contrat("gf_b"), "gf_a": contrat("gf_a", consomme=["gf_b:Fournit"])}
        texte = contrats.generer_doc(premier)
        self.assertEqual(texte, contrats.generer_doc(premier))
        self.assertEqual(texte, contrats.generer_doc(inverse))
        self.assertTrue(texte.endswith("\n"), "la documentation doit se terminer par un newline")


if __name__ == "__main__":
    unittest.main()
