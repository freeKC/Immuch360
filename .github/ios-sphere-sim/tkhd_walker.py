# The 360° player tests in the iOS simulator (issue 28): prints the track headers (tkhd) of the media, for the log
import struct, sys
def boxes(f, start, end):
    pos = start
    while pos + 8 <= end:
        f.seek(pos); hdr = f.read(8)
        size, typ = struct.unpack('>I4s', hdr); hlen = 8
        if size == 1: size = struct.unpack('>Q', f.read(8))[0]; hlen = 16
        elif size == 0: size = end - pos
        yield typ.decode('latin1'), pos, pos + hlen, pos + size
        pos += size
def walk(f, start, end, depth, path):
    for typ, p, body, e in boxes(f, start, end):
        if typ in ('moov','trak','mdia','minf','stbl','edts'):
            walk(f, body, e, depth+1, path+[typ])
        elif typ == 'tkhd':
            f.seek(body); vf = struct.unpack('>I', f.read(4))[0]; ver = vf >> 24; flags = vf & 0xffffff
            if ver == 1: f.read(16); tid = struct.unpack('>I', f.read(4))[0]; f.read(4); f.read(8)
            else: f.read(8); tid = struct.unpack('>I', f.read(4))[0]; f.read(4); f.read(4)
            f.read(8); layer, alt = struct.unpack('>hh', f.read(4)); vol = struct.unpack('>h', f.read(2))[0]; f.read(2)
            mat = struct.unpack('>9i', f.read(36)); w, h = struct.unpack('>II', f.read(8))
            print(f'  tkhd track_ID={tid} flags=0x{flags:x} (enabled={flags&1}) alternate_group={alt} size={w/65536:.0f}x{h/65536:.0f} matrix_identity={mat==(65536,0,0,0,65536,0,0,0,1073741824)}')
        elif typ == 'hdlr':
            f.seek(body+8); print('    hdlr', f.read(4).decode('latin1'))
        elif typ == 'stsd':
            f.seek(body+8+4); print('    stsd entry', f.read(4).decode('latin1'))
for path in sys.argv[1:]:
    print('==', path)
    with open(path, 'rb') as f:
        f.seek(0, 2); end = f.tell()
        top = [(t,p,b,e) for t,p,b,e in boxes(f, 0, end)]
        print('  top:', [(t, p) for t,p,b,e in top][:12])
        for t,p,b,e in top:
            if t == 'moov': walk(f, b, e, 0, [])
