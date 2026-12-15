
python3 - << 'EOF'
from pathlib import Path

part_path = Path("lib/screens/retro_achievements_screen/ra_content/login_form.dart")
parent_path = Path("lib/screens/retro_achievements_screen/ra_content.dart")

part_lines = part_path.read_text(encoding="utf-8").splitlines(keepends=True)
moved = []
remaining = []
for line in part_lines:
    if line.lstrip().startswith(("import ", "export ")):
        moved.append(line)
    else:
        remaining.append(line)

if moved:
    parent_lines = parent_path.read_text(encoding="utf-8").splitlines(keepends=True)
    for idx, line in enumerate(parent_lines):
        if line.lstrip().startswith("import "):
            insert_at = idx + 1
            while insert_at < len(parent_lines) and parent_lines[insert_at].lstrip().startswith("import "):
                insert_at += 1
            parent_lines[insert_at:insert_at] = moved
            break
    else:
        parent_lines[:0] = moved
    parent_path.write_text("".join(parent_lines), encoding="utf-8")
    part_path.write_text("".join(remaining), encoding="utf-8")
EOF
head -n 3 lib/screens/retro_achievements_screen/ra_content/login_form.dart
