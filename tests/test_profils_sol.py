"""Contrôle les valeurs réellement chargées par FiveM."""
import itertools
import json
import math
import re
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

DATA = Path(__file__).resolve().parents[1] / "server-data/resources/[sol]/gf_weapons/data"


class Equilibre(unittest.TestCase):
    def test_torse_et_chargeurs(self):
        uniques = set()
        for path in DATA.glob("*/weapons.meta"):
            source = re.sub(r"<\?xml.*?\?>", "", path.read_text("utf-8-sig"))
            info = ET.fromstring(source).find(".//Item[@type='CWeaponInfo']")
            nom = info.findtext("Name").upper()

            def valeur(tag, info=info):
                return float(info.find(tag).get("value"))

            plombs = valeur("BulletsInBatch")
            impact = valeur("Damage") * valeur("NetworkPlayerDamageModifier")
            tirs = math.ceil(200 / (impact * plombs))
            if tirs == 1:
                uniques.add(nom)
                self.assertEqual(valeur("ClipSize"), 1, nom)
                self.assertEqual(info.findtext("FireType"), "INSTANT_HIT")
                self.assertNotEqual(info.findtext("Group"), "GROUP_SNIPER")
                self.assertGreaterEqual(valeur("WeaponRange"), 150)
                self.assertGreaterEqual(impact * valeur("DamageFallOffModifier"), 200)
                self.assertNotIn("FirstPersonScope", info.findtext("WeaponFlags"))
                self.assertNotIn("SNIPER_", info.findtext("DefaultCameraHash"))
                for component in path.parent.rglob("weaponcomponents.meta"):
                    xml = component.read_text("utf-8-sig")
                    self.assertNotIn("SNIPER_AIM_CAMERA", xml)
                    for size in re.findall(r'<ClipSize value="(\d+)"', xml):
                        self.assertEqual(int(size), 1, nom)
            elif plombs > 1:
                interval = valeur("TimeBetweenShots")
                if info.findtext("StatName") == "ASLTSHTGN":
                    self.assertIn("Automatic", info.findtext("WeaponFlags").split())
                    self.assertTrue(0.35 <= interval <= 0.40, nom)
                elif info.findtext("StatName") == "DBSHGN":
                    self.assertEqual(valeur("ClipSize"), 2)
                    self.assertTrue(0.18 <= interval <= 0.25)
                elif nom == "WEAPON_SPAS12":
                    self.assertTrue(0.55 <= interval <= 0.70)
                else:
                    self.assertTrue(0.75 <= interval <= 0.85, nom)
                self.assertEqual(plombs, 8)
                self.assertEqual(tirs, 2, nom)
                self.assertEqual(math.ceil(200 / (impact * 6)), 3, nom)
                self.assertLessEqual(valeur("DamageFallOffRangeMin"), 6)
            else:
                self.assertIn(tirs, (5, 6, 7), nom)
                self.assertTrue(0.35 <= (tirs - 1) * valeur("TimeBetweenShots") <= 1.1, nom)
        self.assertEqual(uniques, {"WEAPON_" + n for n in ("BONEPER", "DRAGUNOV", "PMK14", "DBCARROT")})


    def test_progression_au_torse(self):
        source = (DATA.parents[1] / "gf_ui/html/weapon-data.js").read_text("utf8")
        profils = [json.loads(line.split(": ", 1)[1][:-1]) for line in source.splitlines() if line.startswith('  "')]
        niveaux = ["commun", "rare", "epique", "legendaire", "mythique"]
        temps = {niveau: [] for niveau in niveaux}
        for p in profils:
            self.assertGreater(p["reloadSeconds"], 0)
            if p["shots"] < 5 or not p["interval"]:
                continue
            self.assertEqual(p["shots"], math.ceil(200 / p["damage"]))
            temps[p["rarity"]].append((p["shots"] - 1) * p["interval"])
        for bas, haut in itertools.pairwise(niveaux):
            self.assertGreater(min(temps[bas]), max(temps[haut]), (bas, haut))
        self.assertTrue(400 <= max(p["range"] or 0 for p in profils) <= 450)
