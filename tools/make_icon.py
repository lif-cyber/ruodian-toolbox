from PIL import Image, ImageDraw, ImageFilter
import math

S = 2048
OUT = 1024
c0 = (9, 24, 52); c1 = (10, 132, 255)
img = Image.new('RGB', (S, S), c0)
px = img.load()
for y in range(S):
    for x in range(S):
        t = min(1.0, max(0.0, (x / S * 0.55 + y / S * 0.65)))
        px[x, y] = tuple(int(c0[i] + (c1[i] - c0[i]) * t) for i in range(3))

# 柔光
glow = Image.new('RGB', (S, S), (0, 0, 0))
gd = ImageDraw.Draw(glow)
gd.ellipse([S*0.15, S*0.12, S*0.85, S*0.88], fill=(28, 60, 110))
glow = glow.filter(ImageFilter.GaussianBlur(260))
img = Image.blend(img, glow, 0.35)
d = ImageDraw.Draw(img)

# 同心圆环
for r in (760, 620):
    d.ellipse([S/2-r, S/2-r, S/2+r, S/2+r], outline=(70, 120, 185), width=8)

cx, cy = S // 2, 1340
def arc(dr, r, width, a0, a1):
    dr.arc([cx-r, cy-r, cx+r, cy+r], start=a0, end=a1, fill=(255, 255, 255), width=width)
    for a in (a0, a1):
        px_ = cx + r * math.cos(math.radians(a)); py_ = cy + r * math.sin(math.radians(a))
        dr.ellipse([px_-width/2, py_-width/2, px_+width/2, py_+width/2], fill=(255, 255, 255))

for r in (430, 300, 170):
    arc(d, r, 92, 218, 322)
d.ellipse([cx-74, cy-74, cx+74, cy+74], fill=(255, 255, 255))

# 监控录制红点
rx, ry, rr = 1540, 500, 62
d.ellipse([rx-rr-18, ry-rr-18, rx+rr+18, ry+rr+18], outline=(255, 255, 255), width=14)
d.ellipse([rx-rr, ry-rr, rx+rr, ry+rr], fill=(255, 69, 58))

img = img.resize((OUT, OUT), Image.LANCZOS)
img.save('Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png', 'PNG')
print('icon saved', img.size)
