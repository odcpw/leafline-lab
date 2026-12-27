"""Draw the reading-time chart from the measured trials with librsvg."""
from html import escape
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "bench"))
from ranking import LABELS, extra_wait, ranking, vs_general

rounds, rows = ranking(ROOT / "results/run.json")
waits = {name: total for total, name, *_ in rows}
colors = {"Assembly": "#146655", "Blood": "#b13848", "Rust": "#b74717", "Rattle": "#365ba1"}
ink, gray, paper = "#182622", "#50605b", "#fbf9f2"
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="1192">',
       f'<rect width="100%" height="100%" fill="{paper}"/>']


def text(x, y, string, size, weight=400, color=ink, right=False):
    anchor = "end" if right else "start"
    svg.append(f'<text x="{x}" y="{y}" text-anchor="{anchor}" font-family="Adwaita Sans, sans-serif" '
               f'font-size="{size}" font-weight="{weight}" fill="{color}">{escape(string)}</text>')


def rule(y, width=1, color="#d6dcd3"):
    svg.append(f'<path d="M72 {y}H1528" stroke="{color}" stroke-width="{width}"/>')


svg.append('<g transform="translate(74 56)" fill="#146655">'
           '<path d="M0 0Q18 0 28 9V47Q17 39 0 39ZM60 0Q42 0 32 9V47Q43 39 60 39Z"/></g>')
text(154, 94, "Leafline Lab", 42, 700)
text(1528, 91, f"{rounds} rounds per build   /   Linux x86-64", 31, 500, gray, True)
text(69, 205, "Nine ways to build an ebook reader", 78, 750)
text(74, 267, "Four real books. Open, turn pages, search and enlarge illustrations.", 40)
rule(312, 3, ink)
text(72, 370, "#", 29, 600, gray)
text(144, 370, "Language", 31, 600, gray)
text(356, 370, "Build", 31, 600, gray)
text(620, 370, "Median total wait", 31, 600, gray)
text(1138, 370, "ms", 31, 600, gray, True)
text(1324, 370, "vs fastest", 31, 600, gray, True)
text(1528, 370, "vs general", 31, 600, gray, True)
scale = 372 / max(row[0] for row in rows)
for i, (total, name, *_tasks) in enumerate(rows):
    y = 398 + 72*i
    rule(y)
    language, variant = LABELS[name].split(" · ")
    color = colors[language]
    text(111, y+48, str(i+1), 32, 500, gray, True)
    text(144, y+48, language, 36, 650, color)
    text(356, y+48, variant, 35, 500)
    svg.append(f'<rect x="620" y="{y+19}" width="{scale*total:.2f}" height="34" rx="3" fill="{color}"/>')
    text(1138, y+49, f"{total:.1f}", 38, 650, ink, True)
    text(1324, y+48, extra_wait(total, rows[0][0]), 35, 600, gray if i else color, True)
    change = vs_general(name, waits)
    accent = {"−": "#146655", "+": "#a33e26"}.get(change[0], gray)
    text(1528, y+48, change, 35, 650, accent, True)
rule(1046, 3, ink)
text(72, 1129, "vs general compares wait times within each language.", 32, 500)
text(1528, 1129, "github.com/odcpw/leafline-lab", 35, 600, "#146655", True)
svg.append("</svg>")
subprocess.run(["rsvg-convert", "-o", ROOT / "assets/reading-times.png"],
               input="".join(svg).encode(), check=True)
