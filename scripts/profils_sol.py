"""Réglages SOL. Exécuter depuis la racine après modification du catalogue."""

from pathlib import Path
import re
import xml.etree.ElementTree as ET
import json
from math import ceil

root = Path("server-data/resources/[sol]")
config = (root / "gf_core/config.lua").read_text("utf8")
rows = re.findall(
    r"^    (\w+)\s*= \{ name = '([^']+)'.*?category = '(.*?)',\s+ammo", config, re.M
)
data = {
    i.findtext("Name").upper(): (p, i)
    for p in (root / "gf_weapons/data").glob("*/weapons.meta")
    for i in ET.fromstring(
        re.sub(r"<\?xml.*?\?>", "", p.read_text("utf-8-sig"))
    ).iterfind(".//Item[@type='CWeaponInfo']")
}
colors = json.loads((root / "gf_menu/html/data/coloris.json").read_text("utf8"))


def family(w):
    return colors.get(w.upper(), {}).get("famille", w.upper()[7:])


tiers = ["commun", "rare", "epique", "legendaire", "mythique"]
groups = [
    "SPECIALCARBINE APPISTOL AN94 BIZON FAMAS MICRODRACO FMICRODRACO ARP DRACOVVS PM4 ZPAP92 RMDRACOPISTOL RMMICRODRACO RM4INCHARPBLUE RM3INCHCUSTOMTAN 223ARPISTOL M10 MPA PMP9 HHMP40 MP5VVS RMMOSSBERG500 SOS",
    "AKFEMVVS ARPFEMVVS HK33VVS PM4A1 PMK181 PSCAR SKELETONARP MPXVVS WTARP BLUEARP762 FLAGAR RM15INCHARPCSTM RM300BLKCUSTOM RM4INCHARPBINARY RM4INCHFULLYARP RMILLEGALDRACO RC4INCHARP RCAR15 RCBIGAK RCM4 ASVAL CX9_SMG HAHA74U RCBERETTA RCSCORPION SCORPIONVVS VELVVS BFSHOTTY SPAS12 WATERPUMP",
    "REVENANT15 AUGVVS MTZFEM VVSMPXQ BIGDRAKEY MONEYAK12 RCSCAR RESONANT WIREAK74U WIREARP WIREAUG WIRESIG AKPAJ BULLPAJ SUNAK ANGEL9VVS SMGPAJ SUNSMG WATERSMG RENZSMG JAK12 SHOTPAJ WATERSHOTGUN",
    "AKBADBOY AKBOMBON AKLOVENOTE AKLOVER AKV9 M4LOVER QUEENBEE16 ROSE SCARH SPIDERAK CUTIEVVS WINTERDRUMRED SUNCHASER DRAGUNOV PMK14",
    "WOLFRIFLE RRC3_ACHROMIC SUNCHASEREASTER DBCARROT BONEPER AKFROST M4ROSE CANDYAK GHOSTFAIR PUMPKIN GLASSMP5 WIREASVAL AKCUPID M4GINGER",
]
ranks = {name: r for r, line in enumerate(groups) for name in line.split()}
single = {"BONEPER", "DRAGUNOV", "PMK14", "DBCARROT"}
base = root / "gf_weapons/data"
patch = base / "GF_VANILLA_60/vanilla60.patch.meta"
profiles = {}
pellets = {}


def edit(p, fn):
    old = p.read_bytes()
    new = fn(old.decode("utf8")).encode("utf8")
    if new != old:
        p.write_bytes(new)


def number(s, tag, v):
    return re.sub(rf'(<{tag}\s+value=")[^"]+', lambda m: m[1] + str(v), s)


def unscoped(s):
    for tag, value in {
        "DefaultCameraHash": "DEFAULT_THIRD_PERSON_PED_AIM_CAMERA",
        "CoverCameraHash": "DEFAULT_THIRD_PERSON_PED_AIM_IN_COVER_CAMERA",
        "RunAndGunCameraHash": "DEFAULT_THIRD_PERSON_PED_RUN_AND_GUN_CAMERA",
        "CinematicShootingCameraHash": "DEFAULT_THIRD_PERSON_PED_CINEMATIC_SHOOTING_CAMERA",
        "ReticuleStyleHash": "WEAPON_PISTOL",
        "FirstPersonReticuleStyleHash": "",
        "CoverReadyToFireCameraHash": "",
        "CameraHash": "",
        "ReticuleHash": "",
    }.items():
        s = re.sub(
            rf"<{tag}(?:\s*/>|>[^<]*</{tag}>)",
            f"<{tag}>{value}</{tag}>" if value else f"<{tag}/>",
            s,
        )
    s = re.sub(
        r" (?:FirstPersonScope|DisableFPSAimForScope|AllowMovementDuringFirstPersonScope|Automatic)\b",
        "",
        s,
    )
    s = re.sub(r'<AimingInfo ref="[^"]+"', '<AimingInfo ref="PISTOL_2H_BASE_STRAFE"', s)
    return number(s, "ClipSize", 1)


def apply(s):
    if one:
        s = unscoped(s)
        s = s.replace("DELAYED_HIT", "INSTANT_HIT").replace("GROUP_SNIPER</Group>", "GROUP_PISTOL</Group>")
        s = s.replace("WHEEL_SNIPER", "WHEEL_PISTOL").replace('ref="AMMO_SNIPER"', 'ref="AMMO_PISTOL"')
    if pump and automatic and " Automatic " not in s:
        s = s.replace(
            "<WeaponFlags>CarriedInHand ", "<WeaponFlags>CarriedInHand Automatic "
        )
    for tag, value in settings.items():
        s = number(s, tag, f"{value:.6f}")
    return s


def clips(folder, info):
    sizes = {}
    for path in folder.rglob("weaponcomponents.meta"):
        xml = ET.fromstring(re.sub(r"<\?xml.*?\?>", "", path.read_text("utf-8-sig")))
        for item in xml.iterfind(".//Item[@type='CWeaponComponentClipInfo']"):
            if item.find("ClipSize") is not None:
                sizes[item.findtext("Name").upper()] = int(
                    item.find("ClipSize").get("value")
                )
    size = int(info.find("ClipSize").get("value"))
    for entry in info.findall("AttachPoints/Item/Components/Item"):
        if (
            entry.find("Default") is not None
            and entry.find("Default").get("value") == "true"
        ):
            size = sizes.get(entry.findtext("Name").upper(), size)
    return size, sizes


for key, w, cat in rows:
    f = family(w)
    r = ranks[f]
    one = f in single
    pump = cat.endswith("pompe") and not one
    damage = [30, 32, 35, 38, 42][r]
    if one:
        damage, interval, start, end, fall, reload = 210, 1.15, 400, (450 if r == 4 else 410), 1, 0.85
    elif pump:
        # Intervalle, portée à pleine puissance, vitesse de recharge, dispersion.
        damage, end, fall = 13, 32 + 3 * r, 0.18
        automatic = data[w.upper()][1].findtext("StatName") == "ASLTSHTGN"
        interval, start, reload, spread = {
            "SHOTPAJ": (0.21, 3, 0.94, 0.10),
            "BFSHOTTY": (0.40, 3, 0.92, 0.090),
            "WINTERDRUMRED": (0.40, 3, 0.92, 0.090),
            "JAK12": (0.38, 3.5, 0.95, 0.088),
            "SUNCHASER": (0.36, 4, 1, 0.085),
            "SUNCHASEREASTER": (0.35, 4, 1.04, 0.085),
            "SPAS12": (0.64, 5, 1.05, 0.075),
            "RMMOSSBERG500": (0.80, 5, 1, 0.075),
            "SOS": (0.82, 5, 1, 0.075),
            "WATERPUMP": (0.78, 5, 1.02, 0.074),
            "WATERSHOTGUN": (0.76, 5, 1.04, 0.073),
        }[f]
    else:
        # Premier tir à t=0. Les armes rapides demandent plus d'impacts.
        smg = cat == "Mitraillette"
        targets = [660, 624, 585, 545, 504] if smg else [690, 648, 605, 565, 524]
        interval = round(targets[r] / (ceil(200 / damage) - 1)) / 1000
        if smg:
            start, end, fall, reload = 32 + r * 7, 180 + r * 35, 0.40, 1.08 + r * 0.035
        elif cat == "Mitrailleuse":
            start, end, fall, reload = 85, 360, 0.57, 0.88
        else:
            start, end, fall, reload = 65 + r * 12, 260 + r * 45, 0.58, 1 + r * 0.035
    settings = dict(
        Damage=damage,
        NetworkPlayerDamageModifier=1,
        NetworkHeadShotPlayerDamageModifier=1 if one or pump else 1.5,
        TimeBetweenShots=interval,
        WeaponRange=end,
        DamageFallOffRangeMin=start,
        DamageFallOffRangeMax=end,
        DamageFallOffModifier=fall,
        AnimReloadRate=reload,
    )
    if one:
        settings.update(
            AccuracySpread=0.35,
            BatchSpread=0,
            ZoomFactorForAccurateMode=1,
            CameraFov=45,
            FirstPersonScopeFov=45,
        )
    if pump:
        settings.update(BatchSpread=spread, AccuracySpread=2.5)
    if key == "appistol":
        size, sizes = 18, {"COMPONENT_APPISTOL_CLIP_02": 36}
        interval = start = end = reload = None
    elif key == "special":
        edit(
            patch,
            lambda s: (
                s[: s.index("<Name>" + w + "</Name>")]
                + apply(s[s.index("<Name>" + w + "</Name>") :])
            ),
        )
        size, sizes = 30, {"GF_SPECIALCARBINE_CLIP_60": 60}
    else:
        p, i = data[w.upper()]
        edit(p, apply)
        if one:
            for path in p.parent.rglob("weaponcomponents.meta"):
                edit(path, unscoped)
        if pump:
            pellets[i.findtext("Name")] = damage
        size, sizes = clips(p.parent, i)
        if one:
            size = 1
    style = None
    if pump:
        style = (
            "Double canon"
            if f == "SHOTPAJ"
            else "Automatique"
            if automatic
            else "SPAS-12"
            if f == "SPAS12"
            else "À pompe"
        )
    if one:
        style = "Tir unique"
    # Repères de départ en secondes, remplacés par la mesure locale du chargeur vide.
    if one:
        seconds = 2.2
    elif pump:
        seconds = 2.6 if automatic else (2.1 if f == "SHOTPAJ" else 0.55 + 0.55 * size)
    else:
        seconds = {"Mitraillette": 2.2, "Mitrailleuse": 3.8, "Pistolet": 1.6}.get(cat, 2.6)
    profiles[key] = dict(
        name=w,
        style=style,
        rarity=tiers[r],
        family=f,
        clip=size,
        clips=sizes,
        damage=damage,
        pellets=8 if pump else 1,
        shots=ceil(200 / (damage * (8 if pump else 1))),
        interval=interval,
        full=start,
        range=end,
        reloadSeconds=round(seconds / (reload or 1), 2),
    )
out = root / "gf_ui/html/weapon-data.js"
out.write_text(
    "// Généré par scripts/profils_sol.py\nwindow.SolWeapons = {\n"
    + "".join(
        "  " + json.dumps(k) + ": " + json.dumps(v, ensure_ascii=False) + ",\n"
        for k, v in profiles.items()
    )
    + "};\n",
    "utf8",
    newline="\n",
)
marker = "-- Profils générés par scripts/profils_sol.py"


def update(s):
    nl = "\r\n" if "\r\n" in s else "\n"
    lines = [marker, "Config.Profils = {"]
    for k, v in profiles.items():
        lines.append(
            "    %s = { rarete = '%s', famille = '%s' },"
            % (k, v["rarity"], v["family"])
        )
    lines.append("}")
    return s.split(marker)[0].rstrip() + nl + nl + nl.join(lines) + nl


edit(root / "gf_core/config_degats.lua", update)
for name, d in pellets.items():
    edit(
        root / "gf_core/config_degats.lua",
        lambda s: re.sub(
            "(" + name + r" = \{ damage = )\d+", lambda m: m[1] + str(d), s
        ),
    )
print(
    len(profiles), "armes", len(set(v["family"] for v in profiles.values())), "familles"
)
