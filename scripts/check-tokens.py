#!/usr/bin/env python3
"""Compare DesignSystem's colours with a T3 Code checkout.

    python3 scripts/check-tokens.py path/to/t3code
"""
import pathlib
import re
import sys

NAMES = {
    "screen": "screen", "card": "card", "groupedCard": "grouped-card", "foreground": "foreground",
    "foregroundMuted": "foreground-muted", "border": "border", "primary": "primary",
    "primaryForeground": "primary-foreground", "primaryText": "primary-text", "warning": "warning",
    "warningForeground": "warning-foreground", "danger": "danger", "dangerForeground": "danger-foreground",
    "userBubble": "user-bubble",
}


def upstream(css: str, variant: str) -> dict:
    block = re.search(r"@variant " + variant + r"\s*\{(.*?)\n\s*\}", css, re.S)
    if not block:
        sys.exit(f"No '@variant {variant}' block. The upstream file changed shape.")
    return {name: value.strip().lower() for name, value in re.findall(r"--color-([\w-]+):\s*([^;]+);", block[1])}


root = pathlib.Path(__file__).resolve().parent.parent
if len(sys.argv) != 2:
    sys.exit(__doc__)
css = (pathlib.Path(sys.argv[1]) / "apps/mobile/generated-uniwind-themes.css").read_text()
ours = dict(
    (name, (light.lower(), dark.lower()))
    for name, light, dark in re.findall(
        r"let (\w+) = TokenColor\(light: 0x(\w+), dark: 0x(\w+)\)", (root / "packages/DesignSystem/Tokens.swift").read_text()
    )
)
changed = 0
for index, variant in enumerate(("light", "dark")):
    theirs = upstream(css, variant)
    for name, token in NAMES.items():
        want, have = theirs.get(token), "#" + ours[name][index]
        if want != have:
            changed += 1
            print(f"{variant} {name}: upstream {want}, here {have}")
print("Up to date" if not changed else f"{changed} different")
sys.exit(bool(changed))
