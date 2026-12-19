"""Shared rubber and chrome samples for the vehicle material library."""
from PIL import Image


def window_trim(path):
    # The first texels are plain rubber for liners and dash. Gaskets
    # run across the bright reveal into the dark inner glass channel.
    colors=[(49,55,59)]*8+[(25,29,33)]*3+[(169,181,194)]*2+[(243,246,251)]*7
    colors+=[(176,188,196)]*4+[(64,72,79)]*2+[(20,25,30)]*6
    image=Image.new("RGB",(32,4))
    image.putdata(colors*4)
    path.parent.mkdir(parents=True,exist_ok=True)
    image.save(path)
