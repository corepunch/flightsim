#!/usr/bin/env python3
"""Independent little-endian fixture writer vs the production-format C reader."""
import binascii, os, pathlib, random, struct, subprocess, tempfile
ROOT=pathlib.Path(__file__).resolve().parents[4]
def group(slot, indices, width):
    b=struct.pack('<II',slot,len(indices))+struct.pack('<'+('H' if width==2 else 'I')*len(indices),*indices)
    return b+bytes(-len(b)%4)
def section(key,n,groups):
    p=bytes(n*32)+struct.pack('<ffff',.25,1.5,-.5,1)*n+b''.join(groups)
    return struct.pack('<QIIII',key,24+len(p),n,len(groups),0)+p
def packet(parts):
    b=b''.join(parts)
    return struct.pack('<4sIII32sIIII',b'FSS1',0x01020304,64+len(b),len(parts),bytes(range(32)),binascii.crc32(b),1,0,0)+b
def word(buf,offset,value,fmt='I'):
    result=bytearray(buf);struct.pack_into('<'+fmt,result,offset,value);return result
def resign(buf):
    return word(buf,48,binascii.crc32(buf[64:]))
def main():
    with tempfile.TemporaryDirectory() as td:
        d=pathlib.Path(td)
        binary=d/'inspect'; path=d/'section.fss'
        subprocess.run([os.environ.get('CC','cc'),'-std=c11','-O2','-Wall','-Wextra','-Werror',
                        '-fsanitize=undefined','-fno-sanitize-recover=all',str(ROOT/'plugins/mesh/format/StaticSections.c'),
                        str(pathlib.Path(__file__).with_name('inspect.c')),'-lz','-o',str(binary)],check=True)
        passed=0
        def check(b,valid=False,extra=()):
            nonlocal passed
            path.write_bytes(b);r=subprocess.run([binary,path,*extra],stdout=subprocess.PIPE)
            assert r.returncode==(0 if valid else 1),(passed,r.returncode)
            passed+=1
            return r.stdout.decode().strip()
        tri=group(0,[0,1,2],2)
        small=section(0,3,[tri]);base=packet([small]);ix=64+24+3*48
        wide=packet([small,section(1,65536,[group(11,[65535,0,2],2)]),section(2,65537,[group(11,[65536,0,2],4)])])
        print(check(wide,True));print(check(base,True))
        for dimension in ('bytes','sections','part-vertices','groups','indices','vertices','triangles','slots'):
            check(base,extra=[dimension])
        check(packet([section(0,65537,[group(0,[0,1,2],4)])]))  # no index justifies this wide section
        for end in range(len(base)): check(base[:end])
        for off in [0,4,8,12,16,48,52,56,60,64+20,ix+8]:
            check(word(base,off,0xdeadbeef))
        for hot in [(8,len(base)+1),(12,0),(12,2),(52,2),(56,1),(60,1),(64+8,0xffffffff),
                    (64+12,0xffffffff),(64+16,0xffffffff),(64+20,1),(64+24,0x7f800000),
                    (64+24+3*32,0x7fc00000),(ix,12),(ix+4,0),(ix+4,2),(ix+4,0xffffffff)]:
            check(resign(word(base,*hot)))
        for b in [packet([]),packet([small,small]),packet([section(2,3,[tri]),small]),
                  packet([section(0,3,[tri,tri])]),packet([section(0,3,[group(5,[0,1,2],2),tri])]),
                  packet([section(0,3,[group(0,[0,1,3],2)])]),resign(word(base,len(base)-2,1,'H')),
                  packet([section(0,65537,[group(0,[0,1,65537],4)])]),base+b'\x00',packet([small+b'\x00'*4])]: check(b)
        rng=random.Random(3107)
        for i in range(120):
            b=bytearray(base);offset=rng.randrange(64,len(base));b[offset]^=rng.randrange(1,256);check(b)
        print(f'PASS {passed} cases including mapped-span identity, UInt16/32 boundary, material, malformed data and CRC.')
if __name__=='__main__':main()
