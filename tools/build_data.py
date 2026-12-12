"""Build Data/Beasts.lua: every tameable beast in WoW Forever and the pet
abilities it teaches.

Sources (each kept in its own folder, passed on the command line):

  --cmangos  cMaNGOS classic-db full dump (ClassicDB_1_12_1_*.sql), GPL-3.0
             https://github.com/cmangos/classic-db
             vanilla tameable flag, family, attack speed
  --forevercore  folder of ForeverCore world SQL updates, GPL-2.0
             https://github.com/advocaite/TrinityCore/tree/forever (sql/custom/world)
             Forever's changes to tameable beasts and which abilities a
             tamed beast keeps (classic_pet_tame_spell)
  --eglink   EG Link output for WoW Forever, CC BY 4.0, data from Efficient Games
             https://github.com/JIVESCORP/eg-link-output-wowf (data/wowf/<build>/)
             live creature family / tameable flag, tames, Beast Training list
  --polestar Polestar forever-db (data/*.jsonl), GPL-3.0
             https://github.com/fitzforge/polestar/tree/main/forever-db
             Forever names, levels, rank, spawn points, map frames
  --pfquest  pfQuest db/units.lua, MIT, (c) Eric Mauser (Shagu)
             https://github.com/shagu/pfQuest
             spawn zones (AreaTable IDs) of vanilla beasts

Run:  python -I tools/build_data.py --cmangos ... --forevercore ... --eglink ... --polestar ... --pfquest ... --out Data/Beasts.lua
"""

import argparse
import glob
import json
import os
import re
import sys
from collections import Counter, defaultdict

# Continent map frames (Eastern Kingdoms, Kalimdor).
CONTINENTS = {1414, 1415, 1463, 1464}


# --- SQL helpers -------------------------------------------------------------

def sql_tuples(text):
    """Yield every parenthesised value tuple in an INSERT ... VALUES text."""
    i, n = 0, len(text)
    while i < n:
        if text[i] != "(":
            i += 1
            continue
        i += 1
        row, cur, in_str = [], [], False
        while i < n:
            c = text[i]
            if in_str:
                if c == "\\" and i + 1 < n:
                    cur.append(text[i + 1])
                    i += 2
                    continue
                if c == "'":
                    if i + 1 < n and text[i + 1] == "'":
                        cur.append("'")
                        i += 2
                        continue
                    in_str = False
                else:
                    cur.append(c)
            elif c == "'":
                in_str = True
            elif c == ",":
                row.append("".join(cur).strip())
                cur = []
            elif c == ")":
                row.append("".join(cur).strip())
                i += 1
                break
            else:
                cur.append(c)
            i += 1
        yield row


def read_cmangos(path):
    """creature_template rows: entry -> dict of the columns we need."""
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read()
    m = re.search(r"CREATE TABLE `creature_template` \((.*?)\n\) ENGINE", text, re.S)
    cols = re.findall(r"^\s+`(\w+)`", m.group(1), re.M)
    idx = {c: k for k, c in enumerate(cols)}
    out = {}
    for ins in re.finditer(r"INSERT INTO `creature_template` VALUES (.*?);\n", text, re.S):
        for row in sql_tuples(ins.group(1)):
            if len(row) != len(cols):
                continue
            entry = int(row[idx["Entry"]])
            out[entry] = {
                "name": row[idx["Name"]],
                "family": int(row[idx["Family"]]),
                "type": int(row[idx["CreatureType"]]),
                "typeFlags": int(row[idx["CreatureTypeFlags"]]),
                "rank": int(row[idx["Rank"]]),
                "attackTime": int(row[idx["MeleeBaseAttackTime"]]),
                "minLevel": int(row[idx["MinLevel"]]),
                "maxLevel": int(row[idx["MaxLevel"]]),
            }
    return out


def read_forevercore(folder):
    """Apply the ForeverCore world updates in file order.

    Returns (family overrides, tameable overrides, tame spells) where tameable
    is entry -> True/False and tame spells is entry -> set(spellId).
    Only explicit per-entry statements are used; the inferred bulk rules are
    skipped.
    """
    family, tameable = {}, {}
    tame = defaultdict(set)
    for path in sorted(glob.glob(os.path.join(folder, "*.sql"))):
        with open(path, encoding="utf-8", errors="replace") as f:
            text = f.read()
        # Strip comments.
        text = re.sub(r"--[^\n]*", "", text)
        for stmt in text.split(";"):
            s = " ".join(stmt.split())
            if not s:
                continue
            m = re.match(r"UPDATE `creature_template` SET `family` = (\d+) WHERE `entry` = (\d+)$", s)
            if m:
                family[int(m.group(2))] = int(m.group(1))
                continue
            m = re.match(r"UPDATE `creature_template_difficulty` SET `TypeFlags` = `TypeFlags` ([|&]) (~?)1 WHERE `Entry` = (\d+)$", s)
            if m:
                tameable[int(m.group(3))] = m.group(1) == "|"
                continue
            if s.startswith("INSERT INTO `tmp_cache_beasts`"):
                for row in sql_tuples(s.split("VALUES", 1)[1]):
                    entry, fam, bits = (int(x) for x in row)
                    family.setdefault(entry, fam)
                    if bits & 1:
                        tameable.setdefault(entry, True)
                continue
            if s.startswith("DELETE FROM `classic_pet_tame_spell`"):
                if "WHERE" not in s:
                    tame.clear()
                    continue
                m = re.search(r"`SpellId` IN \(([\d,\s]+)\)", s)
                if m:
                    ids = {int(x) for x in m.group(1).split(",")}
                    for entry in tame:
                        tame[entry] -= ids
                    continue
                m = re.search(r"IN \((\(.*\))\)$", s)
                if m:
                    for row in sql_tuples(m.group(1)):
                        tame[int(row[0])].discard(int(row[1]))
                continue
            if s.startswith("INSERT INTO `classic_pet_tame_spell`"):
                for row in sql_tuples(s.split("VALUES", 1)[1]):
                    tame[int(row[0])].add(int(row[1]))
    return family, tameable, {k: v for k, v in tame.items() if v}


def read_eglink(folder):
    """Newest-wins creature facts plus merged tames and Beast Training list."""
    builds = sorted(os.listdir(folder), key=lambda b: [int(x) for x in b.split(".")])
    creatures = {}
    tames = defaultdict(lambda: {"spells": Counter(), "speed": Counter()})
    training = {}
    for b in builds:
        p = os.path.join(folder, b, "creature_details.enUS.json")
        if os.path.exists(p):
            with open(p, encoding="utf-8") as f:
                for cid, c in json.load(f).get("creatures", {}).items():
                    creatures[int(cid)] = c
        p = os.path.join(folder, b, "hunter_pets.json")
        if os.path.exists(p):
            with open(p, encoding="utf-8") as f:
                hp = json.load(f)
            for cid, beast in hp.get("beasts", {}).items():
                t = beast.get("tames")
                if not t:
                    continue
                for sid, s in t.get("spells", {}).items():
                    if not s.get("passive"):
                        tames[int(cid)]["spells"][int(sid)] += s.get("count", 1)
                for sp, n in t.get("attackSpeed", {}).items():
                    tames[int(cid)]["speed"][sp] += n
            for sid, t in hp.get("training", {}).items():
                e = training.setdefault(int(sid), {"level": 0, "families": set()})
                if t.get("level"):
                    e["level"] = t["level"]
                e["families"].update(int(x) for x in t.get("families", {}))
    return creatures, tames, training


def read_pfquest(path):
    """npcID -> Counter(areaID: spawn count) from pfQuest's units.lua."""
    zones = defaultdict(Counter)
    cur = None
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            m = re.match(r"^  \[(\d+)\] = \{", line)
            if m:
                cur = int(m.group(1))
                continue
            m = re.match(r"^\s+\[\d+\] = \{ [-\d.]+, [-\d.]+, (\d+),", line)
            if m and cur is not None:
                zones[cur][int(m.group(1))] += 1
    return zones


def read_jsonl(path):
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line:
                yield json.loads(line)


# --- zones -------------------------------------------------------------------

def zone_finder(ui_maps):
    """Return f(map, x, y) -> uiMapID (or -map for maps without a frame)."""
    by_map = defaultdict(list)
    for r in ui_maps:
        by_map[r["map"]].append(r)

    def find(m, x, y):
        best, best_score = None, None
        for r in by_map.get(m, ()):
            if not (r["right"] <= y <= r["left"] and r["bottom"] <= x <= r["top"]):
                continue
            w, h = r["left"] - r["right"], r["top"] - r["bottom"]
            # How deep inside the frame the point is (0 at an edge, 0.5 in the
            # middle). Frames overlap at zone borders, so prefer the one the
            # point is well inside of, then the smaller one (cities, zones over
            # continents).
            depth = min(y - r["right"], r["left"] - y) / w, min(x - r["bottom"], r["top"] - x) / h
            # Continent frames only when no zone frame holds the point.
            score = (r["ui_map"] not in CONTINENTS, min(min(depth), 0.12), -w * h)
            if best_score is None or score > best_score:
                best, best_score = r["ui_map"], score
        return best if best is not None else -m

    return find


# --- build -------------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cmangos", required=True)
    ap.add_argument("--forevercore", required=True)
    ap.add_argument("--eglink", required=True)
    ap.add_argument("--polestar", required=True)
    ap.add_argument("--pfquest", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    cm = read_cmangos(a.cmangos)
    fc_family, fc_tameable, fc_tame = read_forevercore(a.forevercore)
    eg, eg_tames, eg_training = read_eglink(a.eglink)
    npcs = {n["id"]: n for n in read_jsonl(os.path.join(a.polestar, "npc.jsonl"))}
    find_zone = zone_finder(list(read_jsonl(os.path.join(a.polestar, "ui_map.jsonl"))))

    pf_zones = read_pfquest(a.pfquest)
    spawns = defaultdict(Counter)
    for s in read_jsonl(os.path.join(a.polestar, "spawn.jsonl")):
        if s["kind"] == "npc":
            spawns[s["id"]][find_zone(s["map"], s["x"], s["y"])] += 1

    # Ability spell IDs: everything a tame list or Beast Training names.
    ability_ids = set(eg_training)
    for ids in fc_tame.values():
        ability_ids |= ids

    beasts = {}
    stats = Counter()
    for entry in sorted(set(cm) | set(eg) | set(fc_family) | set(fc_tameable)):
        c, e = cm.get(entry), eg.get(entry)
        # Family and tameable flag: live (EG Link) first, then ForeverCore's
        # per-entry fixes from live caches, then cMaNGOS.
        if e is not None and e.get("type") == 1 and "flags" in e:
            fam = e.get("family", 0)
            tame = bool(e["flags"][0] & 1)
            src = "eglink"
        else:
            fam = fc_family.get(entry, c["family"] if c else 0)
            if entry in fc_tameable:
                tame = fc_tameable[entry]
            else:
                tame = bool(c and c["type"] == 1 and c["typeFlags"] & 1)
            src = "forevercore" if entry in fc_family or entry in fc_tameable else "cmangos"
        if not tame or not fam:
            continue
        if entry not in spawns:
            stats["no spawn"] += 1
            continue
        n = npcs.get(entry, {})
        name = n.get("name") or (e or {}).get("name") or (c or {}).get("name")
        if not name or name.startswith("Generic "):
            continue
        lmin = n.get("level_min") or (c or {}).get("minLevel") or 0
        lmax = n.get("level_max") or (c or {}).get("maxLevel") or lmin
        # A few Forever records span 16-60 or so (level scaling for quest or
        # summoned beasts); the vanilla range is the one players meet.
        if c and lmax - lmin > 10:
            lmin, lmax = c["minLevel"], c["maxLevel"]
        rank = n.get("rank", (c or {}).get("rank", 0))
        cls = (e or {}).get("classification")
        rare = cls in (2, 4) or rank in (2, 4)
        elite = cls in (1, 2, 3) or rank in (1, 2, 3)

        speed = None
        if eg_tames.get(entry, {}).get("speed"):
            speed = int(round(float(eg_tames[entry]["speed"].most_common(1)[0][0]) * 100))
        elif c and c["attackTime"]:
            speed = int(round(c["attackTime"] / 10))

        spells = set(fc_tame.get(entry, ()))
        for sid in eg_tames.get(entry, {}).get("spells", ()):
            if sid in ability_ids:
                spells.add(sid)

        # Zones: pfQuest's AreaTable IDs where it knows the beast (the game
        # names them with C_Map.GetAreaInfo), else the Polestar map frame
        # holding most spawn points ("m<uiMapID>"), else the instance ("i<map>").
        if pf_zones.get(entry):
            zones = [z for z, _ in pf_zones[entry].most_common()]
        else:
            zones = [("m%d" % z) if z > 0 else ("i%d" % -z) for z, _ in spawns[entry].most_common()]
        beasts[entry] = {
            "name": name, "family": fam, "min": lmin, "max": lmax,
            "rare": rare, "elite": elite, "speed": speed,
            "zones": zones, "spells": sorted(spells),
        }
        stats[src] += 1

    families = Counter(b["family"] for b in beasts.values())
    taught = set()
    for b in beasts.values():
        taught.update(b["spells"])

    def lua_str(s):
        return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'

    lines = [
        "-- Generated by tools/build_data.py. Do not edit by hand.",
        "-- Sources: cMaNGOS classic-db (GPL-3.0), ForeverCore world updates (GPL-2.0),",
        "-- Polestar forever-db (GPL-3.0), pfQuest (MIT, (c) Eric Mauser), and EG Link",
        "-- output for WoW Forever: data from Efficient Games (https://efficient.games),",
        "-- licensed under CC BY 4.0.",
        "-- This file is licensed under GPL-3.0 (Data/LICENSE); the rest of the addon is MIT.",
        "local _, ns = ...",
        "",
        "-- [npcID] = { name, family, minLevel, maxLevel, flags, attackSpeed (1/100 s),",
        "--             { zones }, { ability spellIDs } }",
        "-- zones: AreaTable ID (number), \"m<uiMapID>\" or \"i<instance map ID>\", most spawns first",
        "-- flags: 1 rare, 2 elite",
        "ns.BEASTS = {",
    ]
    for entry, b in sorted(beasts.items()):
        flags = (1 if b["rare"] else 0) | (2 if b["elite"] else 0)
        lines.append("[%d]={%s,%d,%d,%d,%d,%s,{%s},{%s}}," % (
            entry, lua_str(b["name"]), b["family"], b["min"], b["max"], flags,
            str(b["speed"]) if b["speed"] else "nil",
            ",".join(str(z) if isinstance(z, int) else lua_str(z) for z in b["zones"]),
            ",".join(str(s) for s in b["spells"])))
    lines.append("}")
    lines.append("")
    lines.append("-- Beast Training: [spellID] = pet level needed, as live Beast Training windows showed it.")
    lines.append("ns.TRAINING_LEVEL = {")
    for sid, t in sorted(eg_training.items()):
        if t["level"] and sid in taught:
            lines.append("[%d]=%d," % (sid, t["level"]))
    lines.append("}")
    lines.append("")

    with open(a.out, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines))

    print("beasts:", len(beasts), dict(stats))
    print("families:", dict(sorted(families.items())))
    print("abilities taught:", len(taught), "beasts teaching none:",
          sum(1 for b in beasts.values() if not b["spells"]))


if __name__ == "__main__":
    sys.exit(main())
