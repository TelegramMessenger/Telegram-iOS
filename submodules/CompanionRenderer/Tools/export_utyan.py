"""Export the Utyan companion from the animator's emotions file into renderer components.

Run headless; the source document is never saved:

    Blender -b --disable-autoexec utyan_animations8.blend --python export_utyan.py -- OUTPUT_DIR

The file holds several copies of the duck, each with its own rig and a baked timeline. This takes the
`DUCK_HEY` copy and writes, into OUTPUT_DIR:

    utyan.model.glb             body, wings, beak (one slot per authored material), eyes; sockets on bone/beak
    utyan.materials.glb         materials for every model slot
    utyan_hey.animation.glb     the "hey" loop (frames CLIP_START...CLIP_END)
    utyan_tuft.item.glb         the default tuft, for the `hair` socket, and its materials
    utyan_tuft_hey.animation.glb  the tuft's bounce during "hey" (an item clip)
    utyan.scene.glb             camera and render profile (area lights, world, compositor)

Shape keys that stay constant during the clip (the aging demo of frames 20...140) are baked into the
mesh at their clip value. Shader graphs are baked to one 256 px texture per material, ambient occlusion
taken as 1. Meshes keep their control cage behind the private GIFT_subdivision extension.
"""
from copy import deepcopy
from pathlib import Path
import bpy, bmesh, hashlib, json, math, struct, sys, tempfile, zlib
import numpy as np
from mathutils import Matrix

SCENE = 'duck_emotions'
COLLECTION = 'DUCK_HEY'
LIGHTS = 'lights_3d.001'
CLIP_START, CLIP_END = 160, 250
# Authored object -> stable slot. Blender suffixes never reach the runtime.
SLOTS = {'body.006': 'body', 'wing.L.001': 'wings.L', 'wing.R.002': 'wings.R',
         'beak_hey_3d.017': 'beak', 'eye.L.014': 'eye.L', 'eye.R.021': 'eye.R'}
# Extra material parts split off a multi-material mesh: (object, material) -> slot.
PART_SLOTS = {('beak_hey_3d.017', 'darkred'): 'beak.mouth', ('beak_hey_3d.017', 'white'): 'beak.teeth'}
ROOT_OBJECT, RIG_OBJECT = 'NULL.001', 'hand.IK.L.002'
TUFT = ['hair2.006', 'hair3.003']
SOCKETS = ('headwear', 'ears', 'brows', 'face', 'hair')
IDENTITY = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
TEXTURE_SIZE = 256

OUTPUT = Path(sys.argv[sys.argv.index('--') + 1]).resolve()
OUTPUT.mkdir(parents=True, exist_ok=True)
# Intermediates (raw glTF, baked PNGs, report) stay out of OUTPUT, which is bundled as is.
WORK = Path(tempfile.mkdtemp(prefix='utyan-export-'))
SOURCE = Path(bpy.data.filepath)
source_digest = hashlib.sha256(SOURCE.read_bytes()).hexdigest()
notes = []

# ---------------------------------------------------------------- scene

scene = bpy.data.scenes[SCENE]
bpy.context.window.scene = scene


def enable(layer, on):
    layer.exclude = not on
    layer.hide_viewport = False
    for child in layer.children:
        enable(child, on)


for layer in bpy.context.view_layer.layer_collection.children:
    enable(layer, layer.name in (COLLECTION, LIGHTS))
scene.frame_start, scene.frame_end = CLIP_START, CLIP_END
scene.frame_set(CLIP_START)
bpy.context.view_layer.update()

members = list(bpy.data.collections[COLLECTION].all_objects)
meshes = [bpy.data.objects[name] for name in list(SLOTS) + TUFT]
assert all(o in members for o in meshes), 'Authored object names changed'

# ---------------------------------------------------------------- shape keys


def key_ranges(obj):
    """Min/max of every shape key value over the clip, as the animation system evaluates it."""
    keys = obj.data.shape_keys.key_blocks
    ranges = {k.name: [math.inf, -math.inf] for k in keys[1:]}
    for frame in range(CLIP_START, CLIP_END + 1):
        scene.frame_set(frame)
        for k in keys[1:]:
            r = ranges[k.name]
            r[0] = min(r[0], k.value)
            r[1] = max(r[1], k.value)
    scene.frame_set(CLIP_START)
    return ranges


for obj in meshes:
    if not obj.data.shape_keys:
        continue
    obj.data = obj.data.copy()
    ranges = key_ranges(obj)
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
        low, high = ranges[k.name]
        if high - low < 1e-4:
            if abs(low) > 1e-6:
                delta += low * (coords(k) - coords(k.relative_key))
            baked.append((k.name, round(low, 4)))
    for k in keys:
        k.data.foreach_set('co', coords(k) + delta)
    # Removing the last key does not copy the Basis into the mesh, so the vertices take it here.
    obj.data.vertices.foreach_set('co', coords(basis))
    for name, _ in baked:
        obj.shape_key_remove(keys[name])
    if len(obj.data.shape_keys.key_blocks) == 1:
        obj.shape_key_remove(obj.data.shape_keys.key_blocks[0])
    left = [k.name for k in obj.data.shape_keys.key_blocks[1:]] if obj.data.shape_keys else []
    notes.append(f'{obj.name}: baked {baked}; animated {left}')

# ---------------------------------------------------------------- mirror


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


for obj in meshes:
    mirrors = [m for m in obj.modifiers if m.type == 'MIRROR']
    if not mirrors:
        continue
    assert obj.modifiers[0] in mirrors, 'Mirror must come first'
    keys = obj.data.shape_keys.key_blocks if obj.data.shape_keys else []
    obj.show_only_shape_key = True
    shapes = []
    for i, k in enumerate(keys):
        obj.active_shape_key_index = i
        shapes.append((k.name, evaluated_coords(obj, mirrors)))
    obj.show_only_shape_key = False
    obj.active_shape_key_index = 0
    for m in obj.modifiers:
        m.show_viewport = m in mirrors
    depsgraph = bpy.context.evaluated_depsgraph_get()
    mirrored = bpy.data.meshes.new_from_object(obj.evaluated_get(depsgraph))
    for m in obj.modifiers:
        m.show_viewport = True
    old = obj.data
    animation = old.shape_keys.animation_data if old.shape_keys else None
    action = animation.action if animation else None
    slot = animation.action_slot if animation else None
    obj.data = mirrored
    for m in mirrors:
        obj.modifiers.remove(m)
    for name, positions in shapes:
        assert len(positions) == len(mirrored.vertices) * 3, f'{obj.name}: mirror merges differently in {name}'
        block = obj.shape_key_add(name=name, from_mix=False)
        block.data.foreach_set('co', positions)
    if shapes:
        mirrored.shape_keys.key_blocks[0].data.foreach_set('co', shapes[0][1])
        if action:
            mirrored.shape_keys.animation_data_create()
            mirrored.shape_keys.animation_data.action = action
            mirrored.shape_keys.animation_data.action_slot = slot

# ---------------------------------------------------------------- one material per mesh


def copy_key_animation(source, target):
    animation = source.shape_keys.animation_data if source.shape_keys else None
    if animation and animation.action and target.shape_keys:
        target.shape_keys.animation_data_create()
        target.shape_keys.animation_data.action = animation.action
        target.shape_keys.animation_data.action_slot = animation.action_slot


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


slot_of = {bpy.data.objects[name]: slot for name, slot in SLOTS.items()}
for obj in list(meshes):
    used = sorted({p.material_index for p in obj.data.polygons})
    materials = [s.material for s in obj.material_slots]
    if len(used) <= 1:
        continue
    for index in used[1:]:
        slot = PART_SLOTS[(obj.name, materials[index].name)]
        part = obj.copy()
        part.data = obj.data.copy()
        part.name = f'{obj.name}.{slot}'
        copy_key_animation(obj.data, part.data)
        keep_material(part.data, index)
        bpy.data.collections[COLLECTION].objects.link(part)
        part.parent = obj.parent
        part.parent_type, part.parent_bone = obj.parent_type, obj.parent_bone
        part.matrix_parent_inverse = obj.matrix_parent_inverse.copy()
        part.matrix_basis = obj.matrix_basis.copy()
        part.data.materials.clear()
        part.data.materials.append(materials[index])
        slot_of[part] = slot
        meshes.append(part)
    shared = obj.data.shape_keys
    keep_material(obj.data, used[0])
    keep = materials[used[0]]
    obj.data.materials.clear()
    obj.data.materials.append(keep)
for obj in meshes:
    if len(obj.data.materials) > 1:
        keep = next(m for m in obj.data.materials if m)
        obj.data.materials.clear()
        obj.data.materials.append(keep)
    for p in obj.data.polygons:
        p.material_index = 0

# ---------------------------------------------------------------- rig hygiene

for obj in meshes:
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

subdivision_levels = {}
for obj in meshes:
    sub = next((m for m in obj.modifiers if m.type == 'SUBSURF'), None)
    if sub:
        assert sub.subdivision_type == 'CATMULL_CLARK'
        subdivision_levels[obj.name] = min(sub.render_levels, 3)
        sub.show_viewport = sub.show_render = False

# ---------------------------------------------------------------- materials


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
        self.textured = False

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
            self.textured = True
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


def texel_rgb(value):
    value = np.asarray(value, dtype=np.float64)
    if value.ndim == 1:
        value = np.tile(value, (TEXTURE_SIZE * TEXTURE_SIZE, 1))
    return value[:, :3]


baked_materials = {}


def bake_material(material):
    if material.name in baked_materials:
        return baked_materials[material.name]
    shader = principled(material)
    graph = Graph(material)
    base = graph.socket(shader.inputs['Base Color'])
    emission = graph.socket(shader.inputs['Emission Color'])
    strength = float(shader.inputs['Emission Strength'].default_value)
    result = bpy.data.materials.new('utyan_' + material.name)
    result.use_nodes = True
    nodes, links = result.node_tree.nodes, result.node_tree.links
    bsdf = nodes['Principled BSDF']
    for name in ('Metallic', 'Roughness', 'IOR'):
        bsdf.inputs[name].default_value = shader.inputs[name].default_value
    bsdf.inputs['Emission Strength'].default_value = strength

    def assign(value, socket, stem):
        value = np.asarray(value, dtype=np.float64)
        if value.ndim == 1:
            bsdf.inputs[socket].default_value = (*value[:3], 1)
            return
        path = WORK / f'{stem}.png'
        write_png(path, texel_rgb(value), TEXTURE_SIZE)
        image = bpy.data.images.load(str(path), check_existing=False)
        image.colorspace_settings.name = 'sRGB'
        image.pack()
        texture = nodes.new('ShaderNodeTexImage')
        texture.image = image
        texture.interpolation = 'Linear'
        links.new(texture.outputs['Color'], bsdf.inputs[socket])

    stem = 'utyan_' + material.name.replace('.', '_')
    assign(base, 'Base Color', stem)
    if strength > 0:
        same = np.asarray(emission).shape == np.asarray(base).shape and np.allclose(emission, base)
        if same and np.asarray(base).ndim > 1:
            image_node = next(n for n in nodes if n.type == 'TEX_IMAGE')
            links.new(image_node.outputs['Color'], bsdf.inputs['Emission Color'])
        else:
            assign(emission, 'Emission Color', stem + '_emission')
    baked_materials[material.name] = (result, shader.inputs['IOR'].default_value)
    return baked_materials[material.name]


iors = {}
for obj in meshes:
    material, ior = bake_material(obj.data.materials[0])
    obj.data.materials[0] = material
    iors[material.name] = ior

# ---------------------------------------------------------------- lights and render profile

C = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))


def xyz(v):
    return list(C.to_3x3() @ v)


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

material_profiles = {}
for obj in meshes:
    material = obj.data.materials[0]
    mask_bits = 0
    for i, light in enumerate(lights):
        receivers = light.light_linking.receiver_collection
        assert not receivers or all(x.light_linking.link_state == 'EXCLUDE' for x in receivers.collection_objects)
        if not receivers or obj.name not in receivers.all_objects:
            mask_bits |= 1 << i
    material_profiles[material.name] = dict(version=1, lightMask=mask_bits, outlineColor=[0, 0, 0], outlineWidth=0)

# ---------------------------------------------------------------- glTF export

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
scene.frame_set(CLIP_START)
raw_path = WORK / 'utyan.raw.glb'
bpy.ops.export_scene.gltf(
    filepath=str(raw_path), export_format='GLB', use_selection=True, use_active_scene=True, export_apply=False,
    export_animations=True, export_animation_mode='ACTIVE_ACTIONS', export_frame_range=True,
    export_force_sampling=True, export_anim_slide_to_zero=True, export_optimize_animation_size=False,
    export_skins=True, export_all_influences=True, export_morph=True, export_morph_normal=False,
    export_morph_animation=True, export_cameras=True, export_lights=False, export_image_format='AUTO')
scene.frame_set(CLIP_START)
bpy.context.view_layer.update()

# ---------------------------------------------------------------- GIFT_subdivision rewrite


def read_glb(path):
    raw = path.read_bytes()
    length = struct.unpack_from('<I', raw, 12)[0]
    doc = json.loads(raw[20:20 + length])
    offset = 20 + length
    binary = raw[offset + 8:offset + 8 + struct.unpack_from('<I', raw, offset)[0]] if offset + 8 <= len(raw) else b''
    return doc, binary


doc, binary = read_glb(raw_path)
old = deepcopy(doc)
data = bytearray()
views, accessors, copied = [], [], {}


def view(blob):
    data.extend(b'\0' * (-len(data) % 4))
    views.append(dict(buffer=0, byteOffset=len(data), byteLength=len(blob)))
    data.extend(blob)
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

def raw_values(index):
    a = old['accessors'][index]
    v = old['bufferViews'][a['bufferView']]
    width = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}[a['type']]
    start = v.get('byteOffset', 0) + a.get('byteOffset', 0)
    return np.frombuffer(binary, dtype='<f4', count=a['count'] * width, offset=start).reshape(a['count'], width)


def node_worlds():
    """World matrices of every glTF node at the clip's first sample, as a TRS renderer composes them."""
    trs = [{k: n.get(k, d) for k, d in (('translation', [0, 0, 0]), ('rotation', [0, 0, 0, 1]), ('scale', [1, 1, 1]))}
           for n in doc['nodes']]
    for a in old.get('animations', []):
        for c in a['channels']:
            sampler = a['samplers'][c['sampler']]
            if c['target']['path'] in ('translation', 'rotation', 'scale'):
                trs[c['target']['node']][c['target']['path']] = list(raw_values(sampler['output'])[0])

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


worlds = node_worlds()
geometry = []
for index, node in enumerate(doc['nodes']):
    if 'mesh' not in node:
        continue
    obj = bpy.data.objects[node['name']]
    mesh = obj.data
    if 'skin' in node:
        # Blender's inverse-bind matrices include the armature's world transform at export time, so skinned
        # positions are in bind-world space.
        local = obj.matrix_world
    else:
        # A rigid mesh is written in the space of its node as glTF evaluates it. A parent chain with
        # non-uniform scale (the tuft's squash and stretch) has shear that the exporter's TRS cannot hold,
        # so its node transform differs from the object's; the cage absorbs the difference.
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
    ext = dict(version=1, level=level, scheme='catmullClark', boundary='edgeAndCorner', uvInterpolation='boundaries',
               weights='varying')
    if 'skin' in node:
        names = {doc['nodes'][ni]['name']: k for k, ni in enumerate(doc['skins'][node['skin']]['joints'])}
        weights = [[(names[obj.vertex_groups[g.group].name], g.weight) for g in v.groups
                    if obj.vertex_groups[g.group].name in names and g.weight > 0] for v in mesh.vertices]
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
    target = doc['meshes'][node['mesh']]
    assert len({p.get('material') for p in target['primitives']}) == 1, f'{obj.name}: one material per mesh'
    primitive = dict(attributes=attributes, indices=accessor(triangles, 'SCALAR', 5123),
                     material=target['primitives'][0]['material'])
    if level:
        primitive['extensions'] = {'GIFT_subdivision': ext}
    if targets:
        primitive['targets'] = targets
    target['primitives'] = [primitive]
    target.setdefault('extras', {})['targetNames'] = [k.name for k in keys[1:]]
    geometry.append(dict(name=obj.name, controlVertices=len(mesh.vertices), faces=len(mesh.polygons), level=level,
                         morphs=[k.name for k in keys[1:]]))

for material in doc['materials']:
    material.setdefault('extras', {})['giftMaterialProfile'] = material_profiles[material['name']]
    ior = iors[material['name']]
    if abs(ior - 1.5) > 1e-6:
        material.setdefault('extensions', {})['KHR_materials_ior'] = {'ior': ior}
        if 'KHR_materials_ior' not in doc.setdefault('extensionsUsed', []):
            doc['extensionsUsed'].append('KHR_materials_ior')
for field in ('extensionsUsed', 'extensionsRequired'):
    doc.setdefault(field, []).append('GIFT_subdivision')
doc['accessors'], doc['bufferViews'], doc['buffers'] = accessors, views, [dict(byteLength=len(data))]
binary = bytes(data)

# ---------------------------------------------------------------- components


def values(index):
    a = doc['accessors'][index]
    v = doc['bufferViews'][a['bufferView']]
    width = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}[a['type']]
    fmt = '<' + {5121: 'B', 5123: 'H', 5125: 'I', 5126: 'f'}[a['componentType']] * width
    size = struct.calcsize(fmt)
    start = v.get('byteOffset', 0) + a.get('byteOffset', 0)
    return [list(struct.unpack_from(fmt, binary, start + i * v.get('byteStride', size))) for i in range(a['count'])]


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


class Package:
    def __init__(self, kind, asset_id, **metadata):
        self.data = {'asset': {'version': '2.0', 'generator': 'Utyan component exporter v1'},
                     'extras': {'giftAsset': {'version': 1, 'kind': kind, 'id': asset_id, **metadata}}}
        self.blob = bytearray()
        self.accessors, self.views = {}, {}

    def view(self, index):
        if index not in self.views:
            source = doc['bufferViews'][index]
            self.blob.extend(b'\0' * (-len(self.blob) % 4))
            copy = deepcopy(source)
            copy.update(buffer=0, byteOffset=len(self.blob))
            start = source.get('byteOffset', 0)
            self.blob.extend(binary[start:start + source['byteLength']])
            self.views[index] = len(self.data.setdefault('bufferViews', []))
            self.data['bufferViews'].append(copy)
        return self.views[index]

    def accessor(self, index):
        if index not in self.accessors:
            a = deepcopy(doc['accessors'][index])
            a['bufferView'] = self.view(a['bufferView'])
            self.accessors[index] = len(self.data.setdefault('accessors', []))
            self.data['accessors'].append(a)
        return self.accessors[index]

    def mesh(self, index, slot):
        m = deepcopy(doc['meshes'][index])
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


written = {}
nodes = doc['nodes']
by_name = {n['name']: i for i, n in enumerate(nodes)}
parents = {c: i for i, n in enumerate(nodes) for c in n.get('children', [])}
slot_nodes = {by_name[obj.name]: slot for obj, slot in slot_of.items()}
morphs = {i: doc['meshes'][nodes[i]['mesh']]['extras']['targetNames']
          for i in slot_nodes if doc['meshes'][nodes[i]['mesh']]['extras']['targetNames']}


def chain(start, stop=None):
    out = set()
    i = start
    while i is not None and i != stop:
        out.add(i)
        i = parents.get(i)
    return out


body = by_name['body.006']
skin = nodes[body]['skin']
joints = doc['skins'][skin]['joints']
model_nodes = set(slot_nodes) | set(joints)
for i in list(model_nodes):
    model_nodes |= chain(i)
ids = {i: 'bone/' + nodes[i]['name'] for i in joints}
ids[by_name[RIG_OBJECT]] = 'rig'
ids[by_name[ROOT_OBJECT]] = 'root'
ids.update({i: 'mesh/' + slot for i, slot in slot_nodes.items()})
assert model_nodes == ids.keys(), f'Unnamed model nodes: {[nodes[i]["name"] for i in model_nodes - ids.keys()]}'
beak_bone = next(i for i in joints if nodes[i]['name'] == 'beak')


def uv_contract(slots):
    layout = []
    for i, slot in slots.items():
        p = doc['meshes'][nodes[i]['mesh']]['primitives'][0]
        sub = p.get('extensions', {}).get('GIFT_subdivision')
        if sub:
            layout.append((slot, {k: values(sub[k]) for k in ('faceSizes', 'faceIndices', 'uvValues', 'uvIndices')}))
        else:
            layout.append((slot, {'uv': values(p['attributes']['TEXCOORD_0']), 'indices': values(p['indices'])}))
    return 'utyan.uv:' + digest(sorted(layout, key=lambda x: x[0]))


def material_set(slots, stem, uv):
    package = Package('materials', stem + '.v1')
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
        material = deepcopy(doc['materials'][doc['meshes'][nodes[i]['mesh']]['primitives'][0]['material']])
        remap(material)
        material.setdefault('extras', {})['giftSlot'] = slot
        textured |= bool(material.get('emissiveTexture') or material.get('pbrMetallicRoughness', {}).get('baseColorTexture'))
        used.update(material.get('extensions', {}))
        package.data.setdefault('materials', []).append(material)
    if textured:
        package.data['extras']['giftAsset']['uv'] = uv
    if used:
        package.data['extensionsUsed'] = sorted(used)
    package.write(stem + '.materials.glb')


def write_nodes(package, selected, names, slots, morph_ids):
    order = sorted(selected)
    mapping = {old: i for i, old in enumerate(order)}
    out = []
    for old in order:
        n = deepcopy(nodes[old])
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
    package.data.update(nodes=out, scenes=[{'nodes': [mapping[i] for i in order if parents.get(i) not in mapping]}],
                        scene=0)
    return mapping


animation = {'samplers': [], 'channels': []}
for a in doc.get('animations', []):
    offset = len(animation['samplers'])
    animation['samplers'].extend(deepcopy(a['samplers']))
    for c in a['channels']:
        c = deepcopy(c)
        c['sampler'] += offset
        animation['channels'].append(c)


def export_clip(channels, names, morph_ids, rig, stem):
    package = Package('animation', stem + '.v1', rig=rig)
    result = {'name': stem, 'samplers': [], 'channels': []}
    mapping = {}
    for c in channels:
        if c['sampler'] not in mapping:
            sampler = deepcopy(animation['samplers'][c['sampler']])
            sampler['input'] = package.accessor(sampler['input'])
            sampler['output'] = package.accessor(sampler['output'])
            mapping[c['sampler']] = len(result['samplers'])
            result['samplers'].append(sampler)
        c = deepcopy(c)
        c['sampler'] = mapping[c['sampler']]
        target = c['target'].pop('node')
        binding = {'version': 1, 'node': names[target]}
        if c['target']['path'] == 'weights':
            binding['morphs'] = morph_ids[target]
        c['extensions'] = {'GIFT_animation_binding': binding}
        result['channels'].append(c)
    assert result['channels'], stem
    package.data.update(animations=[result], extensionsUsed=['GIFT_animation_binding'],
                        extensionsRequired=['GIFT_animation_binding'])
    package.write(stem + '.animation.glb')
    return len(result['channels'])


# Model: the rig contract names the skeleton and morph layout an animation must match.
contract = {ids[i]: {'parent': ids.get(parents.get(i)), 'translation': nodes[i].get('translation', [0, 0, 0]),
                     'rotation': nodes[i].get('rotation', [0, 0, 0, 1]), 'scale': nodes[i].get('scale', [1, 1, 1]),
                     'morphs': morphs.get(i, [])}
            for i in model_nodes if ids[i] in ('root', 'rig') or ids[i].startswith('bone/') or i in morphs}
rig = 'utyan.rig:' + digest(contract)
model_slots = {i: s for i, s in slot_nodes.items()}
uv = uv_contract(model_slots)
model = Package('model', 'utyan.v1', rig=rig, uv=uv,
                sockets=[{'id': s, 'node': 'bone/beak', 'offset': IDENTITY} for s in SOCKETS])
mapping = write_nodes(model, model_nodes, ids, model_slots, morphs)
s = deepcopy(doc['skins'][skin])
s['joints'] = [mapping[j] for j in s['joints']]
s['inverseBindMatrices'] = model.accessor(s['inverseBindMatrices'])
if 'skeleton' in s:
    s['skeleton'] = mapping[s['skeleton']]
model.data['skins'] = [s]
for n in model.data['nodes']:
    if 'skin' in n:
        assert n['skin'] == skin
        n['skin'] = 0
model.write('utyan.model.glb')
material_set(model_slots, 'utyan', uv)

body_channels = [c for c in animation['channels'] if c['target']['node'] in ids]
clip_channels = export_clip(body_channels, ids, morphs, rig, 'utyan_hey')

# Tuft item: from its meshes up to (not including) the beak bone, which is the socket.
tuft_slots = {by_name[name]: ('hair' if k == 0 else f'hair.detail{k}') for k, name in enumerate(TUFT)}
tuft_nodes = set()
for i in tuft_slots:
    tuft_nodes |= chain(i, beak_bone)
assert beak_bone in {parents.get(i) for i in tuft_nodes}, 'The tuft must hang off the beak bone'
tuft_names = {old: f'item/utyan_tuft/{k}' for k, old in enumerate(sorted(tuft_nodes))}
tuft_uv = uv_contract(tuft_slots)
tuft_rig = 'utyan.tuft.rig:v1'
item = Package('item', 'utyan_tuft.v1', attachment='hair', uv=tuft_uv, localRig=tuft_rig)
write_nodes(item, tuft_nodes, tuft_names, tuft_slots, {})
item.write('utyan_tuft.item.glb')
material_set(tuft_slots, 'utyan_tuft_item', tuft_uv)
tuft_channels = [c for c in animation['channels'] if c['target']['node'] in tuft_names and c['target']['path'] != 'weights']
tuft_clip_channels = export_clip(tuft_channels, tuft_names, {}, tuft_rig, 'utyan_tuft_hey') if tuft_channels else 0
leftover = [nodes[c['target']['node']]['name'] for c in animation['channels']
            if c['target']['node'] not in ids and c['target']['node'] not in tuft_names]
if leftover:
    notes.append(f'Animation channels on nodes outside the model and tuft dropped: {sorted(set(leftover))}')

# Scene: camera and render profile.
camera_node = deepcopy(next(n for n in nodes if 'camera' in n))
camera = deepcopy(doc['cameras'][camera_node['camera']])
camera_node['camera'] = 0
camera_node.pop('name', None)
camera.pop('name', None)
scene_package = Package('scene', 'utyan_scene.v1')
scene_package.data.update(cameras=[camera], nodes=[camera_node], scenes=[{'nodes': [0]}], scene=0)
scene_package.data['extras']['giftRenderProfile'] = profile
scene_package.write('utyan.scene.glb')

assert hashlib.sha256(SOURCE.read_bytes()).hexdigest() == source_digest, 'The source document changed'
report = dict(source=SOURCE.name, sourceSha256=source_digest, collection=COLLECTION,
              clipFrames=[CLIP_START, CLIP_END], fps=scene.render.fps, rig=rig, files=written,
              bodyChannels=clip_channels, tuftChannels=tuft_clip_channels, geometry=geometry, notes=notes)
(WORK / 'report.json').write_text(json.dumps(report, indent=2) + '\n')
print('UTYAN_EXPORT ' + json.dumps(report, indent=2))
