# Temp: parse binary FBX node tree, list all Objects records (Model/Geometry/Material/etc.)
import struct, sys, collections

PATH = r"C:/Users/aaron/Desktop/ants/assets/animals/EverythingLibrary_Animals_001.fbx"

class Reader:
    def __init__(self, data):
        self.d = data
    def u32(self, p): return struct.unpack_from("<I", self.d, p)[0]
    def u64(self, p): return struct.unpack_from("<Q", self.d, p)[0]

def read_prop(d, p):
    t = d[p:p+1]
    if t == b"Y": return struct.unpack_from("<h", d, p+1)[0], p+3
    if t == b"C": return d[p+1] != 0, p+2
    if t == b"I": return struct.unpack_from("<i", d, p+1)[0], p+5
    if t == b"F": return struct.unpack_from("<f", d, p+1)[0], p+5
    if t == b"D": return struct.unpack_from("<d", d, p+1)[0], p+9
    if t == b"L": return struct.unpack_from("<q", d, p+1)[0], p+9
    if t in (b"f", b"d", b"l", b"i", b"b"):
        al, enc, cl = struct.unpack_from("<III", d, p+1)
        p2 = p + 13 + cl
        return ("<array>", p2)
    if t == b"S" or t == b"R":
        ln = struct.unpack_from("<I", d, p+1)[0]
        raw = d[p+5:p+5+ln]
        try: s = raw.decode("utf-8")
        except: s = raw.decode("latin-1")
        return s, p+5+ln
    raise ValueError("bad prop type %r at %d" % (t, p))

def read_node(d, p, end, version):
    hdr = 13 if version < 7500 else 25
    if p + hdr > end: return None
    if version < 7500:
        eo, np_, pl = struct.unpack_from("<III", d, p)
        nl = d[p+12]
    else:
        eo, np_, pl = struct.unpack_from("<QQI", d, p)
        nl = d[p+20]
    if eo == 0 and np_ == 0 and pl == 0:  # null record
        return ("__NULL__", [], [], p + hdr)
    name = d[p+hdr:p+hdr+nl].decode("ascii", "replace")
    q = p + hdr + nl
    props = []
    for _ in range(np_):
        v, q = read_prop(d, q)
        props.append(v)
    children = []
    if q < eo:
        while True:
            child = read_node(d, q, eo, version)
            if child is None: break
            if child[0] == "__NULL__":
                q = child[3]
                break
            children.append(child)
            q = child[3] if len(child) > 3 else eo
            if q >= eo: break
        # fallback: position after children = eo minus null record handled above
        q = eo
    return (name, props, children, eo)

def main():
    d = open(PATH, "rb").read()
    assert d[:20] == b"Kaydara FBX Binary  "
    version = struct.unpack_from("<I", d, 23)[0]
    print("FBX version:", version)
    root = []
    p = 27
    end = len(d)
    while p < end:
        try:
            node = read_node(d, p, end, version)
        except Exception:
            break
        if node is None: break
        if node[0] == "__NULL__":
            break  # footer follows the top-level null record
        root.append(node)
        p = node[3]
    print("top-level records:", [n[0] for n in root])
    for top in root:
        if top[0] != "Objects": continue
        counts = collections.Counter()
        models, geoms, mats = [], [], []
        for child in top[2]:
            nm, props, _ = child[0], child[1], child[2]
            counts[nm] += 1
            # props: [id, name, subclass]
            if len(props) >= 3:
                objname, subclass = str(props[1]), str(props[2])
            elif len(props) == 2:
                objname, subclass = str(props[1]), "?"
            else:
                objname, subclass = "?", "?"
            if nm == "Model": models.append((objname, subclass))
            elif nm == "Geometry": geoms.append((objname, subclass))
            elif nm == "Material": mats.append(objname)
        print("object counts:", dict(counts))
        print("\n=== MODELS (%d) ===" % len(models))
        for n, s in models: print("  %-50s [%s]" % (n, s))
        print("\n=== GEOMETRY (%d) ===" % len(geoms))
        for n, s in geoms: print("  %-50s [%s]" % (n, s))
        print("\n=== MATERIALS (%d) ===" % len(mats))
        for n in mats: print("  ", n)

main()
