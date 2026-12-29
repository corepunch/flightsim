"""Physical façade calibration and runtime pixel dimensions are distinct.

This policy is shared by the existing authored catalog and the private-master
photo re-derivation. A whole bay still has its original measured width. Only
texture decoding/cropping sees actual derived raster pixels.
"""
import math
from PIL import Image

MAX_PHOTO_EDGE=512


def inward_crop(rect,original,raster):
    x0,y0,x1,y1=rect;W,H=original;w,h=raster
    result=[math.ceil(x0*w/W),math.ceil(y0*h/H),math.floor(x1*w/W),math.floor(y1*h/H)]
    if not (0<=result[0]<result[2]<=w and 0<=result[1]<result[3]<=h and min(result[2]-result[0],result[3]-result[1])>=2):
        raise ValueError(f'No safe derived raster masonry crop: {rect}/{original}/{raster}')
    return result


def runtime_photo_record(entry):
    if max(entry.get('size',[0,0]))<=MAX_PHOTO_EDGE:return entry
    old=entry['size'];new=[max(1,math.floor(k*MAX_PHOTO_EDGE/max(old)+.5))for k in old]
    result={**entry,'size':new,'calibrationSize':old}
    if 'floorStrips'in entry:
        result['floorStrips']=[{**strip,'masonryRasterPx':inward_crop(strip['masonryPx'],old,new)}for strip in entry['floorStrips']]
    return result


def save_runtime_photo(image,entry,path):
    # The source pixels and calibration are both verified before reduction;
    # only a single intentional offline resample/re-encode occurs.
    if list(image.size)!=entry['size'] or image.mode!='RGB' or image.getexif().get(274,1)!=1:raise ValueError('Wrong calibrated original photo raster')
    updated=runtime_photo_record(entry)
    if updated is entry:raise ValueError('No photo reduction needed')
    derived=image.resize(updated['size'],Image.Resampling.LANCZOS)
    derived.save(path,quality=94,subsampling=0,optimize=False)
    return updated
