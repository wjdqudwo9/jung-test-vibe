import os
from PIL import Image, ImageDraw

os.makedirs("assets/icon", exist_ok=True)

SIZE = 1024
PINK_BG = (247, 168, 196)       # 분홍 배경 (#F7A8C4)
ROYAL_NAVY = (21, 50, 91)       # 고전적 파란색 핀 (#15325B)
GOLD = (212, 175, 55)           # 금장 포인트 (#D4AF37)
SHADOW = (214, 125, 158)        # 은은한 분홍 그림자

img = Image.new("RGB", (SIZE, SIZE), PINK_BG)
draw = ImageDraw.Draw(img)

# 고전적 외곽 금장 장식 원 (안전 영역 내부)
draw.ellipse((96, 96, 928, 928), outline=GOLD, width=10)

# 핀 아래 그림자
draw.ellipse((300, 825, 440, 865), fill=SHADOW)

# P자 형태의 위치 핀 본체 (왼쪽 기둥 + 상단 둥근 고리 + 하단 핀 끝)
draw.rectangle((300, 200, 532, 584), fill=ROYAL_NAVY)
draw.ellipse((340, 200, 724, 584), fill=ROYAL_NAVY)
draw.rectangle((300, 200, 440, 650), fill=ROYAL_NAVY)
draw.polygon([(300, 635), (440, 635), (370, 845)], fill=ROYAL_NAVY)

# 위치 핀 중앙 원형 구멍 (금장 테두리 + 분홍 속)
cx, cy, r = 532, 392, 92
draw.ellipse((cx - r - 10, cy - r - 10, cx + r + 10, cy + r + 10), fill=GOLD)
draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=PINK_BG)

img.save("assets/icon/app_icon.png", "PNG")
print("Generated assets/icon/app_icon.png successfully.")
