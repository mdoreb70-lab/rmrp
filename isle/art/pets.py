import os, sys, math
exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'ui.py')).read().split("names = sys.argv")[0])

INK = lambda: mat('ink', '12141F', 0.15)
def eyes(state, x, z, y, r=.14, col=None):
    m = col or INK()
    for s in (-1, 1):
        cx = s * x
        if state == 'open':
            sphere((cx, y, z), r, m, (1, .5, 1.25))
            sphere((cx - r * .32, y - r * .55, z + r * .5), r * .3, mat('gl', 'FFFFFF', .1, 1.0))
        elif state == 'blink': tube([(cx - r, z), (cx + r, z)], r * .3, m, y=y)
        elif state == 'happy': tube(arc(cx, z - r * .5, r * 1.1, 25, 155, 12), r * .32, m, y=y)
        else: tube(arc(cx, z + r * .5, r * 1.1, 205, 335, 12), r * .28, m, y=y)
def mouth(state, z, y, m):
    if state == 'sleep': sphere((0, y, z), .07, m, (1, .5, 1))
    elif state == 'happy': tube(arc(0, z + .06, .17, 200, 340, 12), .05, m, y=y)
    else: tube(arc(0, z + .09, .12, 225, 315, 8), .042, m, y=y)
def phones(state, w, z, top):
    if state != 'happy': return
    d = DK(); a = mat('hp', 'FF5C8A', .3, .08)
    tube(arc(0, z, w, 0, 180, 28), .08, d, y=-.05) if top is None else tube([(-w, z), (-w * .8, top), (0, top + .12), (w * .8, top), (w, z)], .08, d, y=-.05)
    for s in (-1, 1): sphere((s * w, -.1, z), .26, a, (.7, 1, 1.15))

def blob(st):
    b = mat('bl', '5B8CFF', .25, .05)
    sphere((0, 0, -.06), .9, b, (1.06, .86, .98))
    y = -.77
    eyes(st, .32, .06, y); mouth(st, -.24, -.79, INK())
    ch = mat('ck', 'FF8FB1', .5, .12)
    for s in (-1, 1): sphere((s * .56, -.64, -.2), .11, ch, (1.3, .3, .8))
    phones(st, .98, -.02, None)
def cat(st):
    f = mat('fur', 'FF9D4A', .55)
    for s in (-1, 1):
        prism([(s * .9, .18), (s * .72, 1.02), (s * .2, .66)], f, d=.34, r=.1)
        prism([(s * .76, .42), (s * .68, .82), (s * .42, .64)], mat('in', 'FFC2C9', .6), y=-.2, d=.06, r=.02)
    sphere((0, 0, -.1), .84, f, (1.14, .84, .92))
    sphere((0, -.56, -.36), .3, mat('mz', 'FFF3E6', .55), (1.4, .65, .85))
    eyes(st, .38, .02, -.72, .13)
    sphere((0, -.79, -.25), .07, mat('ns', 'E8607A', .3), (1.3, .7, .9))
    mouth(st, -.44, -.78, INK())
    w = WH()
    for s in (-1, 1):
        tube([(s * .5, -.3), (s * 1.12, -.22)], .022, w, y=-.62); tube([(s * .5, -.44), (s * 1.1, -.5)], .022, w, y=-.62)
    phones(st, 1.02, -.04, .86)
def robot(st):
    body = mat('rb', 'DDE4F2', .3)
    box(0, -.1, 1.86, 1.44, body, r=.46, d=.9)
    box(0, -.1, 1.46, 1.0, mat('scr', '0E1220', .12), y=-.43, d=.14, r=.3)
    cy = mat('cy', '4BE8FF', .3, 1.6)
    eyes(st, .34, .02, -.54, .14, cy)
    mouth(st, -.33, -.54, cy)
    tube([(0, .6), (0, .9)], .06, GR(), y=0); sphere((0, 0, 1.0), .16, mat('lamp', 'FF5C8A' if st == 'happy' else '4BE8FF', .2, .9))
    for s in (-1, 1): cyl(s * .98, -.1, .26, .2, GR(), axis='x', bev=.07)
    phones(st, 1.04, -.08, .82)
def ghost(st):
    g = mat('gh', 'F3F0FF', .3, .1)
    sphere((0, 0, .16), .78, g, (1.04, .8, 1))
    bpy.ops.mesh.primitive_cylinder_add(vertices=64, radius=.8, depth=.8, location=(0, 0, -.24))
    o = bpy.context.object; o.scale = (1.01, .78, 1); add(o, g)
    for x, r in ((-.52, .29), (0, .3), (.52, .29)): sphere((x, 0, -.64), r, g, (1, .9, 1))
    eyes(st, .28, .2, -.66, .15); mouth(st, -.14, -.66, INK())
    ch = mat('ck2', 'C9A7FF', .5, .2)
    for s in (-1, 1): sphere((s * .5, -.56, -.02), .11, ch, (1.3, .3, .8))
    phones(st, .9, .1, None)

def me(st):
    sk = mat('cr', 'FFE3C2', .45, .04)
    sphere((0, 0, -.1), .86, sk, (1.06, .86, .96))
    y = -.8
    eyes(st, .34, -.02, y, .11)
    fr = mat('frm', '5A3FD6', .25, .1)
    for s_ in (-1, 1): tube(arc(s_ * .34, -.02, .27, 0, 360, 32), .055, fr, y=-.92)
    tube([(-.08, .02), (.08, .02)], .045, fr, y=-.92)
    for s_ in (-1, 1): tube([(s_ * .6, .02), (s_ * .9, .1)], .045, fr, y=-.55)
    mouth(st, -.46, -.76, INK())
    ch = mat('ck3', 'FF9E8A', .5, .12)
    for s_ in (-1, 1): sphere((s_ * .6, -.62, -.34), .1, ch, (1.3, .3, .8))
    g = mat('leaf', '37C978', .4, .08)
    tube([(0, .7), (.02, .96)], .05, g, y=-.2)
    sphere((-.2, -.2, 1.0), .2, g, (1.2, .45, .6)); sphere((.23, -.2, 1.08), .2, g, (1.2, .45, .6))
    phones(st, 1.02, -.06, .86)
def panda(st):
    w = mat('pw', 'F6F7FB', .5); k = mat('pk', '232633', .5)
    for s_ in (-1, 1): sphere((s_ * .68, .1, .6), .32, k)
    sphere((0, 0, -.08), .88, w, (1.08, .84, .94))
    for s_ in (-1, 1): sphere((s_ * .36, -.68, 0), .25, k, (.95, .35, 1.2))
    white = mat('pe', 'FFFFFF', .2, .5)
    if st == 'open': eyes(st, .34, .02, -.8, .09, white)
    else: eyes(st, .34, .02, -.84, .12, white)
    sphere((0, -.8, -.3), .1, k, (1.35, .6, .85))
    mouth(st, -.52, -.76, k)
    phones(st, 1.02, -.04, .9)
def frog(st):
    g = mat('fg', '54D06A', .35, .03)
    for s_ in (-1, 1):
        sphere((s_ * .46, -.02, .46), .38, g)
        sphere((s_ * .46, -.3, .48), .25, WH(), (1, .7, 1))
    sphere((0, 0, -.2), .84, g, (1.18, .84, .82))
    eyes(st, .46, .48, -.52, .11)
    mouth('happy' if st in ('happy', 'open') else st, -.34, -.76, INK())
    ch = mat('ck4', 'FF8FB1', .5, .1)
    for s_ in (-1, 1): sphere((s_ * .62, -.6, -.24), .11, ch, (1.3, .3, .8))
    phones(st, 1.04, -.04, .98)
def penguin(st):
    n = mat('pn', '2C3A66', .35, .03); w = WH()
    sphere((0, 0, -.04), .9, n, (1.0, .84, 1.02))
    for s_ in (-1, 1): sphere((s_ * .27, -.52, .06), .4, w, (1, .6, 1.08))
    sphere((0, -.5, -.34), .44, w, (1.2, .62, .9))
    eyes(st, .3, .1, -.79, .12)
    o = mat('bk', 'FF9F2E', .35, .08)
    sphere((0, -.84, -.2), .16, o, (1.35, .8, .62))
    if st == 'happy': sphere((0, -.8, -.34), .1, o, (1.2, .7, .6))
    phones(st, 1.0, -.02, .92)
def fox(st):
    f = mat('fx', 'F26B2E', .5); w = WH()
    for s_ in (-1, 1):
        prism([(s_ * .96, .06), (s_ * .86, 1.08), (s_ * .24, .6)], f, d=.34, r=.1)
        prism([(s_ * .8, .4), (s_ * .78, .86), (s_ * .46, .62)], mat('fin', '3A2A33', .6), y=-.2, d=.06, r=.02)
    sphere((0, 0, -.08), .84, f, (1.14, .82, .88))
    for s_ in (-1, 1): sphere((s_ * .36, -.42, -.34), .42, w, (1.15, .75, .8))
    eyes(st, .36, .06, -.73, .12)
    sphere((0, -.84, -.24), .11, INK(), (1.3, .8, .9))
    mouth(st, -.48, -.76, INK())
    phones(st, 1.02, -.02, .86)
def alien(st):
    g = mat('al', 'A7F04F', .3, .08)
    sphere((0, 0, .06), .84, g, (1.14, .82, .92))
    sphere((0, 0, -.44), .5, g, (1.0, .8, .9))
    k = INK()
    if st == 'open':
        for s_ in (-1, 1):
            sphere((s_ * .36, -.66, .04), .25, k, (1.05, .4, 1.3))
            sphere((s_ * .36 - .08, -.8, .18), .075, mat('gl2', 'FFFFFF', .1, 1.0))
    else: eyes(st, .36, .04, -.74, .17)
    mouth(st, -.46, -.62, k)
    for s_ in (-1, 1):
        tube([(s_ * .4, .68), (s_ * .62, 1.0)], .05, g, y=0); sphere((s_ * .64, 0, 1.03), .14, mat('tip', 'FF5CC8', .3, .4))
    phones(st, 1.0, -.02, .84)

for name, fn in [p for p in (('claude', me), ('robot', robot), ('blob', blob), ('cat', cat), ('ghost', ghost), ('panda', panda), ('frog', frog), ('penguin', penguin), ('fox', fox), ('alien', alien)) if not sys.argv[1:] or p[0] in sys.argv[1:]]:
    for st in ('open', 'blink', 'happy', 'sleep'):
        icon('pet_%s_%s' % (name, st), lambda: fn(st), 192)
    print('DONE', name, flush=True)
