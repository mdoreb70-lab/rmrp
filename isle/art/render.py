import bpy, math, random, sys
from mathutils import Vector, noise
import os
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'out') + os.sep

def reset(res, samples=48):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.render.engine = 'CYCLES'
    s.cycles.samples = samples
    s.cycles.use_denoising = True
    s.render.film_transparent = True
    s.render.resolution_x = s.render.resolution_y = res
    s.render.image_settings.file_format = 'PNG'
    s.render.image_settings.color_mode = 'RGBA'
    s.view_settings.view_transform = 'Standard'
    w = bpy.data.worlds.new('w'); s.world = w; w.use_nodes = True
    bg = w.node_tree.nodes['Background']
    bg.inputs['Color'].default_value = (0.55, 0.62, 0.8, 1); bg.inputs['Strength'].default_value = 0.55
    cam = bpy.data.cameras.new('c'); cam.type = 'ORTHO'
    co = bpy.data.objects.new('c', cam); s.collection.objects.link(co)
    co.location = (0, -10, 0); co.rotation_euler = (math.pi / 2, 0, 0); s.camera = co
    return s, cam

def sun_light(energy, color, rx, rz, angle=25):
    l = bpy.data.lights.new('l', 'SUN'); l.energy = energy; l.color = color; l.angle = math.radians(angle)
    o = bpy.data.objects.new('l', l); bpy.context.scene.collection.objects.link(o)
    o.rotation_euler = (math.radians(rx), 0, math.radians(rz))

def lin(h):
    c = [int(h[i:i+2], 16) / 255 for i in (0, 2, 4)]
    return tuple(x / 12.92 if x <= .04045 else ((x + .055) / 1.055) ** 2.4 for x in c) + (1,)

def mat(name, color, rough=0.45, emit=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value = lin(color)
    b.inputs['Roughness'].default_value = rough
    if emit:
        b.inputs['Emission Color'].default_value = lin(color)
        b.inputs['Emission Strength'].default_value = emit
    return m

def add(obj, m=None, smooth=True):
    if m: obj.data.materials.clear(); obj.data.materials.append(m)
    if smooth:
        for p in obj.data.polygons: p.use_smooth = True
    return obj

def sphere(loc, r, m, scale=(1, 1, 1)):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=64, ring_count=32, radius=r, location=loc)
    o = bpy.context.object; o.scale = scale
    return add(o, m)

def cloud(cx, cz, k, m, y=0.0):
    balls = [(-.78, 0, -.12, .46), (-.25, -.05, .2, .66), (.42, 0, .08, .56), (.88, .02, -.16, .40),
             (-.3, 0, -.22, .46), (.3, 0, -.24, .48)]
    parts = []
    for x, dy, z, r in balls:
        parts.append(sphere((cx + x * k, y + dy, cz + z * k), r * k, m))
    for o in parts: o.select_set(True)
    bpy.context.view_layer.objects.active = parts[0]
    bpy.ops.object.join()
    o = bpy.context.object
    mod = o.modifiers.new('r', 'REMESH'); mod.mode = 'VOXEL'; mod.voxel_size = 0.035 * k; mod.use_smooth_shade = True
    sm = o.modifiers.new('s', 'SMOOTH'); sm.factor = 0.6; sm.iterations = 8
    bpy.ops.object.select_all(action='DESELECT')
    return o

def sun(cx, cz, r, rays=True, y=0.3):
    sphere((cx, y, cz), r, mat('sun', 'FFC531', 0.35, 0.22))
    if rays:
        ray = mat('ray', 'FFB11F', 0.4, 0.25)
        for i in range(8):
            a = i * math.pi / 4
            d = Vector((math.cos(a), 0, math.sin(a)))
            p = Vector((cx, y, cz)) + d * (r * 1.5)
            bpy.ops.mesh.primitive_cylinder_add(radius=r * .11, depth=r * .34, location=p)
            o = bpy.context.object; o.rotation_euler = (0, math.pi / 2 - a, 0); add(o, ray)
            for e in (-1, 1): sphere(p + d * (e * r * .17), r * .11, ray)

def crescent(cx, cz, r, y=0.0):
    a = sphere((cx, y, cz), r, mat('cres', 'FFE08A', 0.5, 0.12), (1, 0.55, 1))
    b = sphere((cx + r * .52, y, cz + r * .34), r * .86, None, (1, 2.0, 1))
    md = a.modifiers.new('b', 'BOOLEAN'); md.operation = 'DIFFERENCE'; md.object = b; md.solver = 'EXACT'
    bv = a.modifiers.new('v', 'BEVEL'); bv.width = r * .07; bv.segments = 4; bv.limit_method = 'ANGLE'
    b.hide_render = True

def drop(x, z, k, m, y=-0.1, tilt=14):
    sphere((x, y, z), .13 * k, m)
    bpy.ops.mesh.primitive_cone_add(vertices=48, radius1=.126 * k, radius2=0, depth=.3 * k, location=(x, y, z + .18 * k))
    add(bpy.context.object, m)

def flake(x, z, k, m, y=-0.15):
    for i in range(3):
        bpy.ops.mesh.primitive_cylinder_add(radius=.035 * k, depth=.4 * k, location=(x, y, z))
        o = bpy.context.object; o.rotation_euler = (0, i * math.pi / 3, 0); add(o, m)
    sphere((x, y, z), .065 * k, m)

def bolt(x, z, k, m, y=-0.45):
    pts = [(.12, .52), (-.3, -.08), (-.02, -.08), (-.18, -.62), (.34, .1), (.05, .1), (.28, .52)]
    n = len(pts)
    v = [(x + px * k, y - .09, z + pz * k) for px, pz in pts] + [(x + px * k, y + .09, z + pz * k) for px, pz in pts]
    f = [list(range(n)), list(range(2 * n - 1, n - 1, -1))]
    f += [[i, i + n, (i + 1) % n + n, (i + 1) % n] for i in range(n)]
    me = bpy.data.meshes.new('b'); me.from_pydata(v, [], f); me.update()
    o = bpy.data.objects.new('b', me); bpy.context.scene.collection.objects.link(o); add(o, m, False)
    bv = o.modifiers.new('v', 'BEVEL'); bv.width = .035 * k; bv.segments = 3

def icon(name, build, res=192):
    s, cam = reset(res)
    cam.ortho_scale = 2.9
    sun_light(2.4, (1, .96, .9), 48, -35)
    sun_light(0.9, (.6, .72, 1), 70, 110)
    build()
    s.render.filepath = OUT + name + '.png'
    bpy.ops.render.render(write_still=True)

W = lambda: mat('cw', 'F4F7FF', 0.55)
G = lambda: mat('cg', 'A9B4CC', 0.55)
D = lambda: mat('cd', '6C7692', 0.55)
R = lambda: mat('rain', '3FA9FF', 0.2, 0.08)
S = lambda: mat('snow', 'DCEEFF', 0.3, 0.2)

def b_clear(): sun(0, 0, .72)
def b_night(): crescent(-.05, 0, 1.0)
def b_partday(): sun(.44, .46, .56); cloud(-.12, -.28, .95, W(), -.3)
def b_partnight(): crescent(.5, .56, .72, .3); cloud(-.12, -.28, .95, W(), -.3)
def b_cloud(): cloud(.35, .36, .78, G(), .45); cloud(-.14, -.2, 1.02, W(), -.2)
def b_fog():
    cloud(0, .32, .95, W())
    m = mat('fog', 'C3CDE2', 0.5)
    for z, x, l in ((-.42, -.1, 1.7), (-.72, .12, 1.5), (-1.02, -.08, 1.1)):
        bpy.ops.mesh.primitive_cylinder_add(radius=.085, depth=l, location=(x, -.2, z))
        o = bpy.context.object; o.rotation_euler = (0, math.pi / 2, 0); add(o, m)
        for e in (-1, 1): sphere((x + e * l / 2, -.2, z), .085, m)
def b_rain():
    cloud(0, .3, 1.05, G())
    m = R()
    for x, z in ((-.62, -.72), (0, -.92), (.62, -.72)): drop(x, z, 1.15, m)
def b_snow():
    cloud(0, .3, 1.05, W())
    m = S()
    for x, z, k in ((-.62, -.74, 1.0), (0, -.98, 1.15), (.62, -.74, 1.0)): flake(x, z, k, m)
def b_storm():
    cloud(0, .3, 1.08, D())
    bolt(0, -.52, 1.15, mat('bolt', 'FFD02E', 0.3, 0.45))
    m = R()
    for x, z in ((-.66, -.72), (.66, -.72)): drop(x, z, 1.0, m)

# moon: full disc, frontal light, used by the island for every phase
def moon(res=200):
    s, cam = reset(res, 96)
    cam.ortho_scale = 2.02
    s.world.node_tree.nodes['Background'].inputs['Strength'].default_value = 0.25
    sun_light(2.6, (1, .98, .94), 62, -28, 3)
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=8, radius=1)
    o = bpy.context.object
    me = o.data
    rnd = random.Random(7)
    # named maria, positions roughly as seen from Earth: (x, z, radius, strength)
    maria = [(-.42, .42, .34, 1), (-.05, .55, .20, .9), (.24, .36, .19, 1), (.46, .14, .22, 1), (.66, .30, .11, .9),
             (-.62, .02, .36, .95), (-.38, -.20, .24, .8), (-.08, .10, .14, .7), (.52, -.14, .16, .85),
             (.34, -.32, .10, .7), (-.28, -.46, .17, .75), (.12, .22, .14, .8), (-.55, .22, .2, .8)]
    def unit(x, z): return Vector((x, -math.sqrt(max(0, 1 - x * x - z * z)), z))
    centers = [(unit(x, z), r, k) for x, z, r, k in maria]
    craters = []
    for _ in range(900):
        v = Vector((rnd.gauss(0, 1), rnd.gauss(0, 1), rnd.gauss(0, 1))).normalized()
        craters.append((v, 0.012 + 0.07 * rnd.random() ** 4))
    tycho = unit(-.08, -.70); copern = unit(-.30, .14); kepler = unit(-.55, .12)
    cols = []
    for vert in me.vertices:
        p = vert.co.normalized()
        warp = noise.fractal(p * 3.1, 1, 2, 5) * .09
        sea = 0.0
        for c, r, k in centers:
            d = (p - c).length + warp
            t = max(0.0, min(1.0, (r - d) / (r * .45) + .5))
            sea = max(sea, t * t * (3 - 2 * t) * k)
        col = .60 + .12 * noise.fractal(p * 4.0, 1, 2, 6) + .05 * noise.noise(p * 38)
        col = col * (1 - sea) + (.27 + .06 * noise.fractal(p * 7.0, 1, 2, 4)) * sea
        h = .006 * noise.fractal(p * 14, 1, 2, 4)
        for c, r in craters:
            if abs(p.x - c.x) > r * 1.4: continue
            d = (p - c).length / r
            if d < 1.35:
                if d < 1: h -= r * .16 * (1 - d * d); col -= .03 * (1 - d)
                rim = math.exp(-((d - 1) / .16) ** 2); h += r * .07 * rim; col += .07 * rim * (1 - sea * .7)
        for c, r, reach, n in ((tycho, .06, .95, 17), (copern, .055, .34, 13), (kepler, .032, .24, 11)):
            dv = p - c; d = dv.length
            if d < r: col = .80; h -= .004
            elif d < reach:
                t1 = c.orthogonal().normalized(); t2 = c.cross(t1)
                a = math.atan2(dv.dot(t2), dv.dot(t1))
                ray = max(0.0, noise.noise(Vector((a * n * .5, n * 1.7, 0)))) * 1.6 + .08
                col += ray * (1 - d / reach) ** 1.4 * .45
        col = max(.08, min(.95, col))
        cols.append(col)
        vert.co = p * (1 + h)
    attr = me.color_attributes.new('c', 'FLOAT_COLOR', 'POINT')
    for i, c in enumerate(cols):
        attr.data[i].color = (c ** 2.2 * 1.02, c ** 2.2, c ** 2.2 * .95, 1)
    m = bpy.data.materials.new('moon'); m.use_nodes = True
    nt = m.node_tree; b = nt.nodes['Principled BSDF']
    a = nt.nodes.new('ShaderNodeAttribute'); a.attribute_name = 'c'
    nt.links.new(a.outputs['Color'], b.inputs['Base Color'])
    b.inputs['Roughness'].default_value = 1.0
    b.inputs['Specular IOR Level'].default_value = 0.0
    me.materials.clear(); me.materials.append(m)
    for poly in me.polygons: poly.use_smooth = True
    s.render.filepath = OUT + 'moon.png'
    bpy.ops.render.render(write_still=True)

which = sys.argv[1:] or ['moon', 'clear', 'night', 'partday', 'partnight', 'cloud', 'fog', 'rain', 'snow', 'storm']
for n in which:
    if n == 'moon': moon()
    else: icon(n, globals()['b_' + n])
    print('DONE', n, flush=True)
