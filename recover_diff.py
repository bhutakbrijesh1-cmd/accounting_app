import re

# Parse git diff from temp_diff.txt to extract the deleted lines
with open('temp_diff.txt', 'r', encoding='utf-8', errors='ignore') as f:
    lines = f.readlines()

deleted_lines = []
in_hunk = False
for line in lines:
    if line.startswith('@@ '):
        in_hunk = True
        continue
    if in_hunk:
        if line.startswith('-') and not line.startswith('---'):
            # This is a deleted line
            deleted_lines.append(line[1:]) # remove the initial '-'
        elif line.startswith('+') and not line.startswith('+++'):
            # This is an added line
            pass
        elif line.startswith(' '):
            # This is context, we can keep it or not. But wait, if I want to reconstruct the exact deleted block:
            pass

# That might just give me a broken copy of the file if the diff is huge.
# BUT wait! If git diff shows the ENTIRE file as deleted and rewritten?
# Let's count how many deleted lines there are!
print(f"Deleted lines: {len(deleted_lines)}")
if len(deleted_lines) > 500:
    with open('recovered_methods.dart', 'w', encoding='utf-8') as out:
        out.writelines(deleted_lines)
    print("Wrote to recovered_methods.dart")

