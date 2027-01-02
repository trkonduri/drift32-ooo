"""Regenerate the README figure with Python 3 (standard library only)."""
from pathlib import Path

labels = [
    "6-cycle\nrefill", "1-cycle\nrefill", "load\nbypass", "larger\ncaches",
    "ROB16\n256/512", "ROB16\n512/1K", "age-ordered\nROB16", "split\nstore addr", "pipelined\nL1 hits", "BTB64\ncompatible hash", "ROB32\n512/1K", "L2\n4 KiB", "5-wide\n1K/4K L1/L2", "store\noverlap", "early load\nretire", "fast\nmiss", "bypass\nd1", "bypass\nd2", "bypass\nd3", "bypass\nd5", "ALU→LSU", "store\nmerge", "loop\npredictor",
]
dhry_ipc = [0.96520, 1.14958, 1.21055, 1.26759, 1.46200, 1.53900, 1.53939, 1.53939, 1.57814, 1.61877, 1.50200, 1.50500, 1.57493, 1.92522, 1.94514, 1.99155, 2.00217, 2.01828, 2.01829, 2.01829, 2.60461, 2.67866, 2.73705]
mine_ipc = [1.57279, 1.57433, 1.57444, 1.57649, 1.61800, 1.61900, 1.62243, 1.62276, 1.63761, 1.63808, None, None, 2.65096, 2.65146, 2.66825, 2.66886, 3.02911, 3.11280, 3.13301, 3.14177, 3.19127, 3.19195, 3.38300]
cycles = [781620, 656260, 623209, 595164, 515182, 489171, 489170, 489170, 477172, 465184, 501193, 500193, 478131, 391137, 387131, 378109, 376103, 373102, 373100, 373100, 289112, 281120, 275122]

# Mapped RV32I baseline from Actions #18 and #21. Power in mW/GHz.
target, slack, area = 270, -21.506277, 1.145463
power = [("Dhrystone", 1156.23, 688.83), ("Minesweeper", 1033.34, 565.97)]
budget = 1000 / target
period = budget - slack
assert len(labels) == len(dhry_ipc) == len(mine_ipc) == len(cycles) == 23
paths = []
for series, color in [(dhry_ipc, "#1859b5"), (mine_ipc, "#91368f")]:
    points = []
    op = "M"
    for i, value in enumerate(series):
        if value is None:
            op = "M"
            continue
        x, y = 90 + 39*i, round(284 - 40*value)
        points.append(f"{op}{x} {y}")
        paths.append(f'<circle cx="{x}" cy="{y}" r="4" fill="{color}"/>')
        op = "L"
    paths.append(f'<path d="{" ".join(points)}" stroke="{color}" stroke-width="3" fill="none"/>')

bars = []
for i, (name, full, gated) in enumerate(power):
    y = 610 + 50*i
    bars.append(f'<text x="49" y="{y+24}">{name}</text>')
    for j, (value, color) in enumerate([(full, "#56708d"), (gated, "#007566")]):
        w = round(value * 0.45)
        bars.append(f'<rect x="200" y="{y+21*j}" width="{w}" height="17" fill="{color}"/>')
        bars.append(f'<text x="{210+w}" y="{y+15+21*j}" font-size="16">{value:.2f}</text>')
    bars.append(f'<text x="987" y="{y+24}" text-anchor="end">{1-gated/full:.2%}</text>')

scale = 610 / max(period, budget)
values = dict(dh=f"{dhry_ipc[-1]:.5f}", mi=f"{mine_ipc[-1]:.5f}", area=area,
              target=target, slack=f"{slack:+.3f}", status="FAIL" if slack < 0 else "PASS",
              budget=f"{budget:.3f}", period=f"{period:.3f}", bw=round(scale*budget),
              pw=round(scale*period), paths="\n".join(paths), bars="\n".join(bars))
svg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1040 760" width="1040" height="760">
<title>RUSH32-OOO benchmark history and 45 nm baseline</title>
<rect width="1040" height="760" fill="#f3f6fa"/>
<g font-family="Arial, sans-serif" fill="#162c46" font-size="18">
<text x="35" y="44" font-size="28" font-weight="bold">RUSH32-OOO  /  Performance history</text>
<rect x="24" y="65" width="992" height="270" rx="14" fill="white"/>
<text x="49" y="99" font-weight="bold">RTL • IPC</text>
<text x="375" y="99" fill="#1859b5">Dhrystone  @dh@</text><text x="675" y="99" fill="#91368f">Minesweeper  @mi@</text>
<path d="M90 124H948 M90 164H948 M90 204H948 M90 244H948 M90 284H948" stroke="#d9e2ed"/>
<g text-anchor="end" fill="#53657b"><text x="72" y="130">4</text><text x="72" y="170">3</text><text x="72" y="210">2</text><text x="72" y="250">1</text><text x="72" y="290">0</text></g>
@paths@
<g text-anchor="middle" font-size="16"><text x="90" y="315">6-cycle refill</text><text x="246" y="315">ROB16</text><text x="441" y="315">BTB64</text><text x="558" y="315">5-wide</text><text x="714" y="315">Bypass d1</text><text x="948" y="315">Loop predictor</text></g>
<text x="35" y="379" font-size="24" font-weight="bold">RV32I  /  Nangate45</text><text x="1000" y="379" text-anchor="end">Mapped cell area   @area@ mm²</text>
<rect x="24" y="398" width="992" height="147" rx="14" fill="white"/>
<text x="49" y="431" font-weight="bold">Setup timing  •  @target@ MHz target</text><text x="988" y="431" text-anchor="end" fill="#b22d23" font-weight="bold">@status@   @slack@ ns slack</text>
<text x="49" y="475">Budget</text><text x="49" y="512">Implied period</text>
<rect x="200" y="457" height="21" width="@bw@" fill="#56708d"/><rect x="200" y="494" height="21" width="@pw@" fill="#b22d23"/>
<g text-anchor="end"><text x="987" y="475">@budget@ ns</text><text x="987" y="512">@period@ ns</text></g>
<rect x="24" y="559" width="992" height="154" rx="14" fill="white"/>
<text x="49" y="594" font-weight="bold">Estimated power  •  mW/GHz</text><text x="525" y="594" fill="#56708d">Full clock</text><text x="671" y="594" fill="#007566">Gated</text><text x="987" y="594" text-anchor="end">Savings</text>
@bars@
<text x="35" y="743" font-size="16">Runs #18 and #21  •  Pre-layout estimates at the target clock. IPC comes from separate RTL simulations.</text>
</g></svg>
'''
for key, value in values.items():
    svg = svg.replace(f"@{key}@", str(value))
assert "@" not in svg
Path(__file__).with_name("ppa-trends.svg").write_text(svg, encoding="utf-8")
