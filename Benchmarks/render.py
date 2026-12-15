"""Rebuild the PNG fixtures using TeX Live and Poppler."""

import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent
SOURCE = r"""\documentclass[12pt,border=5pt]{standalone}
\usepackage{amsmath,amssymb,xcolor}
\begin{document}
%s
$\displaystyle %s$
\end{document}
"""
DARK = r"\pagecolor[HTML]{191B22}\color[HTML]{F3F5FA}"


def main():
    cases = json.loads((ROOT / "cases.json").read_text())
    (ROOT / "images").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        source = Path(tmp) / "formula.tex"
        for name, case in cases.items():
            print(name, flush=True)
            colors = DARK if case.get("dark") else ""
            source.write_text(SOURCE % (colors, case["latex"]))
            subprocess.run(
                ["pdflatex", "-no-shell-escape", "-halt-on-error",
                 "-interaction=batchmode", source.name],
                cwd=tmp, check=True, stdout=subprocess.DEVNULL,
            )
            subprocess.run(
                ["pdftoppm", "-png", "-singlefile", "-r", str(case["dpi"]),
                 "formula.pdf", str(ROOT / "images" / name)],
                cwd=tmp, check=True,
            )


if __name__ == "__main__":
    main()
