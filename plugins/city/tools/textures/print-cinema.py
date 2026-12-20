"""Typeset fictional features and showtimes for the two widths of letter board."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

output = Path(__file__).resolve().parents[3]/'buildings/textures/architecture/cinema-ink.png'
fonts = Path('/System/Library/Fonts/Supplemental')
shows = [('THE LAST FERRY', 'LAST FERRY'), ('BLACK TIDE', 'BLACK TIDE'),
         ('A NIGHT AT THE PIER', 'THE PIER'), ('SOUTH OF MIDNIGHT', 'MIDNIGHT')]
sheet = Image.new('L', (512, 64*len(shows)))
page = ImageDraw.Draw(sheet)


def line(text, x, y, width, size, spacing):
    font = ImageFont.truetype(str(fonts/'DIN Condensed Bold.ttf'), size)
    advance = sum(font.getlength(c) for c in text)
    step = min(spacing, (width-advance)/(len(text)-1))
    pen = x-(advance+step*(len(text)-1))/2
    for letter in text:
        page.text((pen,y),letter,fill=255,font=font,anchor='ls')
        pen += font.getlength(letter)+step


for i, (title, short) in enumerate(shows):
    y = i*64
    for x, width, name in [(0,384,title),(384,128,short)]:
        center = x+width//2
        for rail in (6,36,57):
            page.line((x,y+rail,x+width-1,y+rail),fill=75)
        if width == 384:
            line(name,center,y+33,300,35,5)
            line('DAILY   3:15   6:00   8:45',center,y+54,300,20,3)
            for edge in (x+24,x+width-24):
                page.polygon([(edge,y+12),(edge+6,y+21),(edge,y+30),(edge-6,y+21)],fill=255)
        else:
            line(name,center,y+32,111,29,2)
            line('6:00   8:45',center,y+54,110,20,1)

sheet.save(output)
