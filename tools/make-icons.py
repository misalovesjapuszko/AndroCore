#!/usr/bin/env python3
"""Draw AndroCore's geometric icons. Requires Pillow only when regenerating PNGs."""
import argparse
import json
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
SIZE = 1024
NAVY = '#0B1626'
GREEN = '#8AF7B0'
WHITE = '#E7FFF0'


def shapes(style):
    scene = [('rect', (0, 0, 1024, 1024), NAVY)]
    if style == 'chip':
        for p in (366, 512, 658):
            scene += [('round', (p-20, 182, p+20, 322), 20, GREEN),
                      ('round', (p-20, 702, p+20, 842), 20, GREEN),
                      ('round', (182, p-20, 322, p+20), 20, GREEN),
                      ('round', (702, p-20, 842, p+20), 20, GREEN)]
        scene += [('round', (280, 280, 744, 744), 100, GREEN),
                  ('round', (366, 366, 658, 658), 48, NAVY),
                  ('round', (440, 440, 584, 584), 26, WHITE)]
    elif style == 'orbit':
        scene += [('ellipse', (146, 300, 878, 724), -36, 30, '#365B6A'),
                  ('polygon', [(512, 292), (702, 402), (702, 622), (512, 732), (322, 622), (322, 402)], GREEN),
                  ('polygon', [(512, 406), (603, 459), (603, 565), (512, 618), (421, 565), (421, 459)], NAVY),
                  ('ellipse', (146, 300, 878, 724), 36, 24, WHITE),
                  ('circle', (764, 668, 828, 732), GREEN)]
    else:
        scene += [('polygon', [(176, 640), (512, 832), (848, 640), (848, 704), (512, 896), (176, 704)], '#2E9E82'),
                  ('polygon', [(176, 488), (512, 680), (848, 488), (848, 552), (512, 744), (176, 552)], WHITE),
                  ('polygon', [(512, 144), (848, 336), (512, 528), (176, 336)], GREEN),
                  ('polygon', [(176, 336), (512, 528), (848, 336), (848, 400), (512, 592), (176, 400)], '#43BD8D'),
                  ('polygon', [(512, 268), (632, 336), (512, 404), (392, 336)], NAVY)]
    return scene


def render(scene, transparent=False):
    factor = 2
    im = Image.new('RGBA' if transparent else 'RGB', (SIZE*factor, SIZE*factor), (0, 0, 0, 0) if transparent else NAVY)
    draw = ImageDraw.Draw(im)
    def coords(box):
        return tuple(int(v*factor) for v in box)
    for item in (scene[1:] if transparent else scene):
        kind, box, *args = item
        if kind == 'rect':
            draw.rectangle(coords(box), fill=args[0])
        elif kind == 'round':
            draw.rounded_rectangle(coords(box), radius=args[0]*factor, fill=args[1])
        elif kind == 'polygon':
            draw.polygon([(x*factor, y*factor) for x, y in box], fill=args[0])
        elif kind == 'circle':
            draw.ellipse(coords(box), fill=args[0])
        else:
            angle, width, color = args
            layer = Image.new('RGBA', im.size)
            ImageDraw.Draw(layer).ellipse(coords(box), outline=color, width=width*factor)
            layer = layer.rotate(-angle, resample=Image.Resampling.BICUBIC)
            im.paste(layer, (0, 0), layer)
    return im.resize((SIZE, SIZE), Image.Resampling.LANCZOS)


def svg(scene):
    parts = ['<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">',
             '<title>AndroCore geometric app icon</title>']
    for kind, box, *args in scene:
        if kind in ('rect', 'round'):
            x,y,x2,y2=box
            radius, color = (0,args[0]) if kind == 'rect' else args
            parts.append(f'<rect x="{x}" y="{y}" width="{x2-x}" height="{y2-y}" rx="{radius}" fill="{color}"/>')
        elif kind == 'polygon':
            points=' '.join(f'{x},{y}' for x,y in box)
            parts.append(f'<polygon points="{points}" fill="{args[0]}"/>')
        elif kind == 'circle':
            x,y,x2,y2=box
            parts.append(f'<circle cx="{(x+x2)/2}" cy="{(y+y2)/2}" r="{(x2-x)/2}" fill="{args[0]}"/>')
        else:
            x,y,x2,y2=box
            angle,width,color=args
            parts.append(f'<ellipse cx="{(x+x2)/2}" cy="{(y+y2)/2}" rx="{(x2-x)/2}" ry="{(y2-y)/2}" fill="none" stroke="{color}" stroke-width="{width}" transform="rotate({angle} 512 512)"/>')
    return '\n'.join(parts+['</svg>'])+'\n'


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output',type=Path)
    parser.add_argument('--app-icon',choices=('chip','orbit','stack'),default='chip')
    args=parser.parse_args()
    branding=ROOT/'ios/Branding'
    asset=ROOT/'ios/Assets.xcassets/AppIcon.appiconset'
    branding.mkdir(parents=True,exist_ok=True)
    asset.mkdir(parents=True,exist_ok=True)
    pictures={}
    for style in ('chip','orbit','stack'):
        picture=render(shapes(style));pictures[style]=picture
        (branding/f'AndroCore-{style}.svg').write_text(svg(shapes(style)))
        picture.save(branding/f'AndroCore-{style}.png',optimize=True)
    render(shapes(args.app_icon), transparent=True).save(branding/'AndroCore-boot-logo.png', optimize=True)
    entries=[]
    for idiom,sizes in [('iphone',[(20,2),(20,3),(29,2),(29,3),(40,2),(40,3),(60,2),(60,3)]),
                        ('ipad',[(20,1),(20,2),(29,1),(29,2),(40,1),(40,2),(76,1),(76,2),(83.5,2)]),
                        ('ios-marketing',[(1024,1)])]:
        for size,scale in sizes:
            pixels=int(size*scale);filename=f'AndroCore-{pixels}.png'
            pictures[args.app_icon].resize((pixels,pixels),Image.Resampling.LANCZOS).save(asset/filename,optimize=True)
            entries.append({'idiom':idiom,'size':f'{size}x{size}','scale':f'{scale}x','filename':filename})
    (asset/'Contents.json').write_text(json.dumps({'images':entries,'info':{'author':'xcode','version':1}},indent=2)+'\n')
    (asset.parent/'Contents.json').write_text(json.dumps({'info':{'author':'xcode','version':1}},indent=2)+'\n')
    if args.output:
        import shutil
        args.output.mkdir(parents=True,exist_ok=True)
        for path in branding.iterdir():
            shutil.copy2(path,args.output/path.name)
        board=Image.new('RGB',(1320,620),'#F0F3F4')
        d=ImageDraw.Draw(board)
        font='/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
        title=ImageFont.truetype(font,35)
        label=ImageFont.truetype(font,26)
        small=ImageFont.truetype(font,19)
        d.text((60,38),'AndroCore / geometric icon concepts',font=title,fill=NAVY)
        for index,(style,name) in enumerate([('chip','01  CORE CHIP'),('orbit','02  ORBITAL CORE'),('stack','03  SYSTEM STACK')]):
            x=60+index*420
            picture=pictures[style].resize((360,360),Image.Resampling.LANCZOS)
            mask=Image.new('L',(360,360));ImageDraw.Draw(mask).rounded_rectangle((0,0,359,359),radius=80,fill=255)
            board.paste(picture,(x,126),mask)
            d.text((x,514),name,font=label,fill=NAVY)
        d.text((60,576),'Vector shapes only. No AI-generated images.',font=small,fill='#547071')
        board.save(args.output/'AndroCore-icons-preview.png')


if __name__=='__main__':main()
