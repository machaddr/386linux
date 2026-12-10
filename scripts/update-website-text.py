#!/usr/bin/env python3
"""Refresh the static site's plain-text guides and reference files."""

import re
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SITE = ROOT / "website"


def plain_text(markdown):
    """Render the headings, links and fenced examples used in docs/."""
    lines = []
    in_example = False
    for line in markdown.splitlines():
        if line.startswith("```"):
            in_example = not in_example
        elif in_example:
            lines.append("    " + line if line else "")
        elif line.startswith(("# ", "## ")):
            heading = line.split(" ", 1)[1]
            underline = "=" if line.startswith("# ") else "-"
            lines.extend((heading, underline * len(heading)))
        else:
            line = re.sub(r"\[([^\]]+)\]\(([^)]+)\.md\)", r"\1 (\2.txt)", line)
            lines.append(line.replace("`", "").replace("**", ""))
    return "\n".join(lines) + "\n"


def update_file(path, content):
    if not path.exists() or path.read_bytes() != content:
        path.write_bytes(content)


def main():
    for guide in sorted((ROOT / "docs").glob("*.md")):
        content = plain_text(guide.read_text(encoding="utf-8"))
        update_file(SITE / "docs" / (guide.stem + ".txt"), content.encode("utf-8"))

    reference_files = (
        "COPYING",
        "userland/packages.list",
        "userland/build-order.list",
        "userland/sources.lock",
        "userland/sources.sha256",
        "assets/386linux-7.3.0.img.sha256",
        "assets/linux-7.3.0-386linux.tar.xz.sha256",
        "assets/386linux-7.3.0.artifacts.sha256",
    )
    for name in reference_files:
        source = (SITE if name.startswith("assets/") else ROOT) / name
        update_file(SITE / (name + ".txt"), source.read_bytes())


if __name__ == "__main__":
    main()
