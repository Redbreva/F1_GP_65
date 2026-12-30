#!/usr/bin/env python3
"""
Procedural Blender 5.x generator for F1 GP 65 — renders the wingless
1965 Lotus 33 (Caledonia 33 Climax V8) and all 6 fictional period liveries:

  - car_rear_0..5.png   (256x192 RGBA, transparent background)
  - car_front_0..5.png  (256x192 RGBA, transparent background)
  - cockpit_base.png    (1024x768 RGBA, transparent sky/road above cowl)
  - cockpit_wheel.png   (384x384 RGBA, 3-spoke walnut wood-rim wheel)
  - title_hero.png      (1024x768 RGB, golden-hour Lotus 33 hero shot)
  - pits_hero.png       (1024x768 RGB, side-3/4 Lotus 33 pit bay shot)
  - icon_car.png        (512x512 RGBA, app icon hero)
"""
import math
import os
import sys
from pathlib import Path

import bpy
import bmesh
from mathutils import Vector, Euler

OUT_DIR = Path("/Users/mark/Developer/F1_GP_65/Sources/F1GP65Core/Resources/Art")
BLEND_OUT = Path("/Users/mark/Developer/F1_GP_65/Blender/Lotus33.blend")

# 6 fictional 1965 Grand Prix team liveries (body RGB, stripe RGB, nose tip RGB)
LIVERIES = [
    ("caledonia", (0.04, 0.24, 0.11), (0.94, 0.74, 0.10), (0.94, 0.74, 0.10)), # BRG + yellow stripe
    ("rossetti",  (0.68, 0.06, 0.05), (0.94, 0.92, 0.86), (0.68, 0.06, 0.05)), # Racing Red
    ("bourne",    (0.03, 0.14, 0.10), (0.90, 0.34, 0.06), (0.90, 0.34, 0.06)), # Dark Green + orange nose
    ("surrey",    (0.08, 0.28, 0.14), (0.94, 0.94, 0.90), (0.08, 0.28, 0.14)), # Green + white stripe
    ("austral",   (0.05, 0.19, 0.10), (0.84, 0.64, 0.14), (0.84, 0.64, 0.14)), # Bottle Green + gold
    ("belge",     (0.07, 0.16, 0.45), (0.92, 0.80, 0.14), (0.92, 0.80, 0.14)), # Navy + yellow
]

def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)

def make_mat(name, color, metallic=0.0, roughness=0.35, coat=0.0, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = coat
    if "Alpha" in bsdf.inputs:
        bsdf.inputs["Alpha"].default_value = alpha
    return m

def smooth(obj):
    if obj.type != "MESH":
        return
    mesh = obj.data
    mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
    mesh.update()

def add_tube(name, p0, p1, radius, mat, collection, segs=10):
    v0, v1 = Vector(p0), Vector(p1)
    d = v1 - v0
    length = d.length
    if length < 1e-4:
        return None
    mid = (v0 + v1) * 0.5
    bpy.ops.mesh.primitive_cylinder_add(vertices=segs, radius=radius, depth=length, location=mid)
    obj = bpy.context.active_object
    obj.name = name
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(d.normalized())
    obj.data.materials.append(mat)
    smooth(obj)
    move_to(obj, collection)
    return obj

def move_to(obj, col):
    for c in list(obj.users_collection):
        c.objects.unlink(obj)
    col.objects.link(obj)

def build_body_shell(name, mat_body, col):
    """Build sleek cigar-shaped 1965 Lotus 33 monocoque along +Y (nose = +Y, tail = -Y)."""
    bm = bmesh.new()
    # (y, rx_half_width, rz_half_height, z_center)
    sections = [
        (-1.82, 0.14, 0.14, 0.40),
        (-1.60, 0.24, 0.20, 0.40),
        (-1.20, 0.31, 0.25, 0.39),
        (-0.68, 0.36, 0.28, 0.37),
        (-0.15, 0.37, 0.28, 0.35),
        ( 0.45, 0.35, 0.25, 0.33),
        ( 1.05, 0.30, 0.21, 0.31),
        ( 1.55, 0.22, 0.16, 0.29),
        ( 1.88, 0.14, 0.11, 0.28),
        ( 1.98, 0.08, 0.07, 0.28),
    ]
    n_ring = 24
    rings = []
    for y, rx, rz, zc in sections:
        ring = []
        for k in range(n_ring):
            ang = 2.0 * math.pi * k / n_ring
            x = math.cos(ang) * rx
            z = math.sin(ang) * rz + zc
            # Slightly flatten the underside for the monocoque belly
            if math.sin(ang) < -0.5:
                z = zc - rz * 0.80 + (math.sin(ang) + 0.5) * rz * 0.22
            # Sculpt subtle cockpit opening around y in [-0.35, 0.55], top
            if -0.35 <= y <= 0.52 and math.sin(ang) > 0.62:
                z -= 0.085
            ring.append(bm.verts.new((x, y, z)))
        rings.append(ring)

    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for k in range(n_ring):
            kn = (k + 1) % n_ring
            bm.faces.new((r0[k], r0[kn], r1[kn], r1[k]))
    # Cap tail & nose
    bm.faces.new(rings[0][::-1])
    bm.faces.new(rings[-1])

    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    obj.data.materials.append(mat_body)
    smooth(obj)
    move_to(obj, col)
    return obj

def build_stripe(name, mat_stripe, col):
    def add_strip(seg_name, pts):
        bm = bmesh.new()
        rows = [(bm.verts.new((-hw, y, z)), bm.verts.new((hw, y, z))) for y, hw, z in pts]
        for i in range(len(rows) - 1):
            a, b = rows[i]
            c, d = rows[i + 1]
            bm.faces.new((a, b, d, c))
        mesh = bpy.data.meshes.new(seg_name)
        bm.to_mesh(mesh)
        bm.free()
        obj = bpy.data.objects.new(seg_name, mesh)
        obj.data.materials.append(mat_stripe)
        smooth(obj)
        move_to(obj, col)

    # Rear engine deck stripe (behind roll hoop)
    add_strip(name + "_rear", [
        (-1.60, 0.058, 0.605),
        (-1.20, 0.066, 0.646),
        (-0.68, 0.070, 0.655),
        (-0.42, 0.068, 0.642),
    ])
    # Front nose stripe (ahead of cockpit)
    add_strip(name + "_front", [
        (0.56, 0.064, 0.580),
        (1.05, 0.058, 0.525),
        (1.55, 0.050, 0.456),
        (1.88, 0.042, 0.396),
        (1.98, 0.030, 0.355),
    ])

def build_wheel(name, pos, radius, width, mat_tyre, mat_rim, col):
    x, y, z = pos
    bpy.ops.mesh.primitive_cylinder_add(vertices=28, radius=radius, depth=width, location=(x, y, z), rotation=(0, math.pi * 0.5, 0))
    tyre = bpy.context.active_object
    tyre.name = name + "_tyre"
    tyre.data.materials.append(mat_tyre)
    smooth(tyre)
    move_to(tyre, col)

    # Slight bevel shoulder
    bev = tyre.modifiers.new("Bevel", "BEVEL")
    bev.width = min(0.032, width * 0.18)
    bev.segments = 3

    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=radius * 0.56, depth=width + 0.008, location=(x, y, z), rotation=(0, math.pi * 0.5, 0))
    rim = bpy.context.active_object
    rim.name = name + "_rim"
    rim.data.materials.append(mat_rim)
    smooth(rim)
    move_to(rim, col)

    # Dark recessed dish ring + 6 lug bumps for authentic Lotus wobbly-web magnesium wheel
    mat_dish = make_mat(name + "_dish", (0.14, 0.14, 0.15), metallic=0.5, roughness=0.42)
    outer_x = x + (width * 0.505 if x > 0 else -width * 0.505)
    bpy.ops.mesh.primitive_torus_add(
        major_segments=24, minor_segments=10,
        major_radius=radius * 0.39, minor_radius=radius * 0.095,
        location=(outer_x, y, z), rotation=(0, math.pi * 0.5, 0)
    )
    dish = bpy.context.active_object
    dish.data.materials.append(mat_dish)
    smooth(dish)
    move_to(dish, col)
    for k in range(6):
        ang = 2.0 * math.pi * k / 6.0
        bpy.ops.mesh.primitive_uv_sphere_add(
            segments=8, ring_count=6, radius=radius * 0.055,
            location=(outer_x + (0.012 if x > 0 else -0.012), y + math.cos(ang) * radius * 0.25, z + math.sin(ang) * radius * 0.25)
        )
        lug = bpy.context.active_object
        lug.data.materials.append(mat_rim)
        smooth(lug)
        move_to(lug, col)

    # Centre knock-off spinner
    sx = x + (width * 0.56 if x > 0 else -width * 0.56)
    bpy.ops.mesh.primitive_cone_add(vertices=10, radius1=0.042, radius2=0.018, depth=0.055, location=(sx, y, z), rotation=(0, math.pi * 0.5 if x > 0 else -math.pi * 0.5, 0))
    sp = bpy.context.active_object
    sp.name = name + "_spinner"
    sp.data.materials.append(mat_rim)
    smooth(sp)
    move_to(sp, col)

def build_lotus33(body_rgb, stripe_rgb, nose_rgb, include_driver=True):
    col = bpy.data.collections.new("Lotus33")
    bpy.context.scene.collection.children.link(col)

    mat_body = make_mat("BodyPaint", body_rgb, metallic=0.12, roughness=0.22, coat=0.85)
    mat_stripe = make_mat("Stripe", stripe_rgb, metallic=0.08, roughness=0.26, coat=0.7)
    mat_nose = make_mat("NoseLip", nose_rgb, metallic=0.10, roughness=0.24, coat=0.8)
    mat_tyre = make_mat("Tyre", (0.045, 0.045, 0.048), metallic=0.0, roughness=0.78)
    mat_rim = make_mat("Alloy", (0.78, 0.80, 0.82), metallic=0.92, roughness=0.24)
    mat_chrome = make_mat("Chrome", (0.90, 0.91, 0.93), metallic=1.0, roughness=0.08)
    mat_exhaust = make_mat("Exhaust", (0.74, 0.72, 0.68), metallic=0.88, roughness=0.28)
    mat_dark = make_mat("Dark", (0.05, 0.05, 0.06), metallic=0.25, roughness=0.55)
    mat_brass = make_mat("Brass", (0.86, 0.66, 0.24), metallic=0.92, roughness=0.22)
    mat_glass = make_mat("Glass", (0.82, 0.92, 0.96), metallic=0.0, roughness=0.05, alpha=0.35)
    mat_helmet = make_mat("Helmet", (0.93, 0.93, 0.90), metallic=0.05, roughness=0.18, coat=0.9)
    mat_suit = make_mat("Suit", (0.14, 0.24, 0.36), metallic=0.0, roughness=0.85)
    mat_white = make_mat("Roundel", (0.95, 0.95, 0.92), metallic=0.0, roughness=0.25)

    # Monocoque shell & stripe
    build_body_shell("Monocoque", mat_body, col)
    build_stripe("RacingStripe", mat_stripe, col)

    # Radiator mouth nose intake
    bpy.ops.mesh.primitive_torus_add(
        major_radius=0.115, minor_radius=0.025,
        location=(0, 1.93, 0.28), rotation=(math.pi * 0.5, 0, 0)
    )
    mouth = bpy.context.active_object
    mouth.scale = (1.15, 0.72, 1.0)
    mouth.data.materials.append(mat_nose)
    smooth(mouth)
    move_to(mouth, col)

    bpy.ops.mesh.primitive_cylinder_add(vertices=18, radius=0.095, depth=0.08, location=(0, 1.90, 0.28), rotation=(math.pi * 0.5, 0, 0))
    rad = bpy.context.active_object
    rad.scale = (1.15, 0.70, 1.0)
    rad.data.materials.append(mat_dark)
    move_to(rad, col)

    # Number roundel on nose
    bpy.ops.mesh.primitive_cylinder_add(vertices=20, radius=0.14, depth=0.015, location=(0, 1.38, 0.48), rotation=(0.18, 0, 0))
    rnd = bpy.context.active_object
    rnd.data.materials.append(mat_white)
    smooth(rnd)
    move_to(rnd, col)

    # Tall, narrow 1965 Dunlop R6 cross-ply tyres (NO WINGS!)
    # Wheelbase = 2.31 m (front y = +1.18, rear y = -1.13)
    build_wheel("FL", (-0.68,  1.18, 0.29), 0.29, 0.165, mat_tyre, mat_rim, col)
    build_wheel("FR", ( 0.68,  1.18, 0.29), 0.29, 0.165, mat_tyre, mat_rim, col)
    build_wheel("RL", (-0.70, -1.13, 0.315), 0.315, 0.215, mat_tyre, mat_rim, col)
    build_wheel("RR", ( 0.70, -1.13, 0.315), 0.315, 0.215, mat_tyre, mat_rim, col)

    # Exposed chrome double wishbones
    for side in (-1, 1):
        # Front
        add_tube(f"FWU1_{side}", (side*0.24,  1.28, 0.38), (side*0.64,  1.18, 0.40), 0.014, mat_chrome, col)
        add_tube(f"FWU2_{side}", (side*0.24,  1.00, 0.38), (side*0.64,  1.18, 0.40), 0.014, mat_chrome, col)
        add_tube(f"FWL1_{side}", (side*0.22,  1.30, 0.20), (side*0.64,  1.18, 0.18), 0.016, mat_chrome, col)
        add_tube(f"FWL2_{side}", (side*0.22,  0.96, 0.20), (side*0.64,  1.18, 0.18), 0.016, mat_chrome, col)
        # Rear
        add_tube(f"RWU1_{side}", (side*0.24, -0.94, 0.40), (side*0.66, -1.13, 0.42), 0.016, mat_chrome, col)
        add_tube(f"RWU2_{side}", (side*0.22, -1.32, 0.40), (side*0.66, -1.13, 0.42), 0.016, mat_chrome, col)
        add_tube(f"RWL1_{side}", (side*0.20, -0.90, 0.21), (side*0.66, -1.13, 0.19), 0.018, mat_chrome, col)
        add_tube(f"RWL2_{side}", (side*0.20, -1.36, 0.21), (side*0.66, -1.13, 0.19), 0.018, mat_chrome, col)
        # Driveshaft & radius arm
        add_tube(f"DS_{side}", (side*0.18, -1.13, 0.31), (side*0.66, -1.13, 0.315), 0.022, mat_dark, col)

    # Exposed rear Coventry Climax V8 cam covers, 8 brass intake trumpets & bundle-of-snakes exhausts
    for side in (-1, 1):
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(side*0.15, -0.82, 0.54))
        vc = bpy.context.active_object
        vc.scale = (0.09, 0.28, 0.08)
        vc.rotation_euler = (0, side * 0.42, 0)
        vc.data.materials.append(mat_rim)
        smooth(vc)
        move_to(vc, col)
        for j in range(4):
            y_t = -0.64 - j * 0.115
            bpy.ops.mesh.primitive_cone_add(vertices=12, radius1=0.018, radius2=0.028, depth=0.14, location=(side*0.09, y_t, 0.65))
            tr = bpy.context.active_object
            tr.data.materials.append(mat_brass)
            smooth(tr)
            move_to(tr, col)
        # Twin upper tailpipes sweeping straight out past the ZF gearbox!
        add_tube(f"Ex_{side}_a", (side*0.18, -0.95, 0.46), (side*0.21, -1.55, 0.54), 0.028, mat_exhaust, col)
        add_tube(f"Ex_{side}_b", (side*0.21, -1.55, 0.54), (side*0.19, -1.96, 0.56), 0.032, mat_exhaust, col)
        add_tube(f"Ex_{side}_c", (side*0.16, -0.95, 0.38), (side*0.18, -1.55, 0.46), 0.026, mat_exhaust, col)

    # Rear ZF gearbox casing
    bpy.ops.mesh.primitive_cylinder_add(vertices=16, radius=0.13, depth=0.45, location=(0, -1.46, 0.31), rotation=(math.pi * 0.5, 0, 0))
    gb = bpy.context.active_object
    gb.data.materials.append(mat_rim)
    smooth(gb)
    move_to(gb, col)

    # Smooth continuous tubular chrome roll hoop behind driver
    bpy.ops.mesh.primitive_torus_add(
        major_segments=32, minor_segments=12,
        major_radius=0.22, minor_radius=0.019,
        location=(0, -0.34, 0.59), rotation=(math.pi * 0.5, 0, 0)
    )
    hoop = bpy.context.active_object
    hoop.scale = (0.88, 1.0, 1.15)
    hoop.data.materials.append(mat_chrome)
    smooth(hoop)
    move_to(hoop, col)
    add_tube("HoopBrace", (0, -0.34, 0.84), (0, -0.78, 0.56), 0.015, mat_chrome, col, segs=10)

    # Thin chrome windscreen edge rail (clean unobstructed view from cockpit!)
    for k in range(14):
        a0 = -1.25 + 2.50 * k / 14.0
        a1 = -1.25 + 2.50 * (k + 1) / 14.0
        p0 = (math.sin(a0) * 0.28, 0.52 - (1.0 - math.cos(a0)) * 0.16, 0.635 - (1.0 - math.cos(a0)) * 0.045)
        p1 = (math.sin(a1) * 0.28, 0.52 - (1.0 - math.cos(a1)) * 0.16, 0.635 - (1.0 - math.cos(a1)) * 0.045)
        add_tube(f"WSRim_{k}", p0, p1, 0.008, mat_chrome, col, segs=8)

    # Wing mirrors
    for side in (-1, 1):
        add_tube(f"MirStalk_{side}", (side*0.26, 0.54, 0.53), (side*0.37, 0.56, 0.61), 0.008, mat_chrome, col, segs=6)
        bpy.ops.mesh.primitive_uv_sphere_add(segments=12, ring_count=8, radius=0.044, location=(side*0.38, 0.56, 0.62))
        m = bpy.context.active_object
        m.scale = (1.1, 0.65, 0.95)
        m.data.materials.append(mat_chrome)
        smooth(m)
        move_to(m, col)

    # Driver bust + classic white open-face helmet
    if include_driver:
        bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=12, radius=0.165, location=(0, -0.05, 0.52))
        sh = bpy.context.active_object
        sh.scale = (1.28, 0.72, 0.85)
        sh.data.materials.append(mat_suit)
        smooth(sh)
        move_to(sh, col)

        bpy.ops.mesh.primitive_uv_sphere_add(segments=18, ring_count=14, radius=0.128, location=(0, -0.08, 0.72))
        h = bpy.context.active_object
        h.data.materials.append(mat_helmet)
        smooth(h)
        move_to(h, col)

        # Dark goggles band
        bpy.ops.mesh.primitive_torus_add(major_radius=0.118, minor_radius=0.019, location=(0, -0.04, 0.74), rotation=(0.12, 0, 0))
        g = bpy.context.active_object
        g.data.materials.append(mat_dark)
        smooth(g)
        move_to(g, col)

    return col

def setup_studio(engine="BLENDER_EEVEE", transparent=True, bg=(0.08, 0.10, 0.13)):
    sc = bpy.context.scene
    sc.render.engine = engine
    if hasattr(sc, "eevee"):
        try:
            sc.eevee.taa_render_samples = 24
        except Exception:
            pass
    sc.render.film_transparent = transparent
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA" if transparent else "RGB"
    sc.view_settings.view_transform = "Filmic" if "Filmic" in [i.identifier for i in sc.view_settings.bl_rna.properties["view_transform"].enum_items] else "AgX"

    world = bpy.data.worlds.new("World")
    sc.world = world
    world.use_nodes = True
    bg_node = world.node_tree.nodes.get("Background")
    if bg_node:
        bg_node.inputs[0].default_value = (*bg, 1.0)
        bg_node.inputs[1].default_value = 0.85

    # Key sun light
    sun_d = bpy.data.lights.new("Sun", type="SUN")
    sun_d.energy = 3.6
    sun_d.color = (1.0, 0.96, 0.88)
    sun = bpy.data.objects.new("Sun", sun_d)
    sun.rotation_euler = (0.72, 0.25, -0.58)
    sc.collection.objects.link(sun)

    # Soft sky fill
    fill_d = bpy.data.lights.new("Fill", type="AREA")
    fill_d.energy = 120
    fill_d.size = 6.0
    fill_d.color = (0.76, 0.86, 1.0)
    fill = bpy.data.objects.new("Fill", fill_d)
    fill.location = (-3.5, 2.5, 4.0)
    fill.rotation_euler = (0.75, 0, -0.95)
    sc.collection.objects.link(fill)

    # Rim light for exhaust/wishbone sparkle
    rim_d = bpy.data.lights.new("Rim", type="AREA")
    rim_d.energy = 90
    rim_d.size = 4.0
    rim_d.color = (1.0, 0.93, 0.80)
    rim = bpy.data.objects.new("Rim", rim_d)
    rim.location = (3.0, -3.5, 2.5)
    rim.rotation_euler = (1.0, 0, 2.4)
    sc.collection.objects.link(rim)

def make_camera(loc, target, lens=42):
    cam_d = bpy.data.cameras.new("Cam")
    cam_d.lens = lens
    cam = bpy.data.objects.new("Cam", cam_d)
    cam.location = Vector(loc)
    direction = Vector(target) - cam.location
    cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    bpy.context.scene.collection.objects.link(cam)
    bpy.context.scene.camera = cam
    return cam

def render_to(path, w, h):
    sc = bpy.context.scene
    sc.render.resolution_x = w
    sc.render.resolution_y = h
    sc.render.resolution_percentage = 100
    sc.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)

def build_steering_wheel():
    col = bpy.data.collections.new("Wheel")
    bpy.context.scene.collection.children.link(col)
    mat_wood = make_mat("Walnut", (0.28, 0.12, 0.04), metallic=0.0, roughness=0.22, coat=0.90)
    mat_alu = make_mat("BrushedAlu", (0.80, 0.82, 0.85), metallic=0.94, roughness=0.28)
    mat_boss = make_mat("Boss", (0.06, 0.24, 0.12), metallic=0.1, roughness=0.25, coat=0.8)

    # Classic walnut rim
    bpy.ops.mesh.primitive_torus_add(major_segments=64, minor_segments=18, major_radius=0.38, minor_radius=0.030, location=(0, 0, 0))
    rim = bpy.context.active_object
    rim.data.materials.append(mat_wood)
    smooth(rim)
    move_to(rim, col)

    # 3 brushed aluminium spokes reaching cleanly into the walnut rim
    for ang in (math.pi * 0.96, math.pi * 0.04, -math.pi * 0.5):
        cx, cy = math.cos(ang) * 0.215, math.sin(ang) * 0.215
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(cx, cy, -0.015))
        sp = bpy.context.active_object
        sp.scale = (0.31, 0.046, 0.010)
        sp.rotation_euler = (0, 0, ang)
        sp.data.materials.append(mat_alu)
        smooth(sp)
        move_to(sp, col)
        # Lightening hole rings cleanly inside each spoke
        for r in (0.15, 0.225, 0.30):
            bpy.ops.mesh.primitive_torus_add(major_radius=0.015, minor_radius=0.004, location=(math.cos(ang)*r, math.sin(ang)*r, -0.009))
            hr = bpy.context.active_object
            hr.data.materials.append(make_mat("Hole", (0.12, 0.12, 0.14), 0.3, 0.7))
            move_to(hr, col)

    # Centre boss
    bpy.ops.mesh.primitive_cylinder_add(vertices=28, radius=0.095, depth=0.04, location=(0, 0, 0.005))
    hub = bpy.context.active_object
    hub.data.materials.append(mat_alu)
    smooth(hub)
    move_to(hub, col)
    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=0.068, depth=0.048, location=(0, 0, 0.009))
    cap = bpy.context.active_object
    cap.data.materials.append(mat_boss)
    smooth(cap)
    move_to(cap, col)

def main():
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    BLEND_OUT.parent.mkdir(parents=True, exist_ok=True)

    # 1. Render all 6 livery car_rear & car_front sprites
    for idx, (name, body, stripe, nose) in enumerate(LIVERIES):
        clear_scene()
        setup_studio(transparent=True)
        build_lotus33(body, stripe, nose, include_driver=True)
        make_camera((0.0, -4.35, 0.88), (0.0, -0.4, 0.42), lens=50)
        render_to(OUT_DIR / f"car_rear_{idx}.png", 256, 192)
        bpy.data.objects["Cam"].location = Vector((0.0, 4.45, 0.88))
        bpy.data.objects["Cam"].rotation_euler = (Vector((0.0, 0.4, 0.42)) - Vector((0.0, 4.45, 0.88))).to_track_quat("-Z", "Y").to_euler()
        render_to(OUT_DIR / f"car_front_{idx}.png", 256, 192)
        print(f"Rendered livery {idx}: {name}")

    # 2. Save Lotus33.blend & render title/pits/icon heroes
    clear_scene()
    setup_studio(transparent=False, bg=(0.30, 0.36, 0.44))
    build_lotus33(*LIVERIES[0][1:], include_driver=False)

    # Ground tarmac plane
    bpy.ops.mesh.primitive_plane_add(size=40, location=(0, 0, 0))
    ground = bpy.context.active_object
    ground.data.materials.append(make_mat("Tarmac", (0.11, 0.115, 0.125), metallic=0.0, roughness=0.72))

    # Golden-hour key sun
    sun = bpy.data.objects["Sun"]
    sun.data.energy = 5.2
    sun.data.color = (1.0, 0.86, 0.66)
    sun.rotation_euler = (1.18, 0.15, -0.95)

    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_OUT))

    # Title hero (dramatic low front-3/4 shot)
    make_camera((2.65, 3.35, 0.72), (-0.1, 0.1, 0.40), lens=44)
    render_to(OUT_DIR / "title_hero.png", 1024, 768)

    # Pits hero (wider side-3/4 framing both axles cleanly!)
    bpy.data.objects["Cam"].location = Vector((4.85, -1.25, 1.15))
    bpy.data.objects["Cam"].rotation_euler = (Vector((0.0, 0.02, 0.36)) - Vector((4.85, -1.25, 1.15))).to_track_quat("-Z", "Y").to_euler()
    render_to(OUT_DIR / "pits_hero.png", 1024, 768)

    # Transparent icon render (high front-3/4!)
    bpy.context.scene.render.film_transparent = True
    bpy.context.scene.render.image_settings.color_mode = "RGBA"
    ground.hide_render = True
    bpy.data.objects["Cam"].location = Vector((2.55, 2.85, 1.85))
    bpy.data.objects["Cam"].rotation_euler = (Vector((0.0, 0.05, 0.35)) - Vector((2.55, 2.85, 1.85))).to_track_quat("-Z", "Y").to_euler()
    render_to(OUT_DIR / "icon_car.png", 512, 512)

    # 3. Driver's eye cockpit base (transparent sky/track above nosecone!)
    clear_scene()
    setup_studio(transparent=True)
    build_lotus33(*LIVERIES[0][1:], include_driver=False)
    # Hide driver roll hoop? Keep nose, front wheels, wishbones, mirrors & windscreen visible!
    make_camera((0.0, -0.22, 0.80), (0.0, 3.0, 0.42), lens=26)
    render_to(OUT_DIR / "cockpit_base.png", 1024, 768)

    # 4. 3-spoke walnut wood-rim steering wheel sprite
    clear_scene()
    setup_studio(transparent=True)
    build_steering_wheel()
    make_camera((0.0, 0.0, 1.45), (0.0, 0.0, 0.0), lens=50)
    render_to(OUT_DIR / "cockpit_wheel.png", 384, 384)
    print("ALL BLENDER ASSETS RENDERED.")

if __name__ == "__main__":
    main()
