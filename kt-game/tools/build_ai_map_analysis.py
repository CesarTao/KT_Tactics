"""Build the 2025 and 2026 Tomb World tactical graphs, in board inches."""
import argparse
import json
import math
from pathlib import Path

DATA = Path(__file__).resolve().parents[1] / "data"
# Label, centre, radius, related objective. These are overlapping areas of
# interest. Neither faction nor deployment side determines who must take them.
AREAS = {
    1: [("西北集结",6,4,4,1),("北区双点连接",14,5,5,2),("东北侧翼",21,6,4,2),
        ("西侧门后",8,13,4,3),("南区横廊",14,18,5,3),("东侧门后",20,14,4,3)],
    2: [("西北入口",6,5,4,3),("北端破拆区",13,4,4,3),("西中转场",9,11,4,2),
        ("中央纵廊",14,12,5,2),("东中转场",19,14,4,2),("南端双门",15,20,4,1),("东南入口",22,18,4,1)],
    3: [("西北传送侧",8,5,4,1),("北翼横廊",17,6,5,1),("西中入口",7,12,4,2),
        ("中场交叉",14,12,5,2),("东中入口",21,12,4,2),("南翼横廊",10,18,5,3),("东南传送侧",19,19,4,3)],
    4: [("西北门区",5,6,4,1),("北侧集结",14,7,4,2),("西侧破口",9,12,4,2),
        ("东侧破口",18,12,4,2),("南侧集结",14,17,4,2),("东南门区",22,17,4,3)],
    5: [("西北绕行",6,6,4,1),("北侧双门",13,7,4,2),("西部横门",6,12,4,1),
        ("中部掩体",15,12,4,2),("东侧破口",20,13,4,3),("南侧双门",13,18,4,2),("东南绕行",23,17,4,3)],
    6: [("西北入口",3,6,4,2),("西侧长廊",4,12,5,2),("西南入口",6,17,4,2),
        ("北侧破口",17,6,4,1),("东北侧翼",24,7,4,1),("中线破口",14,12,4,3),
        ("南侧双门",13,17,4,3),("东侧转场",22,16,4,3)],
}


# 2026 boards 01–03 deploy west/east, 04–06 north/south.
# The centre-line objective on 02 is the southern beacon (obj_3).
AREAS_26 = {
    1: [("西北舱门内侧",6,3,4,1),("北区双破口",12,6,4,1),("东北传送入口",18,5,4,2),
        ("西侧中门",9,11,4,2),("中点双门",14,12,4,2),("东侧横廊",20,13,5,2),
        ("西南传送与破口",10,20,4,3),("南区双门",18,18,4,3)],
    2: [("西北集结",6,4,4,1),("北点南门",10,7,4,1),("东北传送侧",18,5,4,1),
        ("西中双门",6,12,4,3),("西中传送侧",10,13,4,2),("东点破拆区",21,12,5,2),
        ("西南门后",7,18,4,3),("南端中线",14,21,5,3),("东南侧门",22,21,4,3)],
    3: [("北翼横廊",11,2,5,1),("东北侧门区",20,6,5,1),("西侧传送入口",6,9,4,2),
        ("中场纵廊",14,12,5,2),("东侧中门",21,10,4,2),("西南破口",6,15,4,3),
        ("南点双门",9,20,4,3),("南端传送侧",18,21,5,3)],
    4: [("西北入口",6,6,4,1),("北点西侧",6,10,4,1),("北侧传送与破口",15,7,4,1),
        ("西侧横墙门",3,12,4,3),("中线破拆区",14,12,4,3),("东北绕行",24,7,4,2),
        ("东点西门",19,13,4,2),("东南入口",22,18,4,2),("南点传送侧",13,17,4,3),
        ("西南入口",6,18,4,3)],
    5: [("西北传送侧",6,6,4,1),("西点绕行",6,11,4,1),("北端入口",14,6,4,1),
        ("东北横门",19,7,4,2),("东点传送侧",21,13,4,2),("东侧破口",25,14,4,2),
        ("中场支援门",16,13,4,3),("南端入口",13,18,4,3),("西南绕行",6,17,5,3)],
    6: [("西侧传送区",3,9,4,3),("西点中线破口",9,12,4,3),("西南入口",8,18,4,3),
        ("北区纵门",14,7,4,1),("中部双门",14,14,4,1),("南侧传送区",18,16,4,1),
        ("东北入口",24,7,4,2),("东点长廊",24,12,5,2),("东南支援门",21,18,4,2)],
}


def clear(a, b, obstacles, margin):
    for x,y,w,h in obstacles:
        lo, hi = 0, 1
        for start,end,left,right in ((a[0],b[0],x-margin,x+w+margin),
                                     (a[1],b[1],y-margin,y+h+margin)):
            if start == end:
                if not left <= start <= right:
                    break
            else:
                u,v = (left-start)/(end-start), (right-start)/(end-start)
                lo,hi = max(lo,min(u,v)), min(hi,max(u,v))
                if lo > hi:
                    break
        else:
            return False
    return True


def build(number, season=2025):
    key = f"tomb_world_26_{number:02d}" if season == 2026 else f"tomb_world_{number:02d}_tts"
    areas = AREAS_26 if season == 2026 else AREAS
    board = json.loads((DATA / "maps" / (key+".json")).read_text(encoding="utf8"))
    blocks = [t["rect"] for t in board["terrains"]]
    walls = [t["rect"] for t in board["terrains"] if t["kind"] == "heavy_wall"]
    nodes, links, regions = [], [], []

    def add(p, kind, goal="", limit=2.4):
        x,y = p
        options = ((i,j) for i in range(-10,11) for j in range(-10,11) if math.hypot(i,j)*.25 <= limit)
        for i,j in sorted(options, key=lambda v: math.hypot(*v)):
            q = [round(x+i*.25,4),round(y+j*.25,4)]
            if not (.88 <= q[0] <= board["width"]-.88 and .88 <= q[1] <= board["height"]-.88):
                continue
            if clear(q,q,blocks,.77) and all(math.dist(q,n["pos"])>.55 for n in nodes):
                nodes.append(dict(pos=q,kind=kind,goal=goal))
                return len(nodes)-1
        return None

    pads = [add(p["pos"],"pad",limit=1) for p in board["teleport_pads"]]
    links.append([*pads,"teleport"])
    for t in board["terrains"]:
        if "passage" not in t:
            continue
        x,y,w,h = t["rect"]
        axis = t["passage"]["axis"]
        ends = []
        for sign in (-1,1):
            p = [x+w/2,y+h/2]
            p[axis] += sign*1.23
            ends.append(add(p,"gate",limit=.5))
        assert None not in ends, (key,t["id"],ends)
        links.append([*ends,t["id"]])
    for obj in board["objectives"]:
        x,y = obj["pos"]
        regions.append([obj["name"],x,y,2.5,obj["id"]])
        for dx,dy in ((0,1),(0,-1),(1,0),(-1,0)):
            add((x+dx*1.65,y+dy*1.65),"contest",obj["id"],1)
    for name,x,y,r,g in areas[number]:
        goal = f"obj_{g}"
        regions.append([name,x,y,r,goal])
        add((x,y),"stage",goal)
        # Mark actual open lanes to the associated objective or a nearby door.
        targets = [board["objectives"][g-1]["pos"]]+[n["pos"] for n in nodes if n["kind"]=="gate" and math.dist(n["pos"],(x,y))<r+2]
        for dx,dy in ((-2,0),(2,0),(0,-2),(0,2)):
            idx = add((x+dx,y+dy),"stage",goal,1.25)
            if idx is None:
                continue
            p = nodes[idx]["pos"]
            watch = next((q for q in targets if 3 < math.dist(p,q) < 10 and clear(p,q,walls,0)),None)
            if watch:
                nodes[idx].update(kind="watch",watch=watch)
    if season == 2026 and number == 1:
        # The southern rubble hides the last grid sample from the beacon.
        add((17.8,22.75),"link")
    for x in range(2,28,3):
        for y in range(2,24,3):
            if min(math.dist(n["pos"],(x,y)) for n in nodes)>2.2:
                add((x,y),"link",limit=1.25)
    for i,n in enumerate(nodes):
        for j,m in enumerate(nodes[:i]):
            a,b = n["pos"],m["pos"]
            if math.dist(a,b)<8 and clear(a,b,blocks,.39):
                links.append([i,j,""])
    assert None not in pads and any("watch" in n for n in nodes)
    reachable = {0}
    while True:
        previous = len(reachable)
        for a,b,_ in links:
            if a in reachable or b in reachable:
                reachable.update((a,b))
        if len(reachable) == previous:
            break
    assert len(reachable) == len(nodes), (key, "disconnected", set(range(len(nodes)))-reachable)
    out = DATA/"ai"/"maps"
    out.mkdir(parents=True,exist_ok=True)
    data = dict(id=key,regions=regions,nodes=nodes,edges=links)
    (out/(key+".json")).write_text(json.dumps(data,ensure_ascii=False,separators=(",",":")).replace("},{","},\n{")+"\n",encoding="utf8")
    print(key,len(nodes),len(links),sum("watch" in n for n in nodes))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--season", type=int, choices=(2025,2026))
    season = parser.parse_args().season
    for year in ([season] if season else [2025,2026]):
        for number in range(1,7):
            build(number, year)
