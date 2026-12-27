import os, sys, math
exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'render.py')).read().split("which = sys.argv")[0])
from mathutils import Vector

def box(x, z, w, h, m, y=0.0, d=0.3, r=0.1, rot=0.0):
    bpy.ops.mesh.primitive_cube_add(size=1, location=(x, y, z))
    o = bpy.context.object; o.scale = (w, d, h); o.rotation_euler = (0, rot, 0)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    b = o.modifiers.new('v', 'BEVEL'); b.width = min(r, min(w, h, d) * .49); b.segments = 6
    return add(o, m)

def cyl(x, z, r, d, m, y=0.0, axis='y', bev=0.05):
    bpy.ops.mesh.primitive_cylinder_add(vertices=64, radius=r, depth=d, location=(x, y, z))
    o = bpy.context.object
    if axis == 'y': o.rotation_euler = (math.pi / 2, 0, 0)
    if axis == 'x': o.rotation_euler = (0, math.pi / 2, 0)
    if bev:
        b = o.modifiers.new('v', 'BEVEL'); b.width = bev; b.segments = 4; b.limit_method = 'ANGLE'
    return add(o, m)

def tube(pts, r, m, y=-0.1):
    cu = bpy.data.curves.new('t', 'CURVE'); cu.dimensions = '3D'; cu.bevel_depth = r; cu.bevel_resolution = 6; cu.use_fill_caps = True
    sp = cu.splines.new('POLY'); sp.points.add(len(pts) - 1)
    for i, (x, z) in enumerate(pts): sp.points[i].co = (x, y, z, 1)
    o = bpy.data.objects.new('t', cu); bpy.context.scene.collection.objects.link(o); o.data.materials.append(m)
    for x, z in (pts[0], pts[-1]): sphere((x, y, z), r, m)
    return o

def arc(cx, cz, r, a0, a1, n=24):
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)), cz + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]

def prism(pts, m, y=0.0, d=0.34, r=0.06):
    n = len(pts)
    v = [(x, y - d / 2, z) for x, z in pts] + [(x, y + d / 2, z) for x, z in pts]
    f = [list(range(n)), list(range(2 * n - 1, n - 1, -1))] + [[i, i + n, (i + 1) % n + n, (i + 1) % n] for i in range(n)]
    me = bpy.data.meshes.new('p'); me.from_pydata(v, [], f); me.update()
    o = bpy.data.objects.new('p', me); bpy.context.scene.collection.objects.link(o); add(o, m, False)
    b = o.modifiers.new('v', 'BEVEL'); b.width = r; b.segments = 4
    return o

WH = lambda: mat('wh', 'EEF2FA', 0.4)
GR = lambda: mat('gr', '8B95AD', 0.4)
DK = lambda: mat('dk', '3A4157', 0.45)
BL = lambda: mat('bl', '3B9DFF', 0.3, 0.06)
RD = lambda: mat('rd', 'FF4D4D', 0.3, 0.08)
GN = lambda: mat('gn', '35D07F', 0.3, 0.06)
YE = lambda: mat('ye', 'FFC531', 0.35, 0.12)
OR = lambda: mat('or', 'FF8A3D', 0.35, 0.08)
PU = lambda: mat('pu', '9B7BFF', 0.3, 0.06)

def speaker_body():
    box(-.72, 0, .46, .66, WH(), r=.14)
    prism([(-.6, .34), (.02, .82), (.02, -.82), (-.6, -.34)], WH(), d=.42, r=.1)
def b_speaker():
    speaker_body()
    for r in (.46, .86): tube(arc(.08, 0, r, -48, 48), .09, BL())
def b_mute():
    speaker_body()
    m = RD()
    tube([(.34, .34), (.98, -.3)], .11, m); tube([(.34, -.3), (.98, .34)], .11, m)
def b_mic():
    m = PU()
    cyl(0, .5, .38, .5, m, axis='z', bev=0); sphere((0, 0, .75), .38, m); sphere((0, 0, .25), .38, m)
    w = WH()
    tube(arc(0, .3, .62, 180, 360), .085, w)
    tube([(0, -.32), (0, -.82)], .085, w); tube([(-.34, -.86), (.34, -.86)], .1, w)
def battery(level, m):
    w = GR()
    box(-.08, .42, 1.9, .14, w, r=.07, d=.5); box(-.08, -.42, 1.9, .14, w, r=.07, d=.5)
    box(-.96, 0, .14, .96, w, r=.07, d=.5); box(.8, 0, .14, .96, w, r=.07, d=.5)
    box(1.0, 0, .2, .4, w, r=.08, d=.4)
    box(-.08, 0, 1.66, .72, DK(), y=.14, d=.14)
    wd = 1.56 * level
    box(-.86 + wd / 2, 0, wd, .64, m, y=-.06, d=.3, r=.12)
def b_battery(): battery(.82, GN())
def b_batterylow(): battery(.2, RD())
def b_plug():
    battery(1.0, GN()); bolt(-.05, .02, 1.55, YE(), y=-.5)
def b_bell():
    m = YE()
    prism([(-.86, -.5), (-.62, -.24), (-.56, .3), (-.34, .66), (0, .78), (.34, .66), (.56, .3), (.62, -.24), (.86, -.5)], m, d=.6, r=.2)
    box(0, -.54, 1.82, .18, m, r=.09, d=.66)
    sphere((0, 0, .9), .15, m); sphere((0, 0, -.76), .2, OR())
def b_alarm():
    cyl(0, -.08, .82, .42, RD(), bev=.14)
    cyl(0, -.08, .64, .1, WH(), y=-.22)
    d = DK()
    tube([(0, -.08), (0, .32)], .06, d, y=-.33); tube([(0, -.08), (.28, -.22)], .06, d, y=-.33)
    g = WH()
    for s in (-1, 1):
        sphere((s * .66, 0, .74), .3, YE(), (1, .8, 1))
        tube([(s * .48, -.72), (s * .72, -1.02)], .1, g, y=0)
def b_camera():
    box(0, -.1, 2.0, 1.3, DK(), r=.3, d=.6)
    box(-.34, .66, .7, .28, DK(), r=.1, d=.5)
    cyl(.02, -.12, .56, .3, GR(), y=-.36); cyl(.02, -.12, .4, .2, BL(), y=-.5, bev=.08)
    sphere((-.14, -.6, .04), .09, WH())
    box(.66, .32, .3, .18, YE(), y=-.32, d=.1)
def b_record():
    cyl(0, 0, 1.0, .34, WH(), bev=.12); sphere((0, -.16, 0), .6, RD(), (1, .6, 1))
def arrow_down(m):
    prism([(-.26, .86), (.26, .86), (.26, .12), (.66, .12), (0, -.54), (-.66, .12), (-.26, .12)], m, d=.4, r=.1)
def b_download():
    arrow_down(BL()); box(0, -.86, 1.7, .24, WH(), r=.11)
def star(cx, cz, r, m, y=0.0):
    pts = []
    for i in range(8):
        a = math.pi / 2 + i * math.pi / 4; rr = r if i % 2 == 0 else r * .34
        pts.append((cx + rr * math.cos(a), cz + rr * math.sin(a)))
    prism(pts, m, y=y, d=r * .3, r=r * .07)
def b_update():
    star(-.14, -.1, 1.02, YE()); star(.72, .66, .42, PU()); star(.72, -.74, .3, BL())
def b_tomato():
    sphere((0, 0, -.1), .9, mat('tm', 'F0453A', 0.25), (1.06, 1, .9))
    g = GN()
    for i in range(5):
        a = math.radians(90 + i * 72)
        tube([(0, .68), (.46 * math.cos(a), .66 + .2 * math.sin(a))], .085, g, y=-.42)
    tube([(0, .68), (.1, 1.04)], .08, g, y=-.2)
def b_note():
    box(0, 0, 1.5, 1.9, WH(), r=.2, d=.24)
    m = BL()
    for i, l in enumerate((1.0, 1.0, .62)):
        tube([(-.48, .42 - i * .42), (-.48 + l * .96, .42 - i * .42)], .08, m, y=-.16)
def b_music():
    m = PU()
    for x, z in ((-.52, -.6), (.6, -.36)): sphere((x, 0, z), .32, m, (1.2, .8, .9))
    tube([(-.2, -.58), (-.2, .6)], .085, m, y=0); tube([(.92, -.34), (.92, .84)], .085, m, y=0)
    prism([(-.28, .66), (1.0, .92), (1.0, .62), (-.28, .36)], m, d=.22, r=.05)
def b_phone():
    box(0, 0, 1.16, 2.1, DK(), r=.24, d=.24)
    box(0, 0, .96, 1.84, BL(), y=-.1, d=.1, r=.12)
    tube([(0, .42), (0, -.34)], .085, WH(), y=-.22)
    tube([(-.28, -.06), (0, -.36), (.28, -.06)], .085, WH(), y=-.22)
def b_gauge():
    cyl(0, 0, 1.0, .3, DK(), bev=.12)
    for a0, a1, m in ((140, 220, GN()), (70, 140, YE()), (-40, 70, RD())):
        tube(arc(0, 0, .7, a0 + 3 if a0 > -40 else a0, a1 - 3), .1, m, y=-.2)
    tube([(0, -.04), (.34, .36)], .085, WH(), y=-.27); sphere((0, -.27, -.04), .17, WH())
def b_palette():
    cyl(0, 0, .98, .3, mat('pl', 'D9B98C', 0.5), bev=.12)
    for x, z, m in ((-.5, .32, RD()), (-.04, .6, YE()), (.48, .38, GN()), (.6, -.12, BL()), (-.56, -.24, PU())):
        sphere((x, -.17, z), .19, m, (1, .5, 1))
    sphere((.08, -.12, -.46), .22, DK(), (1, .4, 1))

def b_clipboard():
    box(0, -.08, 1.56, 1.9, mat('wood', 'D99A5B', 0.55), r=.2, d=.22)
    box(0, -.18, 1.26, 1.52, WH(), y=-.13, d=.08, r=.08)
    box(0, .84, .8, .3, GR(), y=-.18, d=.2, r=.1); sphere((0, -.18, 1.04), .16, GR())
    m = BL()
    for i, l in enumerate((.86, .86, .52)):
        tube([(-.42, .2 - i * .36), (-.42 + l, .2 - i * .36)], .07, m, y=-.2)
def b_box():
    c = mat('card', 'E0A458', 0.55); c2 = mat('card2', 'C4873F', 0.55)
    box(0, -.34, 1.7, 1.06, c, r=.1, d=.7)
    box(0, .22, 1.56, .12, mat('in', '6B4A26', 0.8), y=.06, d=.6, r=.04)
    box(-.62, .46, .82, .16, c2, y=-.1, d=.5, r=.06, rot=.5); box(.62, .46, .82, .16, c2, y=-.1, d=.5, r=.06, rot=-.5)
    box(0, -.2, .3, .6, WH(), y=-.34, d=.08, r=.03)
    box(0, .84, .52, .66, BL(), y=.05, d=.16, r=.09, rot=.14)
def b_stopwatch():
    cyl(0, -.14, .88, .4, GR(), bev=.14); cyl(0, -.14, .7, .1, WH(), y=-.21)
    box(0, .84, .3, .24, GR(), r=.08, d=.3); box(0, 1.0, .5, .16, RD(), r=.07, d=.32)
    box(.7, .58, .2, .26, GR(), r=.06, d=.26, rot=.8)
    tube([(0, -.14), (.3, .28)], .065, RD(), y=-.33); sphere((0, -.33, -.14), .11, DK())
    d = DK()
    for i in range(4):
        a = i * math.pi / 2
        tube([(.5 * math.cos(a), -.14 + .5 * math.sin(a)), (.6 * math.cos(a), -.14 + .6 * math.sin(a))], .035, d, y=-.29)
def b_globe():
    sphere((0, 0, 0), .96, mat('sea', '2F8FF0', 0.3, 0.05))
    g = mat('land', '3FCB7C', 0.5)
    from mathutils import noise
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=7, radius=.975)
    o = bpy.context.object
    import bmesh
    bm = bmesh.new(); bm.from_mesh(o.data)
    drop_ = [v for v in bm.verts if noise.fractal(v.co.normalized() * 1.7 + Vector((3.1, 1.2, .4)), 1, 2, 4) < .12]
    bmesh.ops.delete(bm, geom=drop_, context='VERTS'); bm.to_mesh(o.data); bm.free()
    add(o, g)

def b_qr():
    box(0, 0, 1.96, 1.96, WH(), r=.26, d=.24)
    k = DK()
    for x, z in ((-.5, .5), (.5, .5), (-.5, -.5)):
        box(x, z, .64, .64, k, y=-.14, d=.1, r=.08); box(x, z, .36, .36, WH(), y=-.19, d=.08, r=.04); box(x, z, .18, .18, k, y=-.24, d=.08, r=.03)
    for x, z in ((.3, -.3), (.7, -.3), (.5, -.52), (.3, -.74), (.74, -.74)): box(x, z, .2, .2, BL(), y=-.14, d=.1, r=.04)
def b_coffee():
    c = WH()
    prism([(-.76, .28), (.5, .28), (.38, -.66), (.1, -.84), (-.36, -.84), (-.64, -.66)], c, d=.8, r=.14)
    tube(arc(.6, -.16, .3, -90, 90), .1, c, y=0)
    box(-.13, .3, 1.16, .08, mat('cf', '7A4A28', .3), y=-.2, d=.5, r=.03)
    box(-.1, -.98, 1.66, .14, OR(), r=.06, d=.8)
    for x in (-.44, .14): tube([(x, .48), (x + .14, .64), (x - .02, .82), (x + .12, 1.0)], .055, GR(), y=0)
def b_theme():
    a = mat('t1', 'F4F6FF', .35); k = mat('t2', '2A2F45', .35)
    def half(sgn, m): prism([(0, 1.0)] + [(sgn * math.sin(math.pi * i / 24), math.cos(math.pi * i / 24)) for i in range(1, 24)] + [(0, -1.0)], m, d=.34, r=.05)
    half(-1, a); half(1, k)
    sphere((-.42, -.2, 0), .26, YE(), (1, .5, 1))
    for x, z, r in ((.36, .34, .09), (.58, -.04, .06), (.3, -.4, .07)): sphere((x, -.2, z), r, a)
def b_monitor():
    box(0, .2, 2.04, 1.34, DK(), r=.18, d=.26)
    box(0, .2, 1.8, 1.1, BL(), y=-.12, d=.1, r=.08)
    box(0, -.66, .28, .42, GR(), r=.05, d=.2); box(0, -.9, .96, .16, GR(), r=.07, d=.4)
    tube([(-.62, .5), (-.14, .5)], .07, WH(), y=-.22)
def b_lock():
    g = GR()
    tube([(-.46, -.1), (-.46, .38)] + arc(0, .38, .46, 180, 0, 20) + [(.46, -.1)], .14, g, y=0)
    box(0, -.4, 1.46, 1.12, YE(), r=.24, d=.5)
    sphere((0, -.28, -.3), .17, DK(), (1, .5, 1)); box(0, -.52, .13, .3, DK(), y=-.27, d=.08, r=.04)
def b_wifi():
    m = BL()
    for r in (.5, .95, 1.4): tube(arc(0, -.66, r, 45, 135, 20), .12, m, y=0)
    sphere((0, 0, -.66), .2, m)
def b_bt():
    cyl(0, 0, 1.0, .34, BL(), bev=.14)
    tube([(-.4, .34), (.36, -.34), (0, -.68), (0, .68), (.36, .34), (-.4, -.34)], .085, WH(), y=-.26)
def b_restart():
    m = OR()
    tube(arc(0, 0, .72, 130, 420, 40), .17, m, y=0)
    a = math.radians(60); px, pz = .72 * math.cos(a), .72 * math.sin(a)
    tx, tz = -math.sin(a), math.cos(a)
    nx, nz = math.cos(a), math.sin(a)
    prism([(px + nx * .38, pz + nz * .38), (px - nx * .38, pz - nz * .38), (px + tx * .52, pz + tz * .52)], m, d=.34, r=.08)
def b_power():
    m = RD()
    tube(arc(0, -.06, .76, 122, 418, 40), .17, m, y=0)
    tube([(0, .96), (0, .1)], .17, m, y=0)
def b_shield():
    prism([(0, 1.02), (.86, .7), (.8, -.1), (.5, -.68), (0, -1.02), (-.5, -.68), (-.8, -.1), (-.86, .7)], GN(), d=.4, r=.16)
    tube([(-.4, -.02), (-.1, -.34), (.44, .28)], .13, WH(), y=-.3)
def b_calc():
    box(0, 0, 1.5, 2.0, DK(), r=.24, d=.34)
    box(0, .56, 1.16, .46, mat('lcd', 'BFF4E0', .3, .25), y=-.18, d=.08, r=.07)
    for i in range(3):
        for j in range(3):
            box(-.4 + j * .4, .02 - i * .36, .29, .25, OR() if j == 2 else WH(), y=-.2, d=.14, r=.07)
def b_folder():
    back = mat('fb', 'E8A52E', .45); front = mat('ff', 'FFC94D', .4)
    box(-.44, .6, .86, .42, back, y=.1, d=.24, r=.14); box(0, -.04, 1.94, 1.36, back, y=.14, d=.24, r=.18)
    box(0, .16, 1.62, 1.04, WH(), y=-.04, d=.08, r=.06)
    box(0, -.26, 1.98, 1.14, front, y=-.18, d=.24, r=.18)
def b_gear():
    m = mat('gm', '9AA6C4', .3)
    cyl(0, 0, .74, .42, m, bev=.09)
    for i in range(8):
        a = i * math.pi / 4
        box(.82 * math.cos(a), .82 * math.sin(a), .34, .34, m, r=.09, d=.4, rot=-a)
    cyl(0, 0, .34, .1, DK(), y=-.22); sphere((0, -.26, 0), .14, BL(), (1, .6, 1))

def b_keyboard():
    box(0, 0, 2.1, 1.36, DK(), r=.22, d=.3)
    for i in range(3):
        for j in range(5):
            if i == 2 and 0 < j < 4: continue
            box(-.72 + j * .36, .36 - i * .36, .27, .27, BL() if (i, j) == (0, 0) else WH(), y=-.18, d=.14, r=.07)
    box(0, -.36, 1.0, .27, WH(), y=-.18, d=.14, r=.07)

names = sys.argv[1:] or ['speaker', 'mute', 'mic', 'battery', 'batterylow', 'plug', 'bell', 'alarm', 'camera', 'record', 'download', 'update', 'tomato', 'note', 'music', 'phone', 'gauge', 'palette']
for n in names:
    icon(n, globals()['b_' + n], 192)
    print('DONE', n, flush=True)
