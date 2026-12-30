import pathlib, subprocess, tempfile, os, glob

root = pathlib.Path('/home/john/src/sh2loop/harness/py-idiom-census.sh')
b = root.read_bytes()

rendered_files = list(glob.glob('/tmp/*/body/*.py')) + list(glob.glob('/tmp/*/*.py'))
test_file = rendered_files[0] if rendered_files else None

ft = b.find(b'program_table')
fb = b[ft:]
m = fb.find(b'awk -v n=')
sq = fb.find(b"'", m)
raw = fb[sq+1:]
fq = raw.find(b"'")
prog_pt = raw[:fq]
pt_end = prog_pt.split(b'\n')[14]

def extract():
    fn = b.find(b'worst_named_defs() {')
    fb2 = b[fn:]
    m2 = fb2.find(b'awk -v n=')
    sq2 = fb2.find(b"'", m2)
    raw2 = fb2[sq2+1:]
    fq2 = raw2.find(b"'")
    return raw2[:fq2]

prog_wn = extract()
wn_end = prog_wn.split(b'\n')[16]
wn_end_hex = wn_end.hex()

print('test_file:', test_file)
print('pt END repr:', repr(pt_end))
print('wn END repr:', repr(wn_end))
print('pt END hex:', pt_end.hex())
print('wn END hex:', wn_end_hex)

print()
print('Byte-by-byte diff of END lines:')
pt_hex = pt_end.hex()
for i in range(max(len(pt_end), len(wn_end))):
    if i >= len(pt_end):
        print('  Byte %d: missing in program_table' % i)
        continue
    if i >= len(wn_end):
        print('  Byte %d: missing in worst_named_defs' % i)
        continue
    x = pt_end[i]
    y = wn_end[i]
    if x != y:
        print('  Byte %d (hex %02x in PT): PT %r vs WN %r' % (i, i, x, y))
        break
else:
    print('  Lines identical')
    raise SystemExit(0)

print()
print('FULL END LINE BYTE MAP FOR worst_named_defs:')
for i in range(len(wn_end)):
    ch = wn_end[i]
    printable = chr(ch) if 32 <= ch < 127 else '?'
    print('  %3d (0x%02x) %s' % (i, i, printable))
