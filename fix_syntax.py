import sys

file_path = r'c:\Users\Admin\StudioProjects\digital_accounts\lib\party_details_page.dart'
with open(file_path, 'r', encoding='utf-8') as f:
    content = f.read()

# I messed up the closing bracket for tableRows.add(TableRow(children: [ ... ]))
# Old content was:
# 4087:                      buildOemCell(nonGstParts, (i, p) => p.total, isBold: true, isRedIfNegative: true),
# 4088:                ));

target = """                     buildOemCell(nonGstParts, (i, p) => p.total, isBold: true, isRedIfNegative: true),
                ));"""

replacement = """                     buildOemCell(nonGstParts, (i, p) => p.total, isBold: true, isRedIfNegative: true),
                  ],
                ));"""

if target in content:
    new_content = content.replace(target, replacement)
    with open(file_path, 'w', encoding='utf-8') as f:
        f.write(new_content)
    print("Successfully fixed the syntax error.")
else:
    print("Error: Could not find the target string.")
    sys.exit(1)
