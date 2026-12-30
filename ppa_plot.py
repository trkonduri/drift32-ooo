"""Generate the measured PPA/IPC trend chart used by README.md."""
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

OUT = "ppa-trends.svg"

labels = [
    "6-cycle\nrefill", "1-cycle\nrefill", "load\nbypass", "larger\ncaches",
    "ROB16\n256/512", "ROB16\n512/1K", "age-ordered\nROB16", "split\nstore addr", "pipelined\nL1 hits", "BTB64\ncompatible hash", "ROB32\n512/1K", "L2\n4 KiB", "5-wide\n1K/4K L1/L2", "store\noverlap", "early load\nretire", "fast\nmiss", "bypass\nd1", "bypass\nd2", "bypass\nd3", "bypass\nd5", "ALU→LSU", "store\nmerge", "loop\npredictor",
]
dhry_ipc = [0.96520, 1.14958, 1.21055, 1.26759, 1.46200, 1.53900, 1.53939, 1.53939, 1.57814, 1.61877, 1.50200, 1.50500, 1.57493, 1.92522, 1.94514, 1.99155, 2.00217, 2.01828, 2.01829, 2.01829, 2.60461, 2.67866, 2.73705]
mine_ipc = [1.57279, 1.57433, 1.57444, 1.57649, 1.61800, 1.61900, 1.62243, 1.62276, 1.63761, 1.63808, np.nan, np.nan, 2.65096, 2.65146, 2.66825, 2.66886, 3.02911, 3.11280, 3.13301, 3.14177, 3.19127, 3.19195, 3.38300]
cycles = [781620, 656260, 623209, 595164, 515182, 489171, 489170, 489170, 477172, 465184, 501193, 500193, 478131, 391137, 387131, 378109, 376103, 373102, 373100, 373100, 289112, 281120, 275122]

fig, axes = plt.subplots(2, 2, figsize=(15, 9), dpi=160)
fig.patch.set_facecolor("#10233b")
for ax in axes.flat:
    ax.set_facecolor("#10233b")
    ax.tick_params(colors="#d8e7f5", labelsize=9)
    for spine in ax.spines.values():
        spine.set_color("#54718f")
    ax.grid(axis="y", color="#31506d", linewidth=0.7, alpha=0.8)

x = np.arange(len(labels))
ax = axes[0, 0]
ax.plot(x, dhry_ipc, color="#ffba75", marker="o", linewidth=2.5, label="Dhrystone IPC")
ax.plot(x, mine_ipc, color="#6de5c5", marker="o", linewidth=2.5, label="Minesweeper IPC")
ax.scatter([22], [mine_ipc[22]], s=130, marker="*", color="#ffffff", edgecolor="#6de5c5", linewidth=1.3, zorder=5)
ax.axvline(22, color="#ffffff", linestyle="--", linewidth=1, alpha=0.5)
ax.set_title("IPC progression", color="white", loc="left", weight="bold")
ax.set_ylabel("instructions / cycle", color="#d8e7f5")
ax.set_ylim(0.8, 3.6)
ax.set_xticks(x, labels, rotation=28, ha="right")
ax.legend(frameon=False, labelcolor="#d8e7f5", loc="lower right")

ax = axes[0, 1]
ax.plot(x, np.array(cycles) / 1000, color="#88baff", marker="o", linewidth=2.5)
ax.scatter([22], [cycles[22] / 1000], s=130, marker="*", color="#ffffff", edgecolor="#88baff", linewidth=1.3, zorder=5)
ax.fill_between(x, np.array(cycles) / 1000, np.min(cycles) / 1000, color="#88baff", alpha=0.08)
ax.set_title("Dhrystone ROI cycles", color="white", loc="left", weight="bold")
ax.set_ylabel("cycles (thousands), lower is better", color="#d8e7f5")
ax.set_ylim(260, 820)
ax.set_xticks(x, labels, rotation=28, ha="right")
ax.annotate("275,122", (22, cycles[22] / 1000), xytext=(19.8, 330), color="#ffffff",
            arrowprops={"arrowstyle": "->", "color": "#ffffff"}, fontsize=10)

ax = axes[1, 0]
area = np.array([0.09563, 0.09545, 0.09551])
freq = np.array([274, 302, 270])
names = ["six-cycle", "one-cycle", "bypass"]
colors = ["#88baff", "#6de5c5", "#ffba75"]
for a, f, n, c in zip(area, freq, names, colors):
    ax.scatter(a, f, s=90, color=c, edgecolor="white", linewidth=0.7, label=n)
    ax.annotate(n, (a, f), xytext=(5, 6), textcoords="offset points", color="#d8e7f5", fontsize=9)
ax.axvline(0.09551 * 1.5, color="#ff7f7f", linestyle="--", linewidth=1.5)
ax.text(0.09551 * 1.5, 307, "+50% area envelope\n0.1433 mm²", color="#ffb0b0", ha="right", va="top", fontsize=9)
ax.annotate("selected: area/Fmax pending", xy=(0.099, 290), xytext=(0.098, 280), color="#ffffff",
            arrowprops={"arrowstyle": "->", "color": "#ffffff"}, fontsize=9)
ax.set_title("Characterized area / frequency", color="white", loc="left", weight="bold")
ax.set_xlabel("cell area (mm²)", color="#d8e7f5")
ax.set_ylabel("highest passing Fmax (MHz)", color="#d8e7f5")
ax.set_xlim(0.0948, 0.1445)
ax.set_ylim(255, 315)
ax.legend(frameon=False, labelcolor="#d8e7f5", loc="lower left")

ax = axes[1, 1]
power_labels = ["Ungated", "Gated"]
dhry_power = [228.39, 292.81]
mine_power = [234.14, 340.99]
xp = np.arange(2)
w = 0.34
ax.bar(xp - w / 2, dhry_power, width=w, color="#ffba75", label="Dhrystone")
ax.bar(xp + w / 2, mine_power, width=w, color="#6de5c5", label="Minesweeper")
for i, value in enumerate(dhry_power):
    ax.text(i - w / 2, value + 8, f"{value:.2f}", ha="center", color="#d8e7f5", fontsize=9)
for i, value in enumerate(mine_power):
    ax.text(i + w / 2, value + 8, f"{value:.2f}", ha="center", color="#d8e7f5", fontsize=9)
ax.set_title("45 nm power proxy", color="white", loc="left", weight="bold")
ax.set_ylabel("mW/GHz", color="#d8e7f5")
ax.set_xticks(xp, power_labels)
ax.set_ylim(0, 390)
ax.legend(frameon=False, labelcolor="#d8e7f5", loc="upper left")

fig.suptitle("RUSH32-OOO PPA / IPC trends", color="white", fontsize=20, weight="bold", x=0.04, ha="left")
fig.text(0.04, 0.015, "Measured IPC/cycle candidates are plotted directly; selected ROB/cache/predictor area and timing remain uncharacterized.",
         color="#b9cde1", fontsize=10)
fig.tight_layout(rect=[0, 0.04, 1, 0.95])
fig.savefig(OUT, format="svg", facecolor=fig.get_facecolor(), bbox_inches="tight")
