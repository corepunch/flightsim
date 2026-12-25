import struct,sys,zlib,pathlib
root=pathlib.Path(sys.argv[1]);root.mkdir(parents=True,exist_ok=True)
def chunk(t,d):return struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d))
for mode,n,rgb in [('harbor',36,27),('driftline',28,21)]:
 dest=root/mode;dest.mkdir(exist_ok=True)
 for i in range(n):
  size=512 if i==n-1 else 256;alpha=(i>=rgb and (mode=='harbor' or i<n-1));rows=bytearray()
  for y in range(size):
   rows.append(0)
   for x in range(size):
    # Exercise asymmetric UV, saturation, frequency, translucent edges with
    # nonzero hidden RGB. Not extracted or derived from third-party imagery.
    cells=(((x//9+i)^(y//13))&1)*38;rgbv=[(231 if x>size//2 else 13)+(i%6),(198 if y>size//2 else 7)+i%30,31+((12*x//size+19*y//size)*5+cells+i)%210]
    if min(x,y,size-1-x,size-1-y)<size//10:rgbv=[194,20+cells,24]
    alphaV=(x*255//(size-1) if y<size//3 else (0 if (x+y+i)%23<7 else 255))
    rows.extend(rgbv+[alphaV] if alpha else rgbv)
  ih=struct.pack('>IIBBBBB',size,size,8,6 if alpha else 2,0,0,0)
  (dest/f'{i:02}.png').write_bytes(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',ih)+chunk(b'IDAT',zlib.compress(rows,6))+chunk(b'IEND',b''))
