"""Generates the Resonance logo SVGs (a standing wave: two snapshots of the same
wave, with its fixed nodes marked). Run: python3 branding/make_logo.py"""
import math
from pathlib import Path

OUT = Path(__file__).parent
BG_TOP, BG_BOTTOM = "#241A45", "#120D24"
ACCENT = "#7C4DFF"      # the app's seed colour
ECHO = "#A98BFF"
NODE = "#FF5C7A"


def wave(x0, x1, cy, amp, periods, steps=240):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        x = x0 + (x1 - x0) * t
        y = cy - amp * math.sin(2 * math.pi * periods * t)
        pts.append(f"{x:.2f},{y:.2f}")
    return "M" + " L".join(pts)


def mark(x0, x1, cy, amp, scale=1.0, periods=2, gid="main", echo=ECHO, axis="#FFFFFF"):
    """The wave mark itself, drawn between x0 and x1 around the line y = cy."""
    s = scale
    nodes = "".join(
        f'<circle cx="{x0 + (x1 - x0) * k / (2 * periods):.2f}" cy="{cy}" r="{13 * s:.1f}" fill="{NODE}"/>'
        for k in range(2 * periods + 1))
    return f"""
  <line x1="{x0}" y1="{cy}" x2="{x1}" y2="{cy}" stroke="{axis}" stroke-opacity="0.16" stroke-width="{4 * s:.1f}" stroke-linecap="round"/>
  <path d="{wave(x0, x1, cy, amp * 0.5, periods)}" fill="none" stroke="{echo}" stroke-width="{10 * s:.1f}" stroke-linecap="round" stroke-linejoin="round" stroke-opacity="0.95"/>
  <path d="{wave(x0, x1, cy, amp, periods)}" fill="none" stroke="url(#{gid})" stroke-width="{19 * s:.1f}" stroke-linecap="round" stroke-linejoin="round"/>
  {nodes}"""


def defs(gid, c0="#FFFFFF", c1="#D9CCFF"):
    return f"""<defs>
    <linearGradient id="{gid}-bg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="{BG_TOP}"/><stop offset="1" stop-color="{BG_BOTTOM}"/>
    </linearGradient>
    <linearGradient id="{gid}" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="{c0}"/><stop offset="1" stop-color="{c1}"/>
    </linearGradient>
  </defs>"""

# App icon: rounded square, 512 x 512.
icon = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512">
  {defs("rsn-icon")}
  <rect width="512" height="512" rx="112" fill="url(#rsn-icon-bg)"/>{mark(104, 408, 256, 82, gid="rsn-icon")}
</svg>
"""
(OUT / "logo.svg").write_text(icon)

# Mark only, transparent background (for light or dark surfaces with its own backdrop).
(OUT / "logo-mark.svg").write_text(
    f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="64 136 384 240" width="384" height="240">
  {defs("rsn-mark", "#2A1F55", "#5B35E0")}{mark(92, 420, 256, 100, gid="rsn-mark", echo=ACCENT, axis="#2A1F55")}
</svg>
""")

# Wordmark: icon + name, 1400 x 400.
(OUT / "logo-wordmark.svg").write_text(
    f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1400 400" width="1400" height="400">
  {defs("rsn-word")}
  <rect width="1400" height="400" rx="72" fill="url(#rsn-word-bg)"/>
  <g transform="translate(40 40) scale(0.625)">{mark(104, 408, 256, 82, gid="rsn-word")}
  </g>
  <text x="400" y="232" font-family="Inter, 'Segoe UI', 'Helvetica Neue', Arial, sans-serif" font-size="150" font-weight="700" letter-spacing="-3" fill="#FFFFFF">Resonance</text>
  <text x="404" y="300" font-family="Inter, 'Segoe UI', 'Helvetica Neue', Arial, sans-serif" font-size="38" font-weight="500" letter-spacing="8" fill="{ECHO}">MUSIC · PODCASTS</text>
</svg>
""")
# --- App-icon source variants (rendered to PNG by export_png.js) ----------------------------
# iOS masks the corners itself: full-bleed square, no transparency.
(OUT / "icon-ios.svg").write_text(
    f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512">
  {defs("rsn-ios")}
  <rect width="512" height="512" fill="url(#rsn-ios-bg)"/>{mark(104, 408, 256, 82, gid="rsn-ios")}
</svg>
""")

# macOS: Apple's grid puts the rounded square at 824/1024 with a transparent margin.
(OUT / "icon-macos.svg").write_text(
    f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512">
  {defs("rsn-mac")}
  <g transform="translate(50 50) scale(0.8046875)">
    <rect width="512" height="512" rx="115" fill="url(#rsn-mac-bg)"/>{mark(104, 408, 256, 82, gid="rsn-mac")}
  </g>
</svg>
""")

# Android adaptive icon foreground: the mark alone (flutter_launcher_icons adds a 16% inset,
# which keeps it inside the 66% safe zone).
(OUT / "icon-android-foreground.svg").write_text(
    f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512">
  {defs("rsn-and")}
  <g>{mark(104, 408, 256, 82, gid="rsn-and")}
  </g>
</svg>
""")
ANDROID_BG = "#1B1433"

print("wrote", *sorted(p.name for p in OUT.glob("*.svg")))
