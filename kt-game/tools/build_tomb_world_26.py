"""Build 2026 Tomb World from v12.1 p.61 and the measured TTS assemblies of map 01."""
from copy import deepcopy
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "data/maps"
BASE = json.loads((ROOT / "tomb_world_01_tts.json").read_text(encoding="utf8"))
SCENE = json.loads((ROOT / "tomb_world_01_scene.json").read_text(encoding="utf8"))
PARTS = {obj["id"]: obj for obj in SCENE["objects"]}

# Grid nodes 0..7 west to east, 0..6 north to south. Each run begins at xy.
# h hatch, b breach, s solid, g reinforced. Fractional positions estimated from photo.
# Horizontal runs, vertical runs, C1..C5 (third value rotates), pads, objectives.
# A1 breach, A2 reinforced, A3/A4 hatch. B1/B4 solid, B2 breach, B3 hatch.
LAYOUTS = [
    ("12 sbbgg 14 ggshs", "10 hs 14 s 32 hsbs 40 hssh 54 hs",
     [(3.86,5.25,1),(3,.7,0),(2,1.25,0),(2,5,0),(5,1,0)],
     [(4.4,1.55),(2.6,5.6)], [(2.5,.5),(3.5,3),(4.5,5)]),
    ("12 shggb 14 hsggb 2.5,5 ss", "10 hs 14 sb 22 hs 50 hs 62 sbsh",
     [(3.4,1,1),(3.8,3,0),(1.75,5,0),(3.5,5.74,0),(5.2,5,0)],
     [(4.6,1.55),(2.4,3.6)], [(2.5,1),(4.5,3),(3.5,5.35)]),
    ("11 shss 13 gg 43 gg", "11 bsbsh 33 shs 41 hs 60 bshbsh",
     [(4.35,4,0),(2.25,2.55,0),(5.35,4.55,0),(2,4.55,0),(5,2,0)],
     [(1.4,2.55),(4.5,5.6)], [(5.37,1),(3.5,3),(1.8,5)]),
    ("01 shsbssh 42 s 03 hggb 44 b 05 shggshs", "41 sbhs",
     [(6.04,3,0),(2.5,2.1,1),(1.25,4,0),(2.85,4,0),(6.8,1.8,0)],
     [(4.4,1.4),(3.6,4.55)], [(2.5,2.55),(5.5,3),(2.5,3.55)]),
    ("11 ggh 42 hs 03 b 43 s 44 bs 15 ggh", "11 hshs 22 s 33 s 41 sbhs 62 sb",
     [(3,2,1),(6.55,4.75,1),(6.45,1.3,0),(2,4,0),(5.25,1.2,0)],
     [(1.65,1.45),(5.6,3.6)], [(1.65,2.25),(5.37,3),(3.4,3.75)]),
    ("01 bs 31 hssh 23 b 34 hs 05 ssh 55 sb", "21 gg 31 sshs 51 bggh",
     [(.97,3.5,0),(4.35,2,1),(6.05,3,0),(1.25,1.8,0),(4,3,0)],
     [(.4,2.5),(4.55,3.6)], [(3.5,2.55),(6.5,3),(1.5,3.5)]),
]


def point(x, y):
    return [round(.47 + 3.82*x, 5), round(.50 + 3.81*y, 5)]


def build(number, layout):
    horizontal, vertical, debris, pads, objectives = layout
    key = f"tomb_world_26_{number:02}"
    data = deepcopy(BASE)
    data.update(id=key, name=f"墓穴世界 2026 · {number:02}", short_label=f"墓穴世界 {number}",
                source="2026 v12.1 p.61 / TTS 3573927734", terrains=[],
                tts_scene=f"res://data/maps/{key}_scene.json")
    if number >= 4:
        data.update(drop_zone_a=[0,0,27.68,4.3], drop_zone_b=[0,19.56,27.68,4.3],
                    deploy_hint="降落区：北／南两侧长边，纵深约 4.30″",
                    spawn_a=[[x,2] for x in (2.4,6.98,11.56,16.12,20.7,25.28)],
                    spawn_b=[[x,21.86] for x in (25.28,20.7,16.12,11.56,6.98,2.4)])
    objects = [PARTS["floor"]]

    def place(template, uid, target, rotate=False, anchor=None):
        obj = deepcopy(PARTS[template])
        obj["id"] = uid
        objects.append(obj)
        rows = deepcopy([t for t in BASE["terrains"] if t["tts_visual"] == template])
        if anchor is None:
            x,y,w,h = next(t["rect"] for t in rows if "jamb" not in t["id"])
            anchor = (x+w/2, y+h/2)

        def turn(x,y):
            return (-y,x) if rotate else (x,y)

        def move(x,y):
            dx,dy = turn(x-anchor[0],y-anchor[1])
            return round(target[0]+dx,6), round(target[1]+dy,6)

        for part in obj["parts"] + obj.get("opened", []):
            x,y,z = part["origin"]
            x,z = move(x+13.84,z+11.93)
            part["origin"] = [round(x-13.84,7),y,round(z-11.93,7)]
            for axis in part["axes"]:
                axis[0],axis[2] = turn(axis[0],axis[2])
        for row in rows:
            x,y,w,h = row["rect"]
            a,b = move(x,y)
            c,d = move(x+w,y+h)
            row.update(rect=[min(a,c),min(b,d),round(abs(c-a),6),round(abs(d-b),6)],
                       tts_visual=uid, id=row["id"].replace(template,uid))
            if "passage" in row:
                row["passage"]["wall_ids"] = [uid+"_jamb_a",uid+"_jamb_b"]
                row["passage"]["axis"] ^= int(rotate)
                row["name"] = ("舱门 " if uid.startswith("hatch") else "破拆墙 ") + uid.split("_")[1]
            data["terrains"].append(row)

    nodes = set()
    templates = dict(s="704776",g="4208b3",h="hatch_507c25",b="breach_1f820e")
    for down, runs in enumerate((horizontal,vertical)):
        words = runs.split()
        for start, run in zip(words[::2],words[1::2]):
            x,y = map(float,start.split(",") if "," in start else start)
            for symbol in run:
                dx,dy = 1-down,down
                nodes.update([(x,y),(x+dx,y+dy)])
                prefix = dict(h="hatch",b="breach").get(symbol,"wall")
                place(templates[symbol], f"{prefix}_{len(objects)}", point(x+dx/2,y+dy/2),
                      bool(down) != (symbol=="b"))
                x,y = x+dx,y+dy
    for i,(x,y) in enumerate(sorted(nodes)):
        place("025d43",f"post_{i}",point(x,y))
    for i,(template,(x,y,rotate)) in enumerate(zip(
            ["8dd28c","72cd62","3ab772","79e3ae","771e40"],debris)):
        place(template,f"debris_{i}",point(x,y),rotate)
    for field,positions in [("objectives",objectives),("teleport_pads",pads[::-1])]:
        for row,xy in zip(data[field],positions):
            target = point(*xy)
            place(row["id"],row["id"],target,anchor=row["pos"])
            row["pos"] = target
    for suffix, content in [("",data),("_scene",dict(source=data["source"],objects=objects))]:
        (ROOT / f"{key}{suffix}.json").write_text(json.dumps(content,ensure_ascii=False,
            separators=(",",":")).replace('},{"id":','},\n{"id":')+"\n",encoding="utf8")


if __name__ == "__main__":
    for index, spec in enumerate(LAYOUTS,1):
        build(index,spec)

