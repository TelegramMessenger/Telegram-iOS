"""Export the Utyan companion from the animator's emotions file into renderer components.

Run headless; the source document is never saved:

    Blender -b --disable-autoexec utyan_animations8.blend --python export_utyan.py -- OUTPUT_DIR

The file holds several copies of the duck, each with its own rig and a baked timeline. The model is the
`DUCK_HEY` copy; clips from other copies are retargeted onto it by bone and shape-key name (their rigs
share HEY's rest pose). Written into OUTPUT_DIR:

    utyan.model.glb                body, wings, beak (one slot per authored material), eyes; sockets on
                                   bone/beak (headwear, ears, brows, face, hair) and on root (effect)
    utyan.materials.glb            materials for every model slot
    utyan_idle.animation.glb       the neutral pose (HEY before it waves, wings at their bind pose), facing forward
    utyan_hey.animation.glb        "hey": a wave (HEY frames 160...250)
    utyan_kiss.animation.glb       "kiss": an air kiss (DUCK_CHMOKE frames 160...250)
    utyan_tuft.item.glb            the default tuft, for the `hair` socket, and its materials
    utyan_tuft_hey.animation.glb   the tuft's bounce during "hey" (an item clip)
    utyan_<figure>.model.glb, .materials.glb, _idle/_hey/_kiss.animation.glb
                                   the other figures (chubby, muscular, classic, baby), each with its own rig and
                                   the regular clips retargeted onto it
    utyan_hair_<id>.item.glb, _item.materials.glb
                                   hairstyles on the `hair` socket (ponytail, sideswept, sideponytail,
                                   softsweep, doublebuns)
    utyan_thumb_figure_<id>.png, utyan_thumb_hair_<id>.png
                                   192 px thumbnails for the look screen
    utyan_looks.json               the figures and hairstyles, by gender, with their files and names
    utyan_hearts.item.glb          the kiss's hearts, for the `effect` socket, and their materials
    utyan_hearts_kiss.animation.glb  the hearts' flight during "kiss"
    utyan.scene.glb                camera and render profile (area lights, world, compositor)

The aging shape keys (the demo of frames 20...140) are baked into the mesh at their value in the "hey"
clip; expression keys stay as morph targets, which the renderer can drive on top of any clip. Shader
graphs are baked to one 256 px texture per material, ambient occlusion taken as 1. Meshes keep their
control cage behind the private GIFT_subdivision extension.
"""
from copy import deepcopy
from pathlib import Path
import bpy, bmesh, hashlib, json, math, struct, sys, tempfile, zlib
import numpy as np
from mathutils import Matrix, Quaternion, Vector
from mathutils.kdtree import KDTree

SCENE = 'duck_emotions'
LIGHTS = 'lights_3d.001'
TEXTURE_SIZE = 256
FPS = 30

HEY = 'DUCK_HEY'
HEY_FRAMES = (160, 250)
IDLE_FRAME = 60
# Authored object -> stable slot. Blender suffixes never reach the runtime.
SLOTS = {'body.006': 'body', 'wing.L.001': 'wings.L', 'wing.R.002': 'wings.R',
         'beak_hey_3d.017': 'beak', 'eye.L.014': 'eye.L', 'eye.R.021': 'eye.R'}
# Extra material parts split off a multi-material mesh: (object, material) -> slot.
PART_SLOTS = {('beak_hey_3d.017', 'darkred'): 'beak.mouth', ('beak_hey_3d.017', 'white'): 'beak.teeth'}
ROOT_OBJECT, RIG_OBJECT = 'NULL.001', 'hand.IK.L.002'
TUFT = ['hair2.006', 'hair3.003']
# Shape keys that pick an age or a hairstyle; everything else on the model is an expression.
AGE_KEYS = {'bebe', 'mid', 'teen', 'adult', 'old', 'smol', 'big', 'child', 'chopchop', 'baby', 'Key 1'}

KISS = 'DUCK_CHMOKE'
KISS_FRAMES = (160, 250)
KISS_FRAME_VISIBLE = 215  # hearts have zero scale before 188; their cage is written where they are visible
# Retargeting: authored object in the kiss copy -> model node id.
KISS_TARGETS = {'NULL.009': 'root', 'hand.IK.L.017': 'rig', 'beak_hey_3d.029': ['mesh/beak', 'mesh/beak.mouth'],
                'eye.L.024': 'mesh/eye.L', 'eye.R.035': 'mesh/eye.R', 'wing.L.006': 'mesh/wings.L',
                'wing.R.007': 'mesh/wings.R'}
HEARTS = ['heart.009', 'heart.010']

# The other figures: the same duck in other copies, each with its own rig, so each gets its own clips (HEY's wave and
# CHMOKE's kiss retargeted onto it). Slots map authored objects; a mirrored mesh listed under `split` is cut into its
# two sides, named by the side (+X is the duck's left, as `eye.L` in HEY).
def figure_slots(body, wing_l, wing_r, beak, eyes, lashes=()):
    return {body: 'body', wing_l: 'wings.L', wing_r: 'wings.R', beak: 'beak', **eyes, **dict(lashes)}

FIGURES = [
    dict(id='regular', gender='boy', name='Regular'),
    # The baby without lashes, for boys: the same copy and rig as the girls' baby.
    dict(id='babyboy', gender='boy', name='Baby', collection='DUCK_CHMOKE_baby', root='NULL.006', rig='hand.IK.L.007',
         body='body.016', slots=figure_slots('body.016', 'wing.L.003', 'wing.R.004', 'beak_hey_3d.019', {}),
         split={'eye.R.025': ('eye.L', 'eye.R')}, reuse='baby', without={'lash.L', 'lash.R'}),
    dict(id='chubby', gender='boy', name='Chubby', collection='DUCK_fat', root='NULL.002', rig='hand.IK.L.006',
         body='body.015', slots=figure_slots('body.015', 'wing.L.002', 'wing.R.003', 'beak_hey_3d.018',
                                             {'eye.L.015': 'eye.L', 'eye.R.022': 'eye.R'}),
         mirrored_wing='wing.R.003',
         parts={('beak_hey_3d.018', 'darkred'): 'beak.mouth', ('beak_hey_3d.018', 'white'): 'beak.teeth'}),
    dict(id='muscular', gender='boy', name='Muscular', collection='DUCK_blv_CHAD', root='NULL.015', rig='hand.IK.L.023',
         body='body.029', slots=figure_slots('body.029', 'wing.L.011', 'wing.R.012', 'beak_hey_3d.035',
                                             {'eye.L.030': 'eye.L', 'eye.R.041': 'eye.R'}),
         mirrored_wing='wing.R.012',
         # The chest and shoulders: the right side of each, mirrored across the body. The chest hangs off the body
         # object (here it takes the body's weights under it, so it turns and breathes with the body), the shoulder
         # off the right wing's bone (the copy off the left).
         rigid={'Cube.068': ('pecs', None), 'Cube.069': ('shoulders', 'hand.R')},
         parts={('beak_hey_3d.035', 'darkred.002'): 'beak.mouth', ('beak_hey_3d.035', 'white.002'): 'beak.teeth'}),
    dict(id='classic', gender='girl', name='Regular', collection='DUCK_CHMOKE', root='NULL.009', rig='hand.IK.L.017',
         body='body.020', slots=figure_slots('body.020', 'wing.L.006', 'wing.R.007', 'beak_hey_3d.029',
                                             {'eye.L.024': 'eye.L', 'eye.R.035': 'eye.R'},
                                             [('lash.L.002', 'lash.L'), ('lash.R.003', 'lash.R')]),
         parts={('beak_hey_3d.029', 'darkred'): 'beak.mouth', ('beak_hey_3d.029', 'white'): 'beak.teeth'}),
    dict(id='baby', gender='girl', name='Baby', collection='DUCK_CHMOKE_baby', root='NULL.006', rig='hand.IK.L.007',
         body='body.016', slots=figure_slots('body.016', 'wing.L.003', 'wing.R.004', 'beak_hey_3d.019', {}),
         split={'eye.R.025': ('eye.L', 'eye.R'), 'lash.R': ('lash.L', 'lash.R')},
         parts={('beak_hey_3d.019', 'darkred'): 'beak.mouth', ('beak_hey_3d.019', 'white'): 'beak.teeth'}),
]

SOCKETS = [(s, 'bone/beak') for s in ('headwear', 'ears', 'brows', 'face', 'hair')] + [('effect', 'root')]
IDENTITY = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]

OUTPUT = Path(sys.argv[sys.argv.index('--') + 1]).resolve()
OUTPUT.mkdir(parents=True, exist_ok=True)
# Intermediates (raw glTF, baked PNGs, report) stay out of OUTPUT, which is bundled as is.
WORK = Path(tempfile.mkdtemp(prefix='utyan-export-'))
SOURCE = Path(bpy.data.filepath)
source_digest = hashlib.sha256(SOURCE.read_bytes()).hexdigest()
notes = []
written = {}

scene = bpy.data.scenes[SCENE]
bpy.context.window.scene = scene
assert scene.render.fps == FPS

C = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))


def xyz(v):
    return list(C.to_3x3() @ v)


def isolate(*collections):
    def enable(layer, on):
        layer.exclude = not on
        layer.hide_viewport = False
        for child in layer.children:
            enable(child, on)
    for layer in bpy.context.view_layer.layer_collection.children:
        enable(layer, layer.name in collections + (LIGHTS,))
    bpy.context.view_layer.update()


def objects(names):
    return [bpy.data.objects[name] for name in names]


def reparent(obj, parent):
    """Hangs `obj` from `parent` where it stands: the old parent's inverse matrix must not carry over."""
    bpy.context.view_layer.update()
    world = obj.matrix_world.copy()
    obj.parent = parent
    obj.parent_type = 'OBJECT'
    obj.matrix_parent_inverse = Matrix.Identity(4)
    obj.matrix_world = world

# Hairstyles: items on the `hair` socket, from the copy whose one-bone hair armature they hang off (every copy's sits
# at the same place on the beak). Today's tuft comes from HEY.
HAIRS = [
    dict(id='tuft', gender='boy', name='Tuft'),
    dict(id='ponytail', gender='girl', name='Ponytail', collection='HAIR_GIRL_001', duck='DUCK_CHMOKE_baby',
         armature='Armature.005'),
    dict(id='sideswept', gender='girl', name='Side swept', collection='HAIR_GIRL_002', duck='DUCK_CHMOKE_baby',
         armature='Armature.005'),
    dict(id='sideponytail', gender='girl', name='Side ponytail', collection='HAIR_obs.001', duck='DUCK_CHMOKE',
         armature='Armature.009'),
    dict(id='softsweep', gender='girl', name='Soft sweep', collection='HAIR_009_soft_sweep', duck='DUCK_CHMOKE',
         armature='Armature.009'),
    dict(id='doublebuns', gender='girl', name='Double buns', collection='HAIR_013_double_buns', duck='DUCK_CHMOKE',
         armature='Armature.009'),
]
THUMBNAIL_SIZE = 192

# ================================================================ mesh preparation


def bake_age_keys(obj, frame):
    """Bakes the age keys at their value on `frame` into the Basis and every remaining key."""
    if not obj.data.shape_keys:
        return
    obj.data = obj.data.copy()
    scene.frame_set(frame)
    keys = obj.data.shape_keys.key_blocks
    basis = keys[0]
    count = len(obj.data.vertices)

    def coords(block):
        out = np.empty(count * 3, dtype=np.float64)
        block.data.foreach_get('co', out)
        return out

    # Relative keys mix as basis + sum(value * (key - its relative key)).
    delta = np.zeros(count * 3)
    baked = []
    for k in keys[1:]:
        if k.name in AGE_KEYS:
            if abs(k.value) > 1e-6:
                delta += k.value * (coords(k) - coords(k.relative_key))
            baked.append((k.name, round(k.value, 4)))
    for k in keys:
        k.data.foreach_set('co', coords(k) + delta)
    # Removing the last key does not copy the Basis into the mesh, so the vertices take it here.
    obj.data.vertices.foreach_set('co', coords(basis))
    for name, _ in baked:
        obj.shape_key_remove(keys[name])
    if len(obj.data.shape_keys.key_blocks) == 1:
        obj.shape_key_remove(obj.data.shape_keys.key_blocks[0])
    left = [k.name for k in obj.data.shape_keys.key_blocks[1:]] if obj.data.shape_keys else []
    notes.append(f'{obj.name}: baked {baked}; expressions {left}')


def evaluated_coords(obj, only):
    """Vertex positions with only the given modifiers enabled."""
    saved = [(m, m.show_viewport) for m in obj.modifiers]
    for m, _ in saved:
        m.show_viewport = m in only
    depsgraph = bpy.context.evaluated_depsgraph_get()
    mesh = obj.evaluated_get(depsgraph).to_mesh()
    out = np.empty(len(mesh.vertices) * 3)
    mesh.vertices.foreach_get('co', out)
    obj.evaluated_get(depsgraph).to_mesh_clear()
    for m, shown in saved:
        m.show_viewport = shown
    return out


def copy_key_animation(source, target):
    animation = source.shape_keys.animation_data if source and source.shape_keys else None
    if animation and animation.action and target.shape_keys:
        target.shape_keys.animation_data_create()
        target.shape_keys.animation_data.action = animation.action
        target.shape_keys.animation_data.action_slot = animation.action_slot


def apply_mirror(obj):
    mirrors = [m for m in obj.modifiers if m.type == 'MIRROR']
    if not mirrors:
        return
    assert obj.modifiers[0] in mirrors, 'Mirror must come first'
    if obj.data.users > 1:
        obj.data = obj.data.copy()
    keys = obj.data.shape_keys.key_blocks if obj.data.shape_keys else []
    obj.show_only_shape_key = True
    shapes = []
    for i, k in enumerate(keys):
        obj.active_shape_key_index = i
        shapes.append((k.name, k.value, evaluated_coords(obj, mirrors)))
    obj.show_only_shape_key = False
    obj.active_shape_key_index = 0
    for m in obj.modifiers:
        m.show_viewport = m in mirrors
    mirrored = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    for m in obj.modifiers:
        m.show_viewport = True
    old = obj.data
    obj.data = mirrored
    for m in mirrors:
        obj.modifiers.remove(m)
    for name, value, positions in shapes:
        assert len(positions) == len(mirrored.vertices) * 3, f'{obj.name}: mirror merges differently in {name}'
        key = obj.shape_key_add(name=name, from_mix=False)
        key.data.foreach_set('co', positions)
        # A new key comes in at 1, and the action drives only some keys: "hey" would wear every expression.
        key.value = value
    # The mirrored mesh is the evaluated mix of the keys at this frame (HEY's beak is closed then), and glTF takes
    # its base from the vertices: every expression would open a closed beak. The vertices take the Basis.
    if shapes:
        mirrored.vertices.foreach_set('co', shapes[0][2])
        mirrored.update()
    copy_key_animation(old, mirrored)


def keep_material(mesh, index):
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index != index], context='FACES')
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
    for f in bm.faces:
        f.material_index = 0
    bm.to_mesh(mesh)
    bm.free()
    mesh.update()


def split_materials(obj, collection, part_slots):
    """One material per mesh: the first used material stays on `obj`, each other becomes a new object."""
    used = sorted({p.material_index for p in obj.data.polygons})
    materials = [s.material for s in obj.material_slots]
    parts = []
    for index in used[1:]:
        slot = part_slots[(obj.name, materials[index].name)]
        part = obj.copy()
        part.data = obj.data.copy()
        part.name = f'{obj.name}.{slot}'
        copy_key_animation(obj.data, part.data)
        keep_material(part.data, index)
        bpy.data.collections[collection].objects.link(part)
        part.parent = obj.parent
        part.parent_type, part.parent_bone = obj.parent_type, obj.parent_bone
        part.matrix_parent_inverse = obj.matrix_parent_inverse.copy()
        part.matrix_basis = obj.matrix_basis.copy()
        part.data.materials.clear()
        part.data.materials.append(materials[index])
        parts.append((part, slot))
    if len(used) > 1:
        keep_material(obj.data, used[0])
    keep = materials[used[0]] if used else next(m for m in materials if m)
    obj.data.materials.clear()
    obj.data.materials.append(keep)
    for p in obj.data.polygons:
        p.material_index = 0
    return parts


subdivision_levels = {}


def rig_hygiene(obj):
    for m in list(obj.modifiers):
        if m.type == 'ARMATURE' and (not m.object or not obj.vertex_groups):
            obj.modifiers.remove(m)
    arm = next((m.object for m in obj.modifiers if m.type == 'ARMATURE'), None)
    for group in list(obj.vertex_groups):
        bone = arm.data.bones.get(group.name) if arm else None
        if bone is None or not bone.use_deform:
            obj.vertex_groups.remove(group)
    # A constant local shear on the eyes is baked into the cage; children keep their space.
    if obj.name.startswith('eye.'):
        local = obj.matrix_parent_inverse @ obj.matrix_basis
        obj.data.transform(local, shape_keys=True)
        for child in obj.children:
            child.matrix_parent_inverse = local @ child.matrix_parent_inverse
        obj.matrix_parent_inverse = Matrix.Identity(4)
        obj.matrix_basis = Matrix.Identity(4)
    sub = next((m for m in obj.modifiers if m.type == 'SUBSURF'), None)
    if sub:
        assert sub.subdivision_type == 'CATMULL_CLARK'
        subdivision_levels[obj.name] = min(sub.render_levels, 3)
        sub.show_viewport = sub.show_render = False

# ================================================================ materials


def srgb_to_linear(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def linear_to_srgb(c):
    c = np.clip(c, 0, 1)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - 0.055)


def write_png(path, rgb, size):
    """Linear RGB (N, 3) in Blender's bottom-up pixel order -> 8-bit sRGB PNG."""
    pixels = (linear_to_srgb(rgb) * 255 + 0.5).astype(np.uint8).reshape(size, size, 3)[::-1]
    raw = b''.join(b'\0' + row.tobytes() for row in pixels)

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
    path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 2, 0, 0, 0))
                     + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))


class Graph:
    """Evaluates the small RGB/Mix/Math/Image graphs of these materials per texel."""

    def __init__(self, material):
        self.material = material
        self.cache = {}

    def socket(self, socket):
        if socket.is_linked:
            link = socket.links[0]
            return self.output(link.from_node, link.from_socket)
        value = socket.default_value
        return np.array(value[:], dtype=np.float64) if hasattr(value, '__len__') else float(value)

    def input(self, node, identifier):
        return self.socket(next(i for i in node.inputs if i.identifier == identifier and i.enabled))

    def output(self, node, socket):
        key = (node.name, socket.identifier)
        if key not in self.cache:
            self.cache[key] = self.evaluate(node, socket)
        return self.cache[key]

    def evaluate(self, node, socket):
        if node.type == 'RGB':
            return np.array(node.outputs[0].default_value[:], dtype=np.float64)
        if node.type == 'TEX_IMAGE':
            image = node.image
            assert tuple(image.size) == (TEXTURE_SIZE, TEXTURE_SIZE), f'{image.name}: expected {TEXTURE_SIZE} px'
            pixels = np.array(image.pixels[:], dtype=np.float64).reshape(-1, 4)
            if not image.is_float and image.colorspace_settings.name == 'sRGB':
                pixels[:, :3] = srgb_to_linear(pixels[:, :3])
            return pixels[:, 3] if socket.identifier == 'Alpha' else pixels
        if node.type == 'MATH':
            a, b = self.input(node, 'Value'), self.input(node, 'Value_001')
            result = {'MULTIPLY': lambda: a * b, 'DIVIDE': lambda: a / b, 'ADD': lambda: a + b,
                      'SUBTRACT': lambda: a - b}[node.operation]()
            return np.clip(result, 0, 1) if node.use_clamp else result
        if node.type == 'MIX':
            assert node.data_type == 'RGBA'
            f = self.input(node, 'Factor_Float')
            if node.clamp_factor:
                f = np.clip(f, 0, 1)
            a, b = self.input(node, 'A_Color'), self.input(node, 'B_Color')
            f = f[:, None] if isinstance(f, np.ndarray) else f
            blended = {'MIX': lambda: b, 'MULTIPLY': lambda: a * b,
                       'SCREEN': lambda: 1 - (1 - a) * (1 - b)}[node.blend_type]()
            result = a * (1 - f) + blended * f
            return np.clip(result, 0, 1) if node.clamp_result else result
        if node.type == 'AMBIENT_OCCLUSION':
            # Screen-space AO cannot be baked into a reusable texture; the surface is taken as open.
            return 1.0 if socket.identifier == 'AO' else self.input(node, 'Color')
        raise AssertionError(f'{self.material.name}: unsupported node {node.type}')


def principled(material):
    out = next(n for n in material.node_tree.nodes if n.type == 'OUTPUT_MATERIAL' and n.is_active_output)
    shader = out.inputs['Surface'].links[0].from_node
    assert shader.type == 'BSDF_PRINCIPLED', f'{material.name}: expected a Principled BSDF'
    return shader


baked_materials = {}
iors = {}


def bake_material(material):
    if material.name in baked_materials:
        return baked_materials[material.name]
    shader = principled(material)
    graph = Graph(material)
    base = np.asarray(graph.socket(shader.inputs['Base Color']), dtype=np.float64)
    emission = np.asarray(graph.socket(shader.inputs['Emission Color']), dtype=np.float64)
    strength = float(shader.inputs['Emission Strength'].default_value)
    result = bpy.data.materials.new('utyan_' + material.name)
    result.use_nodes = True
    nodes, links = result.node_tree.nodes, result.node_tree.links
    bsdf = nodes['Principled BSDF']
    for name in ('Metallic', 'Roughness', 'IOR'):
        bsdf.inputs[name].default_value = shader.inputs[name].default_value
    bsdf.inputs['Emission Strength'].default_value = strength
    stem = 'utyan_' + material.name.replace('.', '_')
    textures = {}

    def assign(value, socket, name):
        if value.ndim == 1:
            bsdf.inputs[socket].default_value = (*value[:3], 1)
            return
        key = value.tobytes()
        if key not in textures:
            path = WORK / f'{name}.png'
            write_png(path, value[:, :3], TEXTURE_SIZE)
            image = bpy.data.images.load(str(path), check_existing=False)
            image.colorspace_settings.name = 'sRGB'
            image.pack()
            texture = nodes.new('ShaderNodeTexImage')
            texture.image = image
            texture.interpolation = 'Linear'
            textures[key] = texture
        links.new(textures[key].outputs['Color'], bsdf.inputs[socket])

    assign(base, 'Base Color', stem)
    if strength > 0:
        assign(emission, 'Emission Color', stem + '_emission')
    baked_materials[material.name] = result
    iors[result.name] = shader.inputs['IOR'].default_value
    return result


def prepare(meshes, collection, slots, part_slots, frame):
    """Readies meshes for export; returns {object: slot} including split material parts."""
    slot_of = {obj: slots.get(obj.name) for obj in meshes}
    # Mirrors across another object depend on the pose: they are applied at the frame the export samples.
    scene.frame_set(frame)
    for obj in list(meshes):
        if not obj.data.uv_layers:
            # A texture needs coordinates: a mesh without them samples its material's color at one point.
            layer = obj.data.uv_layers.new()
            layer.data.foreach_set('uv', [0.5] * (2 * len(layer.data)))
            notes.append(f'{obj.name}: no UV map; it takes its material at one point')
        bake_age_keys(obj, frame)
        apply_mirror(obj)
        for part, slot in split_materials(obj, collection, part_slots):
            slot_of[part] = slot
    for obj in slot_of:
        rig_hygiene(obj)
        obj.data.materials[0] = bake_material(obj.data.materials[0])
    return slot_of

# ================================================================ render profile


def render_profile():
    lights = [o for o in bpy.data.collections[LIGHTS].all_objects if o.type == 'LIGHT']
    omitted = [o.name for o in lights if o.data.type != 'AREA']
    if omitted:
        notes.append('Unsupported non-area lights omitted: ' + ', '.join(omitted))
    lights = [o for o in lights if o.data.type == 'AREA']
    area = []
    for o in lights:
        assert o.data.shape == 'DISK'
        m = o.matrix_world
        area.append(dict(position=xyz(m.translation), axisU=xyz(m.to_3x3().col[0] * o.data.size / 2),
                         axisV=xyz(m.to_3x3().col[1] * o.data.size / 2), color=list(o.data.color), power=o.data.energy))

    def background(name):
        n = scene.world.node_tree.nodes[name]
        return [float(c * n.inputs['Strength'].default_value) for c in n.inputs['Color'].default_value[:3]]

    compositor = scene.compositing_node_group.nodes
    mask, ramp, mix = compositor['Box Mask'], compositor['Color Ramp'], compositor['Mix']
    profile = dict(version=1, areaLights=area, worldDiffuse=background('Background'),
                   worldSpecular=background('Background.001'), background=background('Background'),
                   exposure=scene.view_settings.exposure, gamma=scene.view_settings.gamma,
                   viewTransform=scene.view_settings.view_transform,
                   compositor=dict(enabled=True, ramp=[e.position for e in ramp.color_ramp.elements],
                                   tint=list(mix.inputs[7].default_value[:3]),
                                   position=list(mask.inputs['Position'].default_value),
                                   size=list(mask.inputs['Size'].default_value),
                                   rotation=mask.inputs['Rotation'].default_value))
    return profile, lights


def material_profile(obj, lights):
    bits = 0
    for i, light in enumerate(lights):
        receivers = light.light_linking.receiver_collection
        assert not receivers or all(x.light_linking.link_state == 'EXCLUDE' for x in receivers.collection_objects)
        if not receivers or obj.name not in receivers.all_objects:
            bits |= 1 << i
    return dict(version=1, lightMask=bits, outlineColor=[0, 0, 0], outlineWidth=0)

# ================================================================ glTF


def read_glb(path):
    raw = path.read_bytes()
    length = struct.unpack_from('<I', raw, 12)[0]
    doc = json.loads(raw[20:20 + length])
    offset = 20 + length
    binary = raw[offset + 8:offset + 8 + struct.unpack_from('<I', raw, offset)[0]] if offset + 8 <= len(raw) else b''
    return doc, binary


def export_raw(name, meshes, frames):
    selected = set(meshes + [scene.camera])
    for obj in list(selected):
        parent = obj.parent
        while parent:
            selected.add(parent)
            parent = parent.parent
        for m in obj.modifiers:
            if m.type == 'ARMATURE' and m.object:
                selected.add(m.object)
    bpy.ops.object.select_all(action='DESELECT')
    for obj in selected:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    scene.frame_start, scene.frame_end = frames
    scene.frame_set(frames[0])
    path = WORK / f'{name}.raw.glb'
    bpy.ops.export_scene.gltf(
        filepath=str(path), export_format='GLB', use_selection=True, use_active_scene=True, export_apply=False,
        export_animations=True, export_animation_mode='ACTIVE_ACTIONS', export_frame_range=True,
        export_force_sampling=True, export_anim_slide_to_zero=True, export_optimize_animation_size=False,
        export_skins=True, export_all_influences=True, export_morph=True, export_morph_normal=False,
        export_morph_animation=True, export_cameras=True, export_lights=False, export_image_format='AUTO')
    return read_glb(path)


class Document:
    """A raw export whose listed meshes are rewritten as GIFT_subdivision control cages."""

    def __init__(self, doc, binary, cage_meshes, frame, sample):
        self.doc, self.raw = doc, binary
        old = deepcopy(doc)
        self.data = bytearray()
        views, accessors, copied = [], [], {}

        def view(blob):
            self.data.extend(b'\0' * (-len(self.data) % 4))
            views.append(dict(buffer=0, byteOffset=len(self.data), byteLength=len(blob)))
            self.data.extend(blob)
            return len(views) - 1

        def accessor(values, kind, component=5126):
            width = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[kind]
            flat = [x for v in values for x in v] if width > 1 else values
            blob = struct.pack('<' + {5126: 'f', 5123: 'H', 5121: 'B'}[component] * len(flat), *flat)
            a = dict(bufferView=view(blob), componentType=component, count=len(values), type=kind)
            if kind == 'VEC3':
                a.update(min=[min(v[k] for v in values) for k in range(3)], max=[max(v[k] for v in values) for k in range(3)])
            accessors.append(a)
            return len(accessors) - 1

        def copy_accessor(i):
            if i not in copied:
                a = deepcopy(old['accessors'][i])
                v = old['bufferViews'][a['bufferView']]
                start = v.get('byteOffset', 0)
                a['bufferView'] = view(binary[start:start + v['byteLength']])
                accessors.append(a)
                copied[i] = len(accessors) - 1
            return copied[i]

        for animation in doc.get('animations', []):
            for sampler in animation['samplers']:
                sampler['input'] = copy_accessor(sampler['input'])
                sampler['output'] = copy_accessor(sampler['output'])
        for skin in doc.get('skins', []):
            skin['inverseBindMatrices'] = copy_accessor(skin['inverseBindMatrices'])
        for image in doc.get('images', []):
            v = old['bufferViews'][image['bufferView']]
            start = v.get('byteOffset', 0)
            image['bufferView'] = view(binary[start:start + v['byteLength']])

        worlds = self.node_worlds(old, binary, sample)
        scene.frame_set(frame)
        bpy.context.view_layer.update()
        self.geometry = []
        names = {o.name for o in cage_meshes}
        for index, node in enumerate(doc['nodes']):
            if 'mesh' not in node:
                continue
            target = doc['meshes'][node['mesh']]
            if node['name'] not in names:
                target['primitives'] = []  # only its animation is used
                continue
            obj = bpy.data.objects[node['name']]
            mesh = obj.data
            if 'skin' in node:
                # Blender's inverse-bind matrices include the armature's world transform at export time, so
                # skinned positions are in bind-world space.
                local = obj.matrix_world
            else:
                # A rigid mesh is written in the space of its node as glTF evaluates it. A parent chain with
                # non-uniform scale (the tuft's squash and stretch) has shear that the exporter's TRS cannot
                # hold, so its node transform differs from the object's; the cage absorbs the difference.
                world = Matrix([list(row) for row in worlds[index]])
                local = C.inverted() @ world.inverted() @ C @ obj.matrix_world
            keys = list(mesh.shape_keys.key_blocks) if mesh.shape_keys else []
            basis = keys[0].data if keys else mesh.vertices
            normal = local.to_3x3().inverted().transposed()
            attributes = dict(POSITION=accessor([xyz(local @ v.co) for v in basis], 'VEC3'),
                              NORMAL=accessor([xyz((normal @ v.normal).normalized()) for v in mesh.vertices], 'VEC3'))
            targets = [dict(POSITION=accessor([xyz(local.to_3x3() @ (v.co - basis[i].co)) for i, v in enumerate(k.data)], 'VEC3'))
                       for k in keys[1:]]
            level = subdivision_levels.get(obj.name, 0)
            ext = dict(version=1, level=level, scheme='catmullClark', boundary='edgeAndCorner',
                       uvInterpolation='boundaries', weights='varying')
            if 'skin' in node:
                joints = {doc['nodes'][ni]['name']: k for k, ni in enumerate(doc['skins'][node['skin']]['joints'])}
                weights = [[(joints[obj.vertex_groups[g.group].name], g.weight) for g in v.groups
                            if obj.vertex_groups[g.group].name in joints and g.weight > 0] for v in mesh.vertices]
                assert all(weights), f'{obj.name}: vertex without deform weights'
                sums = [sum(w for _, w in row) for row in weights]
                ext['weightSums'] = accessor(sums, 'SCALAR')
                weights = [[(k, w / sums[i]) for k, w in row] for i, row in enumerate(weights)]
                count = (max(map(len, weights)) + 3) // 4 * 4
                for row in weights:
                    row.extend([(0, 0)] * (count - len(row)))
                for k in range(0, count, 4):
                    attributes[f'JOINTS_{k // 4}'] = accessor([[i for i, w in row[k:k + 4]] for row in weights], 'VEC4', 5121)
                    attributes[f'WEIGHTS_{k // 4}'] = accessor([[w for i, w in row[k:k + 4]] for row in weights], 'VEC4')
            uv_values, uv_indices, uv_map = [], [], {}
            coarse = [(0, 0)] * len(mesh.vertices)
            for li, loop in enumerate(mesh.loops):
                uv = mesh.uv_layers.active.data[li].uv if mesh.uv_layers.active else (0, 0)
                key = (loop.vertex_index, float(uv[0]), float(1 - uv[1]))
                if key not in uv_map:
                    uv_map[key] = len(uv_values)
                    uv_values.append(key[1:])
                uv_indices.append(uv_map[key])
                coarse[loop.vertex_index] = key[1:]
            attributes['TEXCOORD_0'] = accessor(coarse, 'VEC2')
            ext.update(faceSizes=accessor([len(p.vertices) for p in mesh.polygons], 'SCALAR', 5123),
                       faceIndices=accessor([i for p in mesh.polygons for i in p.vertices], 'SCALAR', 5123),
                       uvValues=accessor(uv_values, 'VEC2'), uvIndices=accessor(uv_indices, 'SCALAR', 5123))
            triangles = [v for p in mesh.polygons for k in range(1, len(p.vertices) - 1)
                         for v in (p.vertices[0], p.vertices[k], p.vertices[k + 1])]
            assert len({p.get('material') for p in target['primitives']}) == 1, f'{obj.name}: one material per mesh'
            primitive = dict(attributes=attributes, indices=accessor(triangles, 'SCALAR', 5123),
                             material=target['primitives'][0]['material'])
            if level:
                primitive['extensions'] = {'GIFT_subdivision': ext}
            if targets:
                primitive['targets'] = targets
            target['primitives'] = [primitive]
            target.setdefault('extras', {})['targetNames'] = [k.name for k in keys[1:]]
            self.geometry.append(dict(name=obj.name, controlVertices=len(mesh.vertices), faces=len(mesh.polygons),
                                      level=level, morphs=[k.name for k in keys[1:]]))

        for material in doc.get('materials', []):
            ior = iors.get(material['name'], 1.5)
            if abs(ior - 1.5) > 1e-6:
                material.setdefault('extensions', {})['KHR_materials_ior'] = {'ior': ior}
        doc['accessors'], doc['bufferViews'], doc['buffers'] = accessors, views, [dict(byteLength=len(self.data))]
        self.binary = bytes(self.data)
        self.nodes = doc['nodes']
        self.by_name = {n['name']: i for i, n in enumerate(self.nodes)}
        self.parents = {c: i for i, n in enumerate(self.nodes) for c in n.get('children', [])}

    @staticmethod
    def node_worlds(doc, binary, sample):
        """World matrices of every node at animation sample `sample`, as a TRS renderer composes them."""
        trs = [{k: n.get(k, d) for k, d in (('translation', [0, 0, 0]), ('rotation', [0, 0, 0, 1]), ('scale', [1, 1, 1]))}
               for n in doc['nodes']]
        for a in doc.get('animations', []):
            for c in a['channels']:
                if c['target']['path'] in ('translation', 'rotation', 'scale'):
                    output = raw_accessor(doc, binary, a['samplers'][c['sampler']]['output'])
                    trs[c['target']['node']][c['target']['path']] = list(output[min(sample, len(output) - 1)])

        def local(i):
            x, y, z, w = trs[i]['rotation']
            r = np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                          [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                          [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
            m = np.eye(4)
            m[:3, :3] = r * np.array(trs[i]['scale'])
            m[:3, 3] = trs[i]['translation']
            return m

        parent = {c: i for i, n in enumerate(doc['nodes']) for c in n.get('children', [])}
        worlds = {}

        def world(i):
            if i not in worlds:
                worlds[i] = (world(parent[i]) if i in parent else np.eye(4)) @ local(i)
            return worlds[i]

        return [world(i) for i in range(len(doc['nodes']))]

    def values(self, index):
        return raw_accessor(self.doc, self.binary, index).tolist()

    def chain(self, start, stop=None):
        out = set()
        i = start
        while i is not None and i != stop:
            out.add(i)
            i = self.parents.get(i)
        return out

    def tracks(self, targets, morphs):
        """Animation of the nodes in `targets` ({node index: [ids]}), as clip tracks.

        Weight tracks keep only the morphs the target node has, by name, in its order.
        """
        out = []
        for a in self.doc.get('animations', []):
            for c in a['channels']:
                node, path = c['target']['node'], c['target']['path']
                if node not in targets:
                    continue
                sampler = a['samplers'][c['sampler']]
                assert sampler.get('interpolation', 'LINEAR') == 'LINEAR'
                times = [t[0] for t in self.values(sampler['input'])]
                rows = self.values(sampler['output'])
                if path == 'weights':
                    names = self.doc['meshes'][self.nodes[node]['mesh']]['extras']['targetNames']
                    rows = [x[0] for x in rows]
                    width = len(names)
                    rows = [rows[i * width:(i + 1) * width] for i in range(len(times))]
                for target in targets[node]:
                    if path == 'weights':
                        wanted = [m for m in morphs.get(target, []) if m in names]
                        if not wanted:
                            continue
                        out.append(dict(node=target, path=path, morphs=wanted, times=times,
                                        values=[[row[names.index(m)] for m in wanted] for row in rows]))
                    else:
                        out.append(dict(node=target, path=path, times=times, values=rows))
        return out


def raw_accessor(doc, binary, index):
    a = doc['accessors'][index]
    v = doc['bufferViews'][a['bufferView']]
    width = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}[a['type']]
    dtype = {5121: '<u1', 5123: '<u2', 5125: '<u4', 5126: '<f4'}[a['componentType']]
    start = v.get('byteOffset', 0) + a.get('byteOffset', 0)
    stride = v.get('byteStride')
    if stride:
        size = np.dtype(dtype).itemsize * width
        rows = [np.frombuffer(binary, dtype=dtype, count=width, offset=start + i * stride) for i in range(a['count'])]
        return np.array(rows).reshape(a['count'], width)
    return np.frombuffer(binary, dtype=dtype, count=a['count'] * width, offset=start).reshape(a['count'], width)


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()

# ================================================================ components


class Package:
    def __init__(self, source, kind, asset_id, **metadata):
        self.source = source
        self.data = {'asset': {'version': '2.0', 'generator': 'Utyan component exporter v1'},
                     'extras': {'giftAsset': {'version': 1, 'kind': kind, 'id': asset_id, **metadata}}}
        self.blob = bytearray()
        self.accessors, self.views = {}, {}

    def view(self, index):
        if index not in self.views:
            source = self.source.doc['bufferViews'][index]
            self.blob.extend(b'\0' * (-len(self.blob) % 4))
            copy = deepcopy(source)
            copy.update(buffer=0, byteOffset=len(self.blob))
            start = source.get('byteOffset', 0)
            self.blob.extend(self.source.binary[start:start + source['byteLength']])
            self.views[index] = len(self.data.setdefault('bufferViews', []))
            self.data['bufferViews'].append(copy)
        return self.views[index]

    def accessor(self, index):
        if index not in self.accessors:
            a = deepcopy(self.source.doc['accessors'][index])
            a['bufferView'] = self.view(a['bufferView'])
            self.accessors[index] = len(self.data.setdefault('accessors', []))
            self.data['accessors'].append(a)
        return self.accessors[index]

    def floats(self, rows, kind):
        flat = [float(x) for row in rows for x in row]
        self.blob.extend(b'\0' * (-len(self.blob) % 4))
        views = self.data.setdefault('bufferViews', [])
        views.append({'buffer': 0, 'byteOffset': len(self.blob), 'byteLength': len(flat) * 4})
        self.blob.extend(struct.pack('<' + 'f' * len(flat), *flat))
        a = {'bufferView': len(views) - 1, 'componentType': 5126, 'count': len(rows), 'type': kind}
        if kind == 'SCALAR':
            a.update(min=[min(flat)], max=[max(flat)])
        accessors = self.data.setdefault('accessors', [])
        accessors.append(a)
        return len(accessors) - 1

    def mesh(self, index, slot):
        m = deepcopy(self.source.doc['meshes'][index])
        for p in m['primitives']:
            p.pop('material', None)
            p['extras'] = {'giftSlot': slot}
            p['attributes'] = {k: self.accessor(v) for k, v in p['attributes'].items()}
            p['indices'] = self.accessor(p['indices'])
            for target in p.get('targets', []):
                for key in target:
                    target[key] = self.accessor(target[key])
            for key, value in p.get('extensions', {}).get('GIFT_subdivision', {}).items():
                if key in ('weightSums', 'faceSizes', 'faceIndices', 'uvValues', 'uvIndices'):
                    p['extensions']['GIFT_subdivision'][key] = self.accessor(value)
            if 'extensions' in p:
                self.data['extensionsUsed'] = self.data['extensionsRequired'] = ['GIFT_subdivision']
        self.data.setdefault('meshes', []).append(m)
        return len(self.data['meshes']) - 1

    def write(self, name):
        if self.blob:
            self.data['buffers'] = [{'byteLength': len(self.blob)}]
        encoded = json.dumps(self.data, separators=(',', ':'), ensure_ascii=True).encode()
        encoded += b' ' * (-len(encoded) % 4)
        body = struct.pack('<II', len(encoded), 0x4E4F534A) + encoded
        if self.blob:
            self.blob.extend(b'\0' * (-len(self.blob) % 4))
            body += struct.pack('<II', len(self.blob), 0x004E4942) + self.blob
        path = OUTPUT / name
        path.write_bytes(struct.pack('<III', 0x46546C67, 2, len(body) + 12) + body)
        written[name] = path.stat().st_size


def uv_contract(source, slots):
    layout = []
    for i, slot in slots.items():
        p = source.doc['meshes'][source.nodes[i]['mesh']]['primitives'][0]
        sub = p.get('extensions', {}).get('GIFT_subdivision')
        if sub:
            layout.append((slot, {k: source.values(sub[k]) for k in ('faceSizes', 'faceIndices', 'uvValues', 'uvIndices')}))
        else:
            layout.append((slot, {'uv': source.values(p['attributes']['TEXCOORD_0']), 'indices': source.values(p['indices'])}))
    return 'utyan.uv:' + digest(sorted(layout, key=lambda x: x[0]))


def material_set(source, slots, stem, uv, profiles):
    package = Package(source, 'materials', stem + '.v1')
    doc = source.doc
    images, textures, samplers = {}, {}, {}

    def texture(index):
        if index not in textures:
            t = deepcopy(doc['textures'][index])
            if t['source'] not in images:
                image = deepcopy(doc['images'][t['source']])
                image['bufferView'] = package.view(image['bufferView'])
                images[t['source']] = len(package.data.setdefault('images', []))
                package.data['images'].append(image)
            t['source'] = images[t['source']]
            if 'sampler' in t:
                if t['sampler'] not in samplers:
                    samplers[t['sampler']] = len(package.data.setdefault('samplers', []))
                    package.data['samplers'].append(deepcopy(doc['samplers'][t['sampler']]))
                t['sampler'] = samplers[t['sampler']]
            textures[index] = len(package.data.setdefault('textures', []))
            package.data['textures'].append(t)
        return textures[index]

    def remap(obj):
        if isinstance(obj, dict):
            for key, value in obj.items():
                if key.endswith('Texture') and isinstance(value, dict) and 'index' in value:
                    value['index'] = texture(value['index'])
                else:
                    remap(value)

    used, textured = set(), False
    for i, slot in slots.items():
        material = deepcopy(doc['materials'][doc['meshes'][source.nodes[i]['mesh']]['primitives'][0]['material']])
        remap(material)
        material.setdefault('extras', {})['giftSlot'] = slot
        material['extras']['giftMaterialProfile'] = profiles[source.nodes[i]['name']]
        textured |= bool(material.get('emissiveTexture') or material.get('pbrMetallicRoughness', {}).get('baseColorTexture'))
        used.update(material.get('extensions', {}))
        package.data.setdefault('materials', []).append(material)
    if textured:
        package.data['extras']['giftAsset']['uv'] = uv
    if used:
        package.data['extensionsUsed'] = sorted(used)
    package.write(stem + '.materials.glb')


def write_nodes(package, source, selected, names, slots, morph_ids):
    order = sorted(selected)
    mapping = {old: i for i, old in enumerate(order)}
    out = []
    for old in order:
        n = deepcopy(source.nodes[old])
        n['name'] = names[old]
        n['extras'] = {'giftNode': {'id': names[old], 'morphs': morph_ids.get(old, [])}}
        n['children'] = [mapping[c] for c in n.pop('children', []) if c in mapping]
        if not n['children']:
            n.pop('children')
        if old in slots:
            n['mesh'] = package.mesh(n['mesh'], slots[old])
        else:
            n.pop('mesh', None)
            n.pop('weights', None)
        n.pop('camera', None)
        out.append(n)
    package.data.update(nodes=out, scenes=[{'nodes': [mapping[i] for i in order if source.parents.get(i) not in mapping]}],
                        scene=0)
    return mapping


def write_clip(stem, rig, tracks):
    assert tracks, stem
    package = Package(None, 'animation', stem + '.v1', rig=rig)
    result = {'name': stem, 'samplers': [], 'channels': []}
    keys = set()
    for t in tracks:
        assert (t['node'], t['path']) not in keys, f'{stem}: duplicate {t["node"]} {t["path"]}'
        keys.add((t['node'], t['path']))
        kind = {'translation': 'VEC3', 'scale': 'VEC3', 'rotation': 'VEC4'}.get(t['path'], 'SCALAR')
        times = package.floats([[x] for x in t['times']], 'SCALAR')
        rows = [[x] for row in t['values'] for x in row] if kind == 'SCALAR' else t['values']
        output = package.floats(rows, kind)
        result['samplers'].append({'input': times, 'output': output, 'interpolation': 'LINEAR'})
        binding = {'version': 1, 'node': t['node']}
        if t['path'] == 'weights':
            binding['morphs'] = t['morphs']
        result['channels'].append({'sampler': len(result['samplers']) - 1, 'target': {'path': t['path']},
                                   'extensions': {'GIFT_animation_binding': binding}})
    package.data.update(animations=[result], extensionsUsed=['GIFT_animation_binding'],
                        extensionsRequired=['GIFT_animation_binding'])
    package.write(stem + '.animation.glb')
    clips[stem] = dict(duration=round(max(t['times'][-1] for t in tracks), 3), tracks=len(tracks))


def export_item(source, stem, socket, meshes, stop, local_rig, profiles):
    slots = {source.by_name[name]: (socket if k == 0 else f'{socket}.detail{k}') for k, name in enumerate(meshes)}
    selected = set()
    for i in slots:
        selected |= source.chain(i, stop)
    assert stop in {source.parents.get(i) for i in selected}, f'{stem} must hang off its socket node'
    names = {old: f'item/{stem}/{k}' for k, old in enumerate(sorted(selected))}
    uv = uv_contract(source, slots)
    item = Package(source, 'item', stem + '.v1', attachment=socket, uv=uv, localRig=local_rig)
    write_nodes(item, source, selected, names, slots, {})
    item.write(stem + '.item.glb')
    material_set(source, slots, stem + '_item', uv, profiles)
    return names


clips = {}

# ================================================================ thumbnails (from the scene as authored)

def render_thumbnail(name, shown):
    """A square, transparent picture of `shown`, framed to its bounds, lit by the scene's lights."""
    scene.frame_set(HEY_FRAMES[0])
    hidden = [o for o in bpy.data.objects if o.type in ('MESH', 'CURVE') and not o.hide_render and o not in shown]
    for o in hidden:
        o.hide_render = True
    depsgraph = bpy.context.evaluated_depsgraph_get()
    # A curve without a bevel or an extrusion is a path or a profile: it draws nothing and must not widen the frame.
    framed = [o for o in shown if o.type == 'MESH' or o.data.bevel_depth or o.data.bevel_object or o.data.extrude]
    points = [o.evaluated_get(depsgraph).matrix_world @ Vector(c) for o in framed for c in o.evaluated_get(depsgraph).bound_box]
    low = Vector([min(p[k] for p in points) for k in range(3)])
    high = Vector([max(p[k] for p in points) for k in range(3)])
    data = bpy.data.cameras.new('thumbnail')
    data.type = 'ORTHO'
    data.ortho_scale = max(high.x - low.x, high.z - low.z) * 1.08
    camera_object = bpy.data.objects.new('thumbnail', data)
    scene.collection.objects.link(camera_object)
    camera_object.location = (low + high) / 2 + Vector((0, -20, 0))
    camera_object.rotation_euler = (math.pi / 2, 0, 0)
    saved = (scene.camera, scene.render.resolution_x, scene.render.resolution_y, scene.render.film_transparent,
             scene.render.filepath)
    scene.camera = camera_object
    scene.render.resolution_x = scene.render.resolution_y = THUMBNAIL_SIZE
    scene.render.film_transparent = True
    scene.render.image_settings.media_type = 'IMAGE'
    scene.render.image_settings.file_format = 'PNG'
    scene.render.image_settings.color_mode = 'RGBA'
    scene.render.filepath = str(OUTPUT / name)
    bpy.ops.render.render(write_still=True)
    scene.camera, scene.render.resolution_x, scene.render.resolution_y, scene.render.film_transparent, \
        scene.render.filepath = saved
    bpy.data.objects.remove(camera_object)
    for o in hidden:
        o.hide_render = False
    written[name] = (OUTPUT / name).stat().st_size
    return name


def hair_members(spec):
    """A hairstyle's drawable objects: what hangs off its hair armature."""
    def descends(obj):
        while obj.parent:
            if obj.parent.name == spec['armature']:
                return True
            obj = obj.parent
        return False
    return [o for o in bpy.data.collections[spec['collection']].all_objects if o.type in ('MESH', 'CURVE') and descends(o)]


thumbnails = {}
for spec in FIGURES:
    isolate(spec.get('collection', HEY))
    shown = objects(list(spec.get('slots', SLOTS)) + list(spec.get('split', {})) + list(spec.get('rigid', {})))
    thumbnails[('figure', spec['id'])] = render_thumbnail(f'utyan_thumb_figure_{spec["id"]}.png', shown)
# A hairstyle is shown on the copy it is fitted to (moving curves between copies breaks them); a boy's without lashes.
for spec in HAIRS:
    if spec['id'] == 'tuft':
        isolate(HEY)
        shown = objects(list(SLOTS) + TUFT)
    else:
        isolate(spec['duck'], 'HAIR')
        figure = next(f for f in FIGURES if f.get('collection') == spec['duck'])
        body = [name for name, slot in figure['slots'].items() if not (spec['gender'] == 'boy' and slot.startswith('lash'))]
        shown = objects(body + list(figure.get('split', {}))) + hair_members(spec)
    thumbnails[('hair', spec['id'])] = render_thumbnail(f'utyan_thumb_hair_{spec["id"]}.png', shown)

# ================================================================ model and "hey" (DUCK_HEY)

isolate(HEY)
profile, lights = render_profile()
hey_meshes = objects(list(SLOTS) + TUFT)
slot_of = prepare(hey_meshes, HEY, SLOTS, PART_SLOTS, HEY_FRAMES[0])
profiles = {obj.name: material_profile(obj, lights) for obj in slot_of}
raw = export_raw('hey', list(slot_of), HEY_FRAMES)
hey = Document(*raw, cage_meshes=list(slot_of), frame=HEY_FRAMES[0], sample=0)

def build_model(source, slot_of, root_object, rig_object, body_object, stem, profiles):
    """Writes `stem`.model.glb and its materials from a prepared duck copy; returns its naming and rig."""
    slot_nodes = {source.by_name[obj.name]: slot for obj, slot in slot_of.items() if slot}
    morphs = {i: source.doc['meshes'][source.nodes[i]['mesh']]['extras']['targetNames'] for i in slot_nodes
              if source.doc['meshes'][source.nodes[i]['mesh']]['extras']['targetNames']}
    body = source.by_name[body_object]
    skin = source.nodes[body]['skin']
    joints = source.doc['skins'][skin]['joints']
    model_nodes = set(slot_nodes) | set(joints)
    for i in list(model_nodes):
        model_nodes |= source.chain(i)
    ids = {i: 'bone/' + source.nodes[i]['name'] for i in joints}
    ids[source.by_name[rig_object]] = 'rig'
    ids[source.by_name[root_object]] = 'root'
    ids.update({i: 'mesh/' + slot for i, slot in slot_nodes.items()})
    # Empties a mesh hangs from (an eyelash's pivot) get a stable name of their own.
    for k, i in enumerate(sorted(model_nodes - ids.keys())):
        assert 'mesh' not in source.nodes[i] and 'skin' not in source.nodes[i], source.nodes[i]['name']
        ids[i] = f'pivot/{k}'
    morph_ids = {ids[i]: m for i, m in morphs.items()}
    beak_bone = next(i for i in joints if source.nodes[i]['name'] == 'beak')

    # The rig contract names the skeleton and morph layout an animation must match.
    contract = {ids[i]: {'parent': ids.get(source.parents.get(i)), 'translation': source.nodes[i].get('translation', [0, 0, 0]),
                         'rotation': source.nodes[i].get('rotation', [0, 0, 0, 1]), 'scale': source.nodes[i].get('scale', [1, 1, 1]),
                         'morphs': morphs.get(i, [])}
                for i in model_nodes if ids[i] in ('root', 'rig') or ids[i].startswith('bone/') or i in morphs}
    rig = 'utyan.rig:' + digest(contract)
    uv = uv_contract(source, slot_nodes)
    model = Package(source, 'model', stem + '.v1', rig=rig, uv=uv,
                    sockets=[{'id': s, 'node': node, 'offset': IDENTITY} for s, node in SOCKETS])
    mapping = write_nodes(model, source, model_nodes, ids, slot_nodes, morphs)
    s = deepcopy(source.doc['skins'][skin])
    s['joints'] = [mapping[j] for j in s['joints']]
    s['inverseBindMatrices'] = model.accessor(s['inverseBindMatrices'])
    s.pop('skeleton', None)
    model.data['skins'] = [s]
    for n in model.data['nodes']:
        if 'skin' in n:
            n['skin'] = 0
    model.write(stem + '.model.glb')
    material_set(source, slot_nodes, stem, uv, profiles)
    rest = {ids[i]: {'translation': source.nodes[i].get('translation', [0, 0, 0]),
                     'rotation': source.nodes[i].get('rotation', [0, 0, 0, 1]),
                     'scale': source.nodes[i].get('scale', [1, 1, 1])} for i in model_nodes}
    return dict(ids=ids, morph_ids=morph_ids, model_nodes=model_nodes, joints=joints, rig=rig, beak_bone=beak_bone,
                rest=rest)


regular = build_model(hey, slot_of, ROOT_OBJECT, RIG_OBJECT, 'body.006', 'utyan', profiles)
ids, morph_ids, model_nodes, joints, rig, beak_bone = (regular[k] for k in ('ids', 'morph_ids', 'model_nodes', 'joints',
                                                                            'rig', 'beak_bone'))

hey_targets = {i: [ids[i]] for i in model_nodes}
hey_tracks = hey.tracks(hey_targets, morph_ids)
write_clip('utyan_hey', rig, hey_tracks)

tuft_names = export_item(hey, 'utyan_tuft', 'hair', TUFT, beak_bone, 'utyan.tuft.rig:v1', profiles)
tuft_tracks = [t for t in hey.tracks({i: [n] for i, n in tuft_names.items()}, {}) if t['path'] != 'weights']
write_clip('utyan_tuft_hey', 'utyan.tuft.rig:v1', tuft_tracks)

camera_node = deepcopy(next(n for n in hey.nodes if 'camera' in n))
camera = deepcopy(hey.doc['cameras'][camera_node['camera']])
camera_node['camera'] = 0
camera_node.pop('name', None)
camera.pop('name', None)
scene_package = Package(hey, 'scene', 'utyan_scene.v1')
scene_package.data.update(cameras=[camera], nodes=[camera_node], scenes=[{'nodes': [0]}], scene=0)
scene_package.data['extras']['giftRenderProfile'] = profile
scene_package.write('utyan.scene.glb')

# ================================================================ "idle": HEY before it waves

# The exporter skips actions whose keys lie outside the range, so the range runs to the end of the wave
# and only its first sample is kept.
raw = export_raw('idle', list(slot_of), (IDLE_FRAME, HEY_FRAMES[1]))
idle = Document(*raw, cage_meshes=[], frame=IDLE_FRAME, sample=0)
idle_targets = {idle.by_name[hey.nodes[i]['name']]: [ids[i]] for i in model_nodes if hey.nodes[i]['name'] in idle.by_name}
WING_BONES = {ids[i]: hey.nodes[i] for i in joints if hey.nodes[i]['name'] in ('klu.L', 'klu.R', 'hand.L', 'hand.R')}
assert len(WING_BONES) == 4
idle_tracks = []
for t in idle.tracks(idle_targets, morph_ids):
    value = t['values'][0]
    if t['node'] in ('root', 'rig') and t['path'] == 'rotation':
        value = [0, 0, 0, 1]  # before their first key these hold the wave's -10° sway; neutral faces the camera
    if t['node'] in WING_BONES and t['path'] in ('rotation', 'scale'):
        # HEY holds its right wing up all along, and its shoulders follow the head through a constraint the runtime
        # does not have. The wings rest at their bind pose, hanging along the body as in every other copy of the duck.
        value = WING_BONES[t['node']].get(t['path'], [0, 0, 0, 1] if t['path'] == 'rotation' else [1, 1, 1])
    if t['path'] == 'weights':
        # At rest the beak is closed, as HEY holds it; an expression on top scales this down and opens it.
        value = [1 if m == 'closed' and t['node'] in ('mesh/beak', 'mesh/beak.mouth') else 0 for m in t['morphs']]
    idle_tracks.append(dict(t, times=[0, 1 / FPS], values=[value, value]))
assert {('root', 'rotation'), ('bone/head', 'rotation'), ('bone/hand.R', 'rotation')} <= {(t['node'], t['path']) for t in idle_tracks}
write_clip('utyan_idle', rig, idle_tracks)

# ================================================================ "kiss" (DUCK_CHMOKE), retargeted

isolate(KISS)
hearts = objects(HEARTS)
heart_slots = prepare(hearts, KISS, {}, {}, KISS_FRAMES[0])
profiles.update({obj.name: material_profile(obj, lights) for obj in heart_slots})
kiss_rig = bpy.data.objects['hand.IK.L.017']
kiss_meshes = [o for o in bpy.data.collections[KISS].all_objects if o.type == 'MESH' and o.name in KISS_TARGETS] + hearts
raw = export_raw('kiss', kiss_meshes, KISS_FRAMES)
kiss = Document(*raw, cage_meshes=hearts, frame=KISS_FRAME_VISIBLE, sample=KISS_FRAME_VISIBLE - KISS_FRAMES[0])
kiss_targets = {}
for name, target in KISS_TARGETS.items():
    kiss_targets[kiss.by_name[name]] = target if isinstance(target, list) else [target]
for bone in kiss_rig.data.bones:
    if 'bone/' + bone.name in ids.values():
        kiss_targets[kiss.by_name[bone.name]] = ['bone/' + bone.name]
kiss_tracks = kiss.tracks(kiss_targets, morph_ids)
# The copy stands elsewhere in the scene: its root and rig keep HEY's placement, only their rotation moves.
# Its meshes keep their authored local transforms, which HEY bakes into the cage; only their morphs carry over.
kiss_tracks = [t for t in kiss_tracks if not (t['node'] in ('root', 'rig') and t['path'] in ('translation', 'scale'))
               and not (t['node'].startswith('mesh/') and t['path'] != 'weights')]
# Morphs and bones the kiss does not animate hold the neutral pose, so a cross-fade never keeps another clip's.
covered = {(t['node'], t['path']) for t in kiss_tracks}
duration = max(t['times'][-1] for t in kiss_tracks)
for t in idle_tracks:
    if (t['node'], t['path']) not in covered:
        kiss_tracks.append(dict(t, times=[0, duration], values=[t['values'][0]] * 2))
write_clip('utyan_kiss', rig, kiss_tracks)

root_node = kiss.by_name['NULL.009']
hearts_names = export_item(kiss, 'utyan_hearts', 'effect', HEARTS, root_node, 'utyan.hearts.rig:v1', profiles)
write_clip('utyan_hearts_kiss', 'utyan.hearts.rig:v1',
           [t for t in kiss.tracks({i: [n] for i, n in hearts_names.items()}, {}) if t['path'] != 'weights'])

# ================================================================ the other figures

def split_sides(obj, slots, collection, center_object, parents):
    """A mirrored mesh (with its mirror applied) cut into two objects by the side of its mirror center; each half
    hangs from `parents[slot]` (the eye of its side, for a lash) or from the mirror center."""
    center = bpy.data.objects[center_object].matrix_world.translation.x
    halves = []
    for slot, keep_left in zip(slots, (True, False)):
        part = obj.copy()
        part.data = obj.data.copy()
        part.name = f'{obj.name}.{slot}'
        copy_key_animation(obj.data, part.data)
        # The original's object animation moves it in its old parent's space; a half keeps still where it is.
        part.animation_data_clear()
        bpy.data.collections[collection].objects.link(part)
        world = obj.matrix_world.copy()
        # A half hangs from its side's part (a lash from its eye, as in the other copies) or the mirror center, and
        # is readied like the meshes `prepare` saw (an eye's local transform baked, its subdivision level noted).
        reparent(part, parents.get(slot, bpy.data.objects[center_object]))
        rig_hygiene(part)
        bm = bmesh.new()
        bm.from_mesh(part.data)
        drop = [v for v in bm.verts if ((world @ v.co).x > center) != (keep_left == LEFT_IS_PLUS_X)]
        bmesh.ops.delete(bm, geom=drop, context='VERTS')
        bm.to_mesh(part.data)
        bm.free()
        part.data.update()
        halves.append((part, slot))
    obj.hide_render = True
    return halves


def split_mirrored_wing(obj, collection, body, count):
    """Both wings from a wing mirrored across the body (the mirror first, so the copy is skinned by the mirrored
    vertex groups, as Blender deforms it): cut into the authored wing (its first `count` vertices; the mirror adds
    its copy after them, merging none) and the copy, each named by the side it is posed on. Not cut by side at rest:
    a wing that rests across the body (the muscular duck's, shoulder and pecs included) would lose its middle."""
    assert len(obj.data.vertices) == 2 * count, f'{obj.name}: the mirror merged vertices'
    halves = []
    for slot, keep_original in (('wings.R', True), ('wings.L', False)):
        part = obj.copy()
        part.data = obj.data.copy()
        part.name = f'{obj.name}.{slot}'
        copy_key_animation(obj.data, part.data)
        part.animation_data_clear()
        bpy.data.collections[collection].objects.link(part)
        reparent(part, obj.parent)
        rig_hygiene(part)
        bm = bmesh.new()
        bm.from_mesh(part.data)
        drop = [v for v in bm.verts if (v.index < count) != keep_original]
        bmesh.ops.delete(bm, geom=drop, context='VERTS')
        bm.to_mesh(part.data)
        bm.free()
        part.data.update()
        halves.append((part, slot))
    obj.hide_render = True
    center = bpy.data.objects[body].matrix_world.translation.x
    bpy.context.view_layer.update()
    depsgraph = bpy.context.evaluated_depsgraph_get()
    named = []
    for part, slot in halves:
        evaluated = part.evaluated_get(depsgraph)
        mesh = evaluated.to_mesh()
        x = sum((evaluated.matrix_world @ v.co).x for v in mesh.vertices) / len(mesh.vertices)
        evaluated.to_mesh_clear()
        slot = 'wings.L' if (x > center) == LEFT_IS_PLUS_X else 'wings.R'
        part.name = f'{obj.name}.{slot}'
        named.append((part, slot))
    assert sorted(slot for _, slot in named) == ['wings.L', 'wings.R'], f'{obj.name}: both halves pose on one side'
    return named


def skin_rigidly(obj, rig, bone, body):
    """A mesh that hangs off an object or a bone, skinned instead where it stands now: to `bone`, which must be at
    rest so that where it stands is where it binds, or with no bone to the weights of `body` (at rest, as the mesh
    hangs off it) blended from its nearest vertices, so it deforms as the surface under it. A mirror in it moves
    first, so the copy takes the mirrored groups (`hand.R` → `hand.L`)."""
    reparent(obj, rig)
    obj.vertex_groups.clear()
    if bone is None:
        names = [g.name for g in body.vertex_groups]
        for name in names:
            obj.vertex_groups.new(name=name)
        points = [body.matrix_world @ v.co for v in body.data.vertices]
        tree = KDTree(len(points))
        for i, point in enumerate(points):
            tree.insert(point, i)
        tree.balance()
        for v in obj.data.vertices:
            weights = {}
            near = tree.find_n(obj.matrix_world @ v.co, 4)
            total = sum(1.0 / max(d, 1e-4) for _, _, d in near)
            for _, i, d in near:
                for g in body.data.vertices[i].groups:
                    weights[g.group] = weights.get(g.group, 0.0) + g.weight / max(d, 1e-4) / total
            for group, weight in weights.items():
                if weight > 1e-3:
                    obj.vertex_groups[names[group]].add([v.index], weight, 'REPLACE')
    else:
        pose = rig.pose.bones[bone].matrix_basis
        assert all(abs(pose[i][j] - (1.0 if i == j else 0.0)) < 1e-4 for i in range(4) for j in range(4)), f'{bone} is posed'
        obj.vertex_groups.new(name=bone).add(range(len(obj.data.vertices)), 1.0, 'REPLACE')
        for side, other in (('.R', '.L'), ('.L', '.R')):
            if bone.endswith(side):
                obj.vertex_groups.new(name=bone[:-len(side)] + other)
    obj.modifiers.new('Armature', 'ARMATURE').object = rig
    mirrors = [i for i, m in enumerate(obj.modifiers) if m.type == 'MIRROR']
    if mirrors:
        obj.modifiers.move(mirrors[0], 0)


def drop_body_mirrors(meshes, body):
    """A wing mirrored across the body doubles the other wing, which the copy has as a mesh of its own."""
    for obj in meshes:
        for m in [m for m in obj.modifiers if m.type == 'MIRROR' and m.mirror_object and m.mirror_object.name == body]:
            obj.modifiers.remove(m)
            notes.append(f'{obj.name}: mirror across {body} dropped, the other wing is its own mesh')


def retarget(tracks, figure):
    """Clips made on the regular rig, for a figure: its nodes and morphs only, translations moved by its rest pose."""
    out = []
    for t in tracks:
        node = t['node']
        if node not in figure['rest']:
            continue
        if t['path'] == 'weights':
            have = figure['morph_ids'].get(node, [])
            keep = [k for k, m in enumerate(t['morphs']) if m in have]
            if keep:
                out.append(dict(t, morphs=[t['morphs'][k] for k in keep], values=[[row[k] for k in keep] for row in t['values']]))
            continue
        source, target = regular['rest'].get(node), figure['rest'][node]
        if source is None:
            continue
        if node in ('root', 'rig'):
            # The copies stand turned elsewhere in the scene; the regular duck's placement faces the camera.
            out.append(t)
        elif t['path'] == 'translation':
            delta = [b - a for a, b in zip(source['translation'], target['translation'])]
            out.append(dict(t, values=[[v + d for v, d in zip(row, delta)] for row in t['values']]))
        elif t['path'] == 'rotation':
            # The same turn away from the figure's own rest: q' = rest' * rest^-1 * q.
            quaternion = lambda v: Quaternion((v[3], v[0], v[1], v[2]))
            offset = quaternion(target['rotation']) @ quaternion(source['rotation']).inverted()
            rows = []
            for row in t['values']:
                q = offset @ quaternion(row)
                rows.append([q.x, q.y, q.z, q.w])
            out.append(dict(t, values=rows))
        elif all(abs(a - b) < 1e-4 for a, b in zip(source[t['path']], target[t['path']])):
            out.append(t)
        else:
            ratio = [b / a for a, b in zip(source['scale'], target['scale'])]
            out.append(dict(t, values=[[v * r for v, r in zip(row, ratio)] for row in t['values']]))
    return out


def centroid_x(obj):
    return sum((obj.matrix_world @ v.co).x for v in obj.data.vertices) / len(obj.data.vertices)


# Which side `.L` is on, as HEY's eyes say; a split mesh's halves are named the same way.
LEFT_IS_PLUS_X = centroid_x(bpy.data.objects['eye.L.014']) > centroid_x(bpy.data.objects['eye.R.021'])
manifest_figures = []
prepared_figures = {}
for spec in FIGURES:
    stem = 'utyan' if spec['id'] == 'regular' else f'utyan_{spec["id"]}'
    manifest_figures.append(dict(id=spec['id'], gender=spec['gender'], name=spec['name'], model=stem + '.model.glb',
                                 materials=stem + '.materials.glb',
                                 clips={k: stem + k[len('utyan'):] for k in ('utyan_idle', 'utyan_hey', 'utyan_kiss')}))
# A figure made from another's prepared meshes (`reuse`) comes after it: preparing changes the meshes in place.
for spec in sorted(FIGURES, key=lambda f: 'reuse' in f):
    stem = 'utyan' if spec['id'] == 'regular' else f'utyan_{spec["id"]}'
    clip_stems = {'utyan_idle': stem + '_idle', 'utyan_hey': stem + '_hey', 'utyan_kiss': stem + '_kiss'}
    if spec['id'] == 'regular':
        continue
    isolate(spec['collection'])
    if 'reuse' in spec:
        figure_slot_of = {obj: slot for obj, slot in prepared_figures[spec['reuse']].items() if slot not in spec['without']}
        for obj in prepared_figures[spec['reuse']]:
            obj.hide_render = obj not in figure_slot_of
        figure_profiles = {obj.name: material_profile(obj, lights) for obj in figure_slot_of}
        raw = export_raw(spec['id'], list(figure_slot_of), HEY_FRAMES)
        source = Document(*raw, cage_meshes=list(figure_slot_of), frame=HEY_FRAMES[0], sample=0)
        figure = build_model(source, figure_slot_of, spec['root'], spec['rig'], spec['body'], stem, figure_profiles)
        figure['id'] = spec['id']
        for key, tracks in (('utyan_idle', idle_tracks), ('utyan_hey', hey_tracks), ('utyan_kiss', kiss_tracks)):
            write_clip(clip_stems[key], figure['rig'], retarget(tracks, figure))
        continue
    slots, wing = spec['slots'], spec.get('mirrored_wing')
    if wing:
        # The copy's left wing is its right one mirrored across the body; its own left wing hides inside the body.
        slots = {name: slot for name, slot in slots.items() if slot not in ('wings.L', 'wings.R')}
        mirror = bpy.data.objects[wing].modifiers
        mirror.move(next(i for i, m in enumerate(mirror) if m.type == 'MIRROR'), 0)
        mirror[0].use_mirror_merge = False
        wing_vertices = len(bpy.data.objects[wing].data.vertices)
    rigid = spec.get('rigid', {})
    if rigid:
        scene.frame_set(HEY_FRAMES[0])
        bpy.context.view_layer.update()
        for name, (slot, bone) in rigid.items():
            skin_rigidly(bpy.data.objects[name], bpy.data.objects[spec['rig']], bone, bpy.data.objects[spec['body']])
        slots = {**slots, **{name: slot for name, (slot, _) in rigid.items()}}
    meshes = objects(list(slots) + list(spec.get('split', {})) + ([wing] if wing else []))
    drop_body_mirrors([obj for obj in meshes if obj.name != wing and obj.name not in rigid], spec['body'])
    figure_slot_of = prepare(meshes, spec['collection'],
                             {**slots, **{k: None for k in list(spec.get('split', {})) + ([wing] if wing else [])}},
                             spec['parts'], HEY_FRAMES[0])
    if wing:
        del figure_slot_of[bpy.data.objects[wing]]
        for part, slot in split_mirrored_wing(bpy.data.objects[wing], spec['collection'], spec['body'], wing_vertices):
            figure_slot_of[part] = slot
    split_parts = {}
    for name, sides in spec.get('split', {}).items():
        obj = bpy.data.objects[name]
        del figure_slot_of[obj]
        beak = next(name for name, slot in spec['slots'].items() if slot == 'beak')
        eyes = {slot.replace('eye', 'lash'): part for slot, part in split_parts.items() if slot.startswith('eye')}
        for part, slot in split_sides(obj, sides, spec['collection'], beak, eyes):
            figure_slot_of[part] = slot
            split_parts[slot] = part
    prepared_figures[spec['id']] = dict(figure_slot_of)
    figure_profiles = {obj.name: material_profile(obj, lights) for obj in figure_slot_of}
    raw = export_raw(spec['id'], list(figure_slot_of), HEY_FRAMES)
    source = Document(*raw, cage_meshes=list(figure_slot_of), frame=HEY_FRAMES[0], sample=0)
    figure = build_model(source, figure_slot_of, spec['root'], spec['rig'], spec['body'], stem, figure_profiles)
    figure['id'] = spec['id']
    for key, tracks in (('utyan_idle', idle_tracks), ('utyan_hey', hey_tracks), ('utyan_kiss', kiss_tracks)):
        write_clip(clip_stems[key], figure['rig'], retarget(tracks, figure))

# ================================================================ hairstyles

def curve_to_mesh(obj, collection):
    """A curve's evaluated geometry as a mesh object in its place; its children hang from the mesh."""
    mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    result = bpy.data.objects.new(obj.name + '.mesh', mesh)
    bpy.data.collections[collection].objects.link(result)
    result.parent, result.parent_type, result.parent_bone = obj.parent, obj.parent_type, obj.parent_bone
    result.matrix_parent_inverse = obj.matrix_parent_inverse.copy()
    result.matrix_basis = obj.matrix_basis.copy()
    for child in list(obj.children):
        reparent(child, result)
    obj.hide_render = True
    return result


manifest_hairs = [dict(id='tuft', gender='boy', name='Tuft', item='utyan_tuft.item.glb',
                       materials='utyan_tuft_item.materials.glb', clips={'utyan_hey': 'utyan_tuft_hey'})]
for spec in HAIRS[1:]:
    isolate(spec['duck'], 'HAIR')
    members = hair_members(spec)
    # Parents before children, so a converted curve's children follow it.
    members.sort(key=lambda o: sum(1 for _ in iter(lambda c=[o]: (c.__setitem__(0, c[0].parent) or c[0]), None)))
    meshes = []
    for obj in members:
        if obj.type == 'CURVE':
            if not obj.data.bevel_depth and not obj.data.bevel_object and not obj.data.extrude:
                continue  # a path or a profile, no surface of its own
            obj = curve_to_mesh(obj, spec['collection'])
            if not obj.data.polygons:
                continue  # its bevel makes no surface; the empty mesh stays as a pivot for its children
            notes.append(f'{spec["id"]}: curve {obj.name} converted to a mesh')
        meshes.append(obj)
    parts = {}
    for obj in meshes:
        used = sorted({poly.material_index for poly in obj.data.polygons})
        for k, index in enumerate(used[1:]):
            parts[(obj.name, obj.material_slots[index].material.name)] = f'part{k}'
    hair_slot_of = prepare(meshes, spec['collection'], {}, parts, HEY_FRAMES[0])
    hair_profiles = {obj.name: material_profile(obj, lights) for obj in hair_slot_of}
    raw = export_raw('hair_' + spec['id'], list(hair_slot_of), HEY_FRAMES)
    source = Document(*raw, cage_meshes=list(hair_slot_of), frame=HEY_FRAMES[0], sample=0)
    stop = source.parents[source.by_name[spec['armature']]]
    stem = f'utyan_hair_{spec["id"]}'
    export_item(source, stem, 'hair', [obj.name for obj in hair_slot_of], stop, f'utyan.hair.{spec["id"]}.rig:v1',
                hair_profiles)
    manifest_hairs.append(dict(id=spec['id'], gender=spec['gender'], name=spec['name'], item=stem + '.item.glb',
                               materials=stem + '_item.materials.glb', clips={}))

for entry in manifest_figures:
    entry['thumbnail'] = thumbnails[('figure', entry['id'])]
for entry in manifest_hairs:
    entry['thumbnail'] = thumbnails[('hair', entry['id'])]
looks = {'version': 1, 'default': {'figure': 'regular', 'hair': 'tuft'}, 'figures': manifest_figures,
         'hairs': manifest_hairs}
(OUTPUT / 'utyan_looks.json').write_text(json.dumps(looks, indent=2) + '\n')
written['utyan_looks.json'] = (OUTPUT / 'utyan_looks.json').stat().st_size

assert hashlib.sha256(SOURCE.read_bytes()).hexdigest() == source_digest, 'The source document changed'
report = dict(source=SOURCE.name, sourceSha256=source_digest, rig=rig, files=written, clips=clips,
              morphs=morph_ids, geometry=hey.geometry + kiss.geometry, notes=notes)
(WORK / 'report.json').write_text(json.dumps(report, indent=2) + '\n')
print('UTYAN_EXPORT ' + json.dumps(report, indent=2))
