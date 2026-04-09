import sys

file_path = r'c:\Users\Admin\StudioProjects\digital_accounts\lib\party_details_page.dart'
with open(file_path, 'r', encoding='utf-8') as f:
    lines = f.readlines()

new_lines = []
skip = 0
found = False
for i, line in enumerate(lines):
    if skip > 0:
        skip -= 1
        continue
    
    # Matching the TableRow children block starting at line 4081
    if i < len(lines) - 8 and 'buildOemCell(nonGstParts, (i, p) => i == 0 ? row.date : \'"\'' in line:
        indent = '                     '
        # Reverting Date and Details to merged (single cell)
        # Keeping CTNS as ditto marks (multiline)
        new_lines.append(indent + "Padding(padding: const EdgeInsets.all(2), child: Text(row.date, style: const TextStyle(fontSize: 8, color: Colors.black), textAlign: TextAlign.center)),\n")
        new_lines.append(indent + "Padding(padding: const EdgeInsets.all(2), child: Text(row.details, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.black), textAlign: TextAlign.center)),\n")
        new_lines.append(indent + "buildOemCell(nonGstParts, (i, p) => i == 0 ? row.ctns : '\"'),\n")
        new_lines.append(indent + "buildOemCell(nonGstParts, (i, p) => p.amount.isNotEmpty ? '${p.amount}${p.unit.isNotEmpty ? '\\n${p.unit}' : ''}' : ''),\n")
        new_lines.append(indent + "buildOemCell(nonGstParts, (i, p) => p.rate),\n")
        new_lines.append(indent + "buildOemCell(nonGstParts, (i, p) => p.tRate),\n")
        new_lines.append(indent + "buildOemCell(nonGstParts, (i, p) => p.total, isBold: true, isRedIfNegative: true),\n")
        skip = 7 # skip the 7 buildOemCell lines
        found = True
        print(f"Matched and replaced starting at line {i+1}")
    else:
        new_lines.append(line)

if not found:
    print("Error: Could not find the strings to replace.")
    sys.exit(1)

with open(file_path, 'w', encoding='utf-8') as f:
    f.writelines(new_lines)
print("Successfully updated the file.")
